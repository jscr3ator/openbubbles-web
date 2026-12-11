import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:xml/xml.dart';

// Apple sometimes redirects discovery to the account's partition host.
Future<Map<String, String>> fetchContacts(
  Map<String, String> headers, {
  required void Function(List<String>, Uint8List?) savePhoto,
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
          '<c:addressbook-query $ns><d:prop><d:getetag/><c:address-data><c:prop name="FN"/><c:prop name="TEL"/><c:prop name="EMAIL"/></c:address-data></d:prop><c:filter/></c:addressbook-query>',
          1);
      final pending = <(String, String, List<String>)>[];
      for (final response in tags(cards, 'response')) {
        final card = tags(response, 'address-data').firstOrNull;
        if (card == null) continue;
        String? name;
        final addresses = <String>[];
        for (final line in card.innerText
            .replaceAll(RegExp(r'\r?\n[ \t]'), '')
            .split(RegExp(r'\r?\n'))) {
          final colon = line.indexOf(':');
          if (colon < 1) continue;
          final key = line
              .substring(0, colon)
              .split(';')
              .first
              .split('.')
              .last
              .toUpperCase();
          final value = line.substring(colon + 1).trim();
          if (key == 'FN') name = value.replaceAll(r'\,', ',');
          if (key == 'TEL')
            addresses.add('tel:${value.replaceAll(RegExp(r"[^0-9+]"), "")}');
          if (key == 'EMAIL') addresses.add('mailto:${value.toLowerCase()}');
        }
        final href = tags(response, 'href').firstOrNull?.innerText;
        final tag = tags(response, 'getetag').firstOrNull?.innerText ?? '';
        if (href != null &&
            addresses.isNotEmpty &&
            (tag.isEmpty || !hasCard(target.resolve(href).toString(), tag))) {
          pending.add((href, tag, addresses));
        }
        if (name != null && name.isNotEmpty)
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
            savePhoto(card.$3, vcardPhoto(data.innerText));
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
