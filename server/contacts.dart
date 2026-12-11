import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:xml/xml.dart';

// Apple sometimes redirects discovery to the account's partition host.
Future<Map<String, String>> fetchContacts(
  Map<String, String> headers, {
  required void Function(List<String>, Uint8List?, String?) savePhoto,
  required bool Function(String, String) hasCard,
  required void Function(String, String) savedCard,
}) async {
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  const ns = 'xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:carddav"';
  Iterable<XmlElement> tags(XmlNode n, String name) =>
      n.descendants.whereType<XmlElement>().where((e) => e.name.local == name);
  Future<(Uri, XmlDocument)> request(
      Uri url, String method, String body, int depth) async {
    for (var attempt = 0; attempt < 5; attempt++) {
      if (url.scheme != 'https' ||
          !(url.host == 'icloud.com' || url.host.endsWith('.icloud.com')) ||
          url.userInfo.isNotEmpty ||
          url.port != 443)
        throw const FormatException('Invalid contacts server.');
      final req = await http.openUrl(method, url);
      req.followRedirects = false;
      headers.forEach((k, v) => req.headers.set(k, v));
      req.headers.set('Depth', depth.toString());
      req.headers.contentType =
          ContentType('application', 'xml', charset: 'utf-8');
      req.write(body);
      final res = await req.close().timeout(const Duration(seconds: 60));
      if (res.isRedirect && res.headers.value('location') != null) {
        url = url.resolve(res.headers.value('location')!);
        await res.drain();
        continue;
      }
      if (res.statusCode != 207 && res.statusCode != 200)
        throw HttpException('Contacts HTTP ${res.statusCode}');
      return (
        url,
        XmlDocument.parse(
            await utf8.decodeStream(res).timeout(const Duration(seconds: 90)))
      );
    }
    throw const HttpException('Too many contacts redirects');
  }

  bool trusted(Uri url) =>
      url.scheme == 'https' &&
      (url.host == 'icloud.com' || url.host.endsWith('.icloud.com')) &&
      url.userInfo.isEmpty &&
      url.port == 443;
  // iCloud stores most contact photos as authenticated links, not inline data.
  Future<Uint8List?> download(Uri url) async {
    for (var attempt = 0; attempt < 5; attempt++) {
      if (!trusted(url)) return null;
      final req = await http.getUrl(url);
      req.followRedirects = false;
      headers.forEach((k, v) => req.headers.set(k, v));
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.isRedirect && res.headers.value('location') != null) {
        url = url.resolve(res.headers.value('location')!);
        await res.drain();
        continue;
      }
      if (res.statusCode != 200) {
        await res.drain();
        return null;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(const Duration(seconds: 60))) {
        bytes.add(chunk);
        if (bytes.length > 2000000) return null;
      }
      final data = bytes.takeBytes();
      return portraitMime(data) == null ? null : data;
    }
    return null;
  }

  String prop(String names) =>
      '<d:propfind $ns><d:prop>$names</d:prop></d:propfind>';
  try {
    var (url, doc) = await request(
        Uri.https('contacts.icloud.com', '/'),
        'PROPFIND',
        prop('<c:addressbook-home-set/><d:current-user-principal/>'),
        0);
    String? href(String name) {
      final node = tags(doc, name).firstOrNull;
      return node == null ? null : tags(node, 'href').firstOrNull?.innerText;
    }

    if (href('addressbook-home-set') == null) {
      final principal = href('current-user-principal');
      if (principal == null)
        throw const FormatException('Contacts principal unavailable.');
      (url, doc) = await request(url.resolve(principal), 'PROPFIND',
          prop('<c:addressbook-home-set/>'), 0);
    }
    final home = href('addressbook-home-set');
    if (home == null) throw const FormatException('Contacts home unavailable.');
    final (base, books) = await request(
        url.resolve(home), 'PROPFIND', prop('<d:resourcetype/>'), 1);
    final result = <String, String>{};
    for (final book in tags(books, 'response')) {
      if (tags(book, 'addressbook').isEmpty) continue;
      final target = base.resolve(tags(book, 'href').first.innerText);
      final (_, cards) = await request(
          target,
          'REPORT',
          '<c:addressbook-query $ns><d:prop><d:getetag/><c:address-data><c:prop name="FN"/><c:prop name="N"/><c:prop name="ORG"/><c:prop name="NICKNAME"/><c:prop name="TEL"/><c:prop name="EMAIL"/></c:address-data></d:prop><c:filter/></c:addressbook-query>',
          1);
      final pending = <(String, String, List<String>)>[];
      for (final response in tags(cards, 'response')) {
        final card = tags(response, 'address-data').firstOrNull;
        if (card == null) continue;
        final (name, addresses) = contactDetails(card.innerText);
        final href = tags(response, 'href').firstOrNull?.innerText;
        final tag = tags(response, 'getetag').firstOrNull?.innerText ?? '';
        if (href != null &&
            addresses.isNotEmpty &&
            (tag.isEmpty || !hasCard(target.resolve(href).toString(), tag))) {
          pending.add((href, tag, addresses));
        }
        if (name.isNotEmpty)
          for (final id in addresses) {
            result[id] = name;
          }
      }
      for (var start = 0; start < pending.length; start += 10) {
        final batch = pending.skip(start).take(10);
        final byUrl = {
          for (final card in batch) target.resolve(card.$1).toString(): card
        };
        final refs = batch
            .map((c) => XmlElement(XmlName('d:href'), [], [XmlText(c.$1)])
                .toXmlString())
            .join();
        try {
          final (_, photos) = await request(
              target,
              'REPORT',
              '<c:addressbook-multiget $ns><d:prop><d:getetag/><c:address-data><c:prop name="PHOTO"/></c:address-data></d:prop>$refs</c:addressbook-multiget>',
              1);
          for (final response in tags(photos, 'response')) {
            final url = target
                .resolve(tags(response, 'href').firstOrNull?.innerText ?? '')
                .toString();
            final card = byUrl[url],
                data = tags(response, 'address-data').firstOrNull;
            if (card == null || data == null) continue;
            final text = data.innerText;
            var bytes = vcardPhoto(text);
            if (bytes == null) {
              final link = vcardPhotoLink(text);
              if (link != null) {
                try {
                  bytes = await download(link);
                } on Exception {
                  // Keep the cached version unset so the next sync retries it.
                  continue;
                }
                if (bytes == null) continue;
              }
            }
            savePhoto(
                card.$3, bytes, bytes == null ? null : vcardPhotoCrop(text));
            if (card.$2.isNotEmpty) savedCard(url, card.$2);
          }
        } on Exception {
          // Names remain available if this address book omits portrait access.
          break;
        }
      }
    }
    return result;
  } finally {
    http.close(force: true);
  }
}

(String, List<String>) contactDetails(String card) {
  final fields = <String, String>{};
  final addresses = <String>{};
  for (final line in _vcardLines(card)) {
    final colon = line.indexOf(':');
    if (colon < 1) continue;
    final key =
        line.substring(0, colon).split(';').first.split('.').last.toUpperCase();
    final value = line.substring(colon + 1).trim();
    if (value.isEmpty) continue;
    if (key == 'TEL') {
      final phone = contactPhone(value);
      if (phone.length > 4) addresses.add(phone);
    } else if (key == 'EMAIL') {
      final email = value.toLowerCase().replaceFirst(RegExp('^mailto:'), '');
      if (email.contains('@')) addresses.add('mailto:$email');
    } else {
      fields[key] = value.replaceAll(r'\,', ',');
    }
  }
  final parts = (fields['N'] ?? '').split(';');
  final full = [
    for (final i in [3, 1, 2, 0, 4])
      if (i < parts.length && parts[i].trim().isNotEmpty) parts[i].trim()
  ].join(' ');
  final name = [
    fields['FN'],
    full,
    fields['NICKNAME'],
    fields['ORG']?.split(';').first
  ].whereType<String>().where((n) => n.isNotEmpty).firstOrNull;
  return (name ?? '', addresses.toList());
}

Uint8List? vcardPhoto(String card) {
  final lines =
      card.replaceAll(RegExp(r'\r?\n[ \t]'), '').split(RegExp(r'\r?\n'));
  for (final line in lines) {
    final colon = line.indexOf(':');
    if (colon < 0 ||
        line
                .substring(0, colon)
                .split(';')
                .first
                .toUpperCase()
                .split('.')
                .last !=
            'PHOTO') continue;
    final data = line.substring(colon + 1).replaceFirst(
        RegExp(r'^data:image/(?:jpeg|png);base64,', caseSensitive: false), '');
    if (data.length > 2700000) continue;
    try {
      final bytes = base64Decode(data);
      if (portraitMime(bytes) != null) return bytes;
    } on FormatException {
      continue;
    }
  }
  return null;
}

String? portraitMime(List<int> bytes) {
  if (bytes.length < 8) return null;
  if (bytes[0] == 255 && bytes[1] == 216 && bytes[2] == 255)
    return 'image/jpeg';
  if (latin1.decode(bytes.sublist(0, 8)) == '\x89PNG\r\n\x1a\n')
    return 'image/png';
  return null;
}

List<String> _vcardLines(String card) =>
    card.replaceAll(RegExp(r'\r?\n[ \t]'), '').split(RegExp(r'\r?\n'));

String? _photoParams(String line) {
  final colon = line.indexOf(':');
  if (colon < 0) return null;
  final head = line.substring(0, colon);
  return head.split(';').first.toUpperCase().split('.').last == 'PHOTO'
      ? head
      : null;
}

/// The iCloud link of a contact photo stored as `PHOTO;VALUE=uri:https://…`.
Uri? vcardPhotoLink(String card) {
  for (final line in _vcardLines(card)) {
    if (_photoParams(line) == null) continue;
    final url = Uri.tryParse(line.substring(line.indexOf(':') + 1).trim());
    if (url != null &&
        url.scheme == 'https' &&
        (url.host == 'icloud.com' || url.host.endsWith('.icloud.com')) &&
        url.userInfo.isEmpty &&
        url.port == 443) return url;
  }
  return null;
}

/// Apple's square crop for the photo, as "x,y,size" in image pixels with the
/// origin at the bottom-left corner.
String? vcardPhotoCrop(String card) {
  for (final line in _vcardLines(card)) {
    final params = _photoParams(line);
    if (params == null) continue;
    final m = RegExp(
            r'ABClipRect_1&(?:amp;)?(-?\d+)&(?:amp;)?(-?\d+)&(?:amp;)?(\d+)&(?:amp;)?(\d+)')
        .firstMatch(params);
    if (m == null) return null;
    final size = int.tryParse(m.group(3)!) ?? 0;
    if (size <= 0 || size != int.tryParse(m.group(4)!)) return null;
    return '${m.group(1)},${m.group(2)},$size';
  }
  return null;
}

/// iMessage addresses phones in E.164. Contacts often omit the North American
/// country code, so ten-digit numbers and 1-prefixed eleven-digit numbers get +1.
String contactPhone(String value) {
  final number = value
      .split(RegExp(r';|,|(?:ext\.?|x)\s*\d+\s*$', caseSensitive: false))
      .first;
  var digits = number.replaceAll(RegExp(r'[^0-9+]'), '');
  if (!digits.startsWith('+')) {
    digits = digits.replaceAll('+', '');
    if (digits.length == 10 &&
        !digits.startsWith('0') &&
        !digits.startsWith('1')) {
      digits = '+1$digits';
    } else if (digits.length == 11 && digits.startsWith('1')) {
      digits = '+$digits';
    }
  }
  return 'tel:$digits';
}
