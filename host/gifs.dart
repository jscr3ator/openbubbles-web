import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'server.dart' show Row, WebProblem;

/// Only images returned by a Commons search can be fetched through this host.
class GifSearch {
  final http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = 'OpenBubbles-Web/1.0';
  final found = <String, (Uri, Uri)>{};
  static bool isImageHost(Uri url) =>
      url.isScheme('https') &&
      url.host == 'upload.wikimedia.org' &&
      url.port == 443 &&
      url.userInfo.isEmpty &&
      url.path.startsWith('/wikipedia/commons/');
  Future<Uint8List> read(Uri url, int limit) async {
    final request = await http.getUrl(url);
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 12));
    if (response.statusCode != 200 || response.contentLength > limit) {
      request.abort();
      throw const WebProblem(
          502, 'GIF provider is unavailable or the image is too large.');
    }
    final bytes = BytesBuilder(copy: false);
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 12))) {
        if (bytes.length + chunk.length > limit)
          throw const WebProblem(413, 'GIF exceeds size limit.');
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    } finally {
      request.abort();
    }
  }

  Future<Row> search(String query, int offset) async {
    final term = query.trim();
    if (term.isEmpty || term.length > 120 || offset > 1000)
      throw const WebProblem(400, 'Enter a shorter GIF search.');
    final url = Uri.https('commons.wikimedia.org', '/w/api.php', {
      'action': 'query',
      'format': 'json',
      'formatversion': '2',
      'generator': 'search',
      'gsrnamespace': '6',
      'gsrsearch': 'filemime:image/gif $term',
      'gsrlimit': '16',
      'gsroffset': '$offset',
      'prop': 'imageinfo',
      'iiprop': 'url|mime|size',
      'iiurlwidth': '180'
    });
    final data = jsonDecode(utf8.decode(await read(url, 1024 * 1024)));
    if (data['error'] != null)
      throw const WebProblem(502, 'GIF search unavailable.');
    final rows = <Row>[];
    for (final page in data['query']?['pages'] ?? []) {
      final info = (page['imageinfo'] as List?)?.firstOrNull;
      if (info == null ||
          info['mime'] != 'image/gif' ||
          info['size'] > 12 * 1024 * 1024) continue;
      final original = Uri.tryParse(info['url']),
          thumb = Uri.tryParse(info['thumburl'] ?? info['url']);
      if (original == null ||
          thumb == null ||
          !isImageHost(original) ||
          !isImageHost(thumb)) continue;
      final key = 'commons:${page["pageid"]}';
      if (found.length >= 512 && !found.containsKey(key))
        found.remove(found.keys.first);
      found[key] = (original, thumb);
      final title = (page['title'] as String)
          .replaceFirst('File:', '')
          .replaceAll(RegExp(r'[/\\\x00-\x1f]'), '_');
      rows.add({
        'record': key,
        'name': title,
        'mime': 'image/gif',
        'bytes': info['size'],
        'source':
            'https://commons.wikimedia.org/wiki/Special:Redirect/page/${page["pageid"]}'
      });
    }
    return {'rows': rows, 'next': data['continue']?['gsroffset']};
  }

  Future<(String, Uint8List)> image(String id, bool preview) async {
    final pair = found[id];
    if (pair == null)
      throw const WebProblem(404, 'Search again to load this GIF.');
    final data = await read(preview ? pair.$2 : pair.$1, 12 * 1024 * 1024);
    final header = latin1.decode(data.take(8).toList());
    if (header.startsWith('GIF87a') || header.startsWith('GIF89a'))
      return ('image/gif', data);
    if (preview && header == '\x89PNG\r\n\x1a\n') return ('image/png', data);
    if (preview && header.startsWith('\xff\xd8\xff'))
      return ('image/jpeg', data);
    throw const WebProblem(415, 'GIF provider returned an unsupported image.');
  }
}
