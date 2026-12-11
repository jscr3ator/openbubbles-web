import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'media.dart';

typedef Row = Map<String, Object?>;

class WebProblem implements Exception {
  final int status;
  final String message;
  const WebProblem(this.status, this.message);
}

// Only these bundled files can be requested. API responses never enter a cache.
const assets = {
  '/': ('index.html', 'text/html'),
  '/app.css': ('app.css', 'text/css'),
  '/media.js': ('media.js', 'application/javascript'),
  '/media.css': ('media.css', 'text/css'),
  '/app.js': ('app.js', 'application/javascript'),
};

Future<HttpServer> serveInbox({
  required String key,
  required Future<String> Function(String name) loadAsset,
  required void Function() checkAccess,
  required Future<List<Row>> Function(int offset) chats,
  required Future<List<Row>> Function(String chat, int offset) messages,
  required Future<void> Function(String chat, String text, String? parent)
      enqueue,
  required Row Function() accountStatus,
  required Future<Row> Function(Map body) setup,
  required Future<Row> Function(String address) newChat,
  Future<Row> Function(Map body)? sync,
  Future<File> Function(String record)? attachment,
  Future<int> Function(int? previous)? changes,
  void Function(String chat, bool pinned)? setPinned,
  List<Row> Function(String term)? contacts,
  int Function(String chat, String id)? locate,
  Future<void> Function(String chat, String name, String mime, String? parent,
          Stream<List<int>> bytes)?
      sendFile,
  int port = 8741,
}) async {
  if (!RegExp(r'^[A-Za-z0-9_-]{32,128}$').hasMatch(key)) {
    throw ArgumentError('Use a random 32–128 character base64url key.');
  }
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  server.idleTimeout = const Duration(seconds: 15);
  server.listen((request) async {
    final response = request.response;
    response.headers
      ..set('Cache-Control', 'no-store')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('Content-Security-Policy',
          "default-src 'none'; style-src 'self'; script-src 'self'; connect-src 'self'; img-src 'self' blob: data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'");
    try {
      final path = request.uri.path;
      final asset = assets[path];
      if (asset != null && request.method == 'GET') {
        response.headers.contentType =
            ContentType.parse('${asset.$2}; charset=utf-8');
        response.write(await loadAsset(asset.$1));
        return;
      }
      if (!path.startsWith('/api/'))
        throw const WebProblem(404, 'Page not found.');
      response.headers.contentType = ContentType.json;
      if (request.headers.value('Authorization') != 'Bearer $key') {
        throw const WebProblem(401, 'Enter the access key for this server.');
      }
      final setupRequest = path == '/api/session' || path == '/api/setup';
      if (!setupRequest) checkAccess();
      final chat = request.uri.queryParameters['chat'] ?? '';
      final offset = int.tryParse(request.uri.queryParameters['offset'] ?? '0');
      if (offset == null || offset < 0 || offset > 0x7fffffff) {
        throw const WebProblem(400, 'Invalid page offset.');
      }
      if (path == '/api/attachment' &&
          request.method == 'GET' &&
          attachment != null) {
        var file = await attachment(request.uri.queryParameters['id'] ?? '');
        if (request.uri.queryParameters['preview'] == '1') {
          final preview = await imagePreview(file);
          file = preview.$1;
          response.headers.contentType = ContentType.parse(preview.$2);
        } else {
          response.headers.contentType = ContentType.binary;
          response.headers.set('Content-Disposition', 'attachment');
        }
        checkAccess();
        response.contentLength = await file.length();
        await response.addStream(file.openRead());
        return;
      }
      Object result;
      if (path == '/api/session' && request.method == 'GET') {
        result = accountStatus();
      } else if (path == '/api/setup' && request.method == 'POST') {
        result = await setup(await readBody(request));
      } else if (path == '/api/sync' &&
          request.method == 'POST' &&
          sync != null) {
        result = await sync(await readBody(request));
      } else if (path == '/api/pin' &&
          request.method == 'POST' &&
          chat.isNotEmpty &&
          setPinned != null) {
        final value = (await readBody(request))['pinned'];
        if (value is! bool) throw const WebProblem(400, 'Choose a pin state.');
        checkAccess();
        setPinned(chat, value);
        result = {'pinned': value};
      } else if (path == '/api/contacts' &&
          request.method == 'GET' &&
          contacts != null) {
        final q = (request.uri.queryParameters['q'] ?? '').trim();
        result = q.isEmpty || q.length > 254 ? [] : contacts(q);
      } else if (path == '/api/changes' &&
          request.method == 'GET' &&
          changes != null) {
        result = {
          'revision': await changes(
              int.tryParse(request.uri.queryParameters['since'] ?? ''))
        };
      } else if (path == '/api/chats' && request.method == 'POST') {
        final address = (await readBody(request))['address'];
        if (address is! String || address.length > 254)
          throw const WebProblem(400, 'Invalid recipient.');
        result = await newChat(address.trim());
      } else if (path == '/api/chats' && request.method == 'GET') {
        result = await chats(offset);
      } else if (path == '/api/locate' &&
          chat.isNotEmpty &&
          request.method == 'GET' &&
          locate != null) {
        result = {
          'offset': locate(chat, request.uri.queryParameters['id'] ?? '')
        };
      } else if (path == '/api/files' &&
          chat.isNotEmpty &&
          request.method == 'POST' &&
          sendFile != null) {
        final name = request.uri.queryParameters['name'] ?? '';
        final parent = request.uri.queryParameters['parent'];
        if (name.isEmpty ||
            name.length > 255 ||
            RegExp(r'[\x00-\x1f\x7f/\\]').hasMatch(name) ||
            (parent != null && (parent.isEmpty || parent.length > 256))) {
          throw const WebProblem(400, 'Invalid attachment.');
        }
        const limit = 50 * 1024 * 1024;
        if (request.contentLength > limit)
          throw const WebProblem(413, 'Maximum file size is 50 MB.');
        var total = 0;
        final bytes = request.timeout(const Duration(seconds: 60)).map((chunk) {
          total += chunk.length;
          if (total > limit)
            throw const WebProblem(413, 'Maximum file size is 50 MB.');
          return chunk;
        });
        await sendFile(
            chat,
            name,
            request.headers.contentType?.mimeType ?? 'application/octet-stream',
            parent,
            bytes);
        response.statusCode = 202;
        result = {'queued': true};
      } else if (path == '/api/messages' &&
          chat.isNotEmpty &&
          request.method == 'GET') {
        result = await messages(chat, offset);
      } else if (path == '/api/messages' &&
          chat.isNotEmpty &&
          request.method == 'POST') {
        final body = await readBody(request);
        final text = body['text'], parent = body['parent'];
        if (parent != null && (parent is! String || parent.length > 256))
          throw const WebProblem(400, 'Invalid reply.');
        if (text is! String || text.trim().isEmpty || text.length > 8000) {
          throw const WebProblem(400, 'Enter 1–8000 characters.');
        }
        checkAccess();
        await enqueue(chat, text, parent as String?);
        response.statusCode = 202;
        result = {'queued': true};
      } else {
        throw const WebProblem(404, 'Unknown inbox request.');
      }
      if (!setupRequest && request.method == 'GET') checkAccess();
      response.write(jsonEncode(result));
    } catch (error) {
      final failure = switch (error) {
        WebProblem problem => problem,
        FormatException() => const WebProblem(400, 'Invalid request.'),
        TimeoutException() => const WebProblem(408, 'Request timed out.'),
        _ => const WebProblem(500, 'Host could not complete this request.'),
      };
      response.statusCode = failure.status;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode({'error': failure.message}));
    } finally {
      await response.close();
    }
  });
  return server;
}

Future<Map> readBody(HttpRequest request) async {
  if (request.headers.contentType?.mimeType != 'application/json') {
    throw const WebProblem(415, 'Send JSON.');
  }
  final bytes = <int>[];
  await for (final chunk in request.timeout(const Duration(seconds: 15))) {
    if (bytes.length + chunk.length > 65536)
      throw const WebProblem(413, 'Request too large.');
    bytes.addAll(chunk);
  }
  final body = jsonDecode(utf8.decode(bytes));
  if (body is! Map) throw const WebProblem(400, 'Invalid request.');
  return body;
}
