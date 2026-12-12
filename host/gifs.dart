import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'server.dart' show Row, WebProblem;

/// Only images returned by a Tenor search can be fetched through this host.
class GifSearch {
  final http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = 'OpenBubbles-Web/1.0';
  final found = <String, (Uri, Uri)>{};
  // Only accept public Tenor result links and GIFs on its own media hosts.
  static final _view = RegExp(r'href="(/view/[a-zA-Z0-9_%.-]+-([0-9]+))"');
  static final _preview = RegExp(
      r'<img [^>]*?src="(https://media[0-9]*\.tenor\.com/[a-zA-Z0-9_/-]+/[a-zA-Z0-9_%.-]+\.gif)"');
  static final _original = RegExp(
      r'property="og:image" content="(https://media[0-9]*\.tenor\.com/[a-zA-Z0-9_/-]+/[a-zA-Z0-9_%.-]+\.gif)"');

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
    final term = query
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    if (term.isEmpty || query.length > 120 || offset < 0 || offset > 1000)
      throw const WebProblem(400, 'Enter a word or phrase to search Tenor.');
    final page = await read(
        Uri.https('tenor.com', '/search/$term-gifs'), 2 * 1024 * 1024);
    final rows = parseResults(utf8.decode(page));
    return {
      'rows': rows.skip(offset).take(16).toList(),
      'next': rows.length > offset + 16 ? offset + 16 : null
    };
  }

  List<Row> parseResults(String page) {
    final rows = <Row>[];
    final seen = <String>{};
    for (final link in _view.allMatches(page)) {
      final end = page.indexOf('</a>', link.end);
      if (end < 0 || end - link.end > 4096) continue;
      final image = _preview.firstMatch(page.substring(link.end, end));
      if (image == null) continue;
      final key = 'tenor:${link[2]}';
      if (!seen.add(key)) continue;
      final source = Uri.parse('https://tenor.com${link[1]}');
      final thumb = Uri.parse(image[1]!);
      if (found.length >= 512 && !found.containsKey(key))
        found.remove(found.keys.first);
      found[key] = (source, thumb);
      rows.add({
        'record': key,
        'name':
            thumb.pathSegments.last.replaceAll(RegExp(r'[/\\\x00-\x1f]'), '_'),
        'mime': 'image/gif',
        'source': source.toString(),
      });
    }
    return rows;
  }

  Future<(String, Uint8List)> image(String id, bool preview) async {
    final pair = found[id];
    if (pair == null)
      throw const WebProblem(404, 'Search again to load this GIF.');
    if (!preview) {
      // Prefer the larger share image. The animated search result is also sendable.
      try {
        final detail = utf8.decode(await read(pair.$1, 2 * 1024 * 1024));
        final url = _original.firstMatch(detail)?[1];
        if (url != null) return await _gif(Uri.parse(url));
      } on WebProblem {
        // Large originals can exceed the download limit.
      } on IOException {
        // The preview can still be available if the detail page is offline.
      }
    }
    return _gif(pair.$2);
  }

  Future<(String, Uint8List)> _gif(Uri url) async {
    final data = await read(url, 12 * 1024 * 1024);
    final header = latin1.decode(data.take(6).toList());
    if (header == 'GIF87a' || header == 'GIF89a') return ('image/gif', data);
    throw const WebProblem(415, 'Tenor returned an unsupported image.');
  }
}
