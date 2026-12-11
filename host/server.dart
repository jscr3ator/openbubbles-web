import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'media.dart';
import 'gifs.dart';
import 'sessions.dart';
import 'package:sqlite3/sqlite3.dart' show Database;

typedef Row = Map<String, Object?>;

const messageEffects = {
  'com.apple.MobileSMS.expressivesend.impact',
  'com.apple.MobileSMS.expressivesend.loud',
  'com.apple.MobileSMS.expressivesend.gentle',
  'com.apple.MobileSMS.expressivesend.invisibleink',
  'com.apple.messages.effect.CKEchoEffect',
  'com.apple.messages.effect.CKSpotlightEffect',
  'com.apple.messages.effect.CKHappyBirthdayEffect',
  'com.apple.messages.effect.CKConfettiEffect',
  'com.apple.messages.effect.CKHeartEffect',
  'com.apple.messages.effect.CKLasersEffect',
  'com.apple.messages.effect.CKFireworksEffect',
  'com.apple.messages.effect.CKSparklesEffect',
  'com.apple.messages.effect.CKShootingStarEffect'
};
String? checkedEffect(Object? value) {
  if (value == null) return null;
  if (value is! String || !messageEffects.contains(value))
    throw const WebProblem(400, 'Unknown message effect.');
  return value;
}

List<Row> checkedSpans(String text, Object? input) {
  if (input == null) return [];
  const flags = {'bold', 'italic', 'underline', 'strikethrough'};
  const effects = {
    'big',
    'small',
    'shake',
    'nod',
    'explode',
    'ripple',
    'bloom',
    'jitter'
  };
  const invalid = WebProblem(400, 'Invalid text formatting.');
  if (input is! List || input.length > 512) throw invalid;
  final result = <Row>[];
  var previous = 0;
  bool boundary(int n) =>
      n == 0 ||
      n == text.length ||
      !(text.codeUnitAt(n) >= 0xdc00 &&
          text.codeUnitAt(n) <= 0xdfff &&
          text.codeUnitAt(n - 1) >= 0xd800 &&
          text.codeUnitAt(n - 1) <= 0xdbff);
  for (final range in input) {
    if (range is! Map) throw invalid;
    final start = range['start'], end = range['end'], styles = range['styles'];
    if (start is! int ||
        end is! int ||
        start < previous ||
        end <= start ||
        end > text.length ||
        !boundary(start) ||
        !boundary(end) ||
        styles is! List ||
        styles.isEmpty ||
        styles.length > 4 ||
        styles.toSet().length != styles.length ||
        !(styles.every(flags.contains) ||
            (styles.length == 1 && effects.contains(styles.first))))
      throw invalid;
    result
        .add({'start': start, 'end': end, 'styles': List<String>.from(styles)});
    previous = end;
  }
  return result;
}

int? checkedPart(Object? value) {
  if (value == null) return null;
  if (value is! int || value < 0 || value > 65535)
    throw const WebProblem(400, 'Invalid message part.');
  return value;
}

class WebProblem implements Exception {
  final int status;
  final String message;
  const WebProblem(this.status, this.message);
}

// Only these bundled files can be requested. API responses never enter a cache.
const portraitArt = [
  'fox',
  'cat-face',
  'rabbit-face',
  'star-struck',
  'unicorn',
  'panda',
  'koala',
  'smiling-face-with-sunglasses',
  'bear',
  'curly-hair',
  'beard',
  'red-hair',
  'astronaut',
  'crown',
  'silver-hair'
];
const assets = {
  '/': ('index.html', 'text/html'),
  '/app.css': ('app.css', 'text/css'),
  '/fonts/inter-latin.woff2': ('fonts/inter-latin.woff2', 'font/woff2'),
  '/fonts/OFL.txt': ('fonts/OFL.txt', 'text/plain'),
  '/features.css': ('features.css', 'text/css'),
  '/effects.js': ('effects.js', 'application/javascript'),
  '/features.js': ('features.js', 'application/javascript'),
  '/media.js': ('media.js', 'application/javascript'),
  '/media.css': ('media.css', 'text/css'),
  '/sw.js': ('sw.js', 'application/javascript'),
  '/notifications.js': ('notifications.js', 'application/javascript'),
  '/app.js': ('app.js', 'application/javascript'),
};

Future<HttpServer> serveInbox({
  required String key,
  required Database database,
  required Future<List<int>> Function(String name) loadAsset,
  required void Function() checkAccess,
  required Future<List<Row>> Function(int offset) chats,
  required Future<List<Row>> Function(String chat, int offset) messages,
  required Future<void> Function(String chat, String text, String? parent,
          String? effect, List<Row> spans, int? part)
      enqueue,
  required Row Function() accountStatus,
  required Future<Row> Function(Map body) setup,
  required Future<Row> Function(String address) newChat,
  Future<Row> Function(Map body)? sync,
  Future<File> Function(String record)? attachment,
  Row? Function(String hash)? portrait,
  String? Function(String chat, String? art, List<int>? photo)? setPortrait,
  Future<int> Function(int? previous)? changes,
  List<Row> Function(int since, bool previews)? alerts,
  Row? Function(int revision)? alertChat,
  void Function(String chat, bool pinned)? setPinned,
  void Function(String chat, String before)? movePin,
  List<Row> Function(String term)? contacts,
  void Function(String chat, String address, String name)? setContactName,
  List<Row> Function(String term, int offset)? unmatched,
  Row Function(String term, int offset)? search,
  int Function(String chat, String id)? locate,
  Future<void> Function(String chat, String name, String mime, String? parent,
          Stream<List<int>> bytes, String? effect, String? kind, int? part)?
      sendFile,
  List<Row> Function(String chat, String root, int offset, int? part)? thread,
  List<Row> Function(String kind, String search, int offset, String? chat)?
      library,
  Future<void> Function(String chat, Map data)? messageAction,
  Future<Row> Function(String chat, String name)? renameGroup,
  Future<Row> Function(String, Map)? callAction,
  Row? Function()? callStatus,
  Future<Row> Function(List<String>)? newConversation,
  Future<void> Function(String chat, Map data)? signal,
  void Function(bool)? setReadReceipts,
  int port = 8741,
  bool container = false,
}) async {
  if (!RegExp(r'^[A-Za-z0-9_-]{32,128}$').hasMatch(key)) {
    throw ArgumentError('Use a random 32–128 character base64url key.');
  }
  final sessions = BrowserSessions(database, key);
  // Compose forwards the host's loopback port to the container interface.
  final server = await HttpServer.bind(
      container ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4, port);
  server.idleTimeout = const Duration(seconds: 15);
  final gifs = GifSearch();
  server.listen((request) async {
    final response = request.response;
    response.headers
      ..set('Cache-Control', 'no-store')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('Content-Security-Policy',
          "default-src 'none'; style-src 'self'; font-src 'self'; script-src 'self'; worker-src 'self'; connect-src 'self'; img-src 'self' blob: data:; media-src blob: 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'");
    try {
      final path = request.uri.path;
      final asset = assets[path] ??
          (portraitArt.any((id) => path == '/portraits/$id.png')
              ? (path.substring(1), 'image/png')
              : null);
      if (asset != null && request.method == 'GET') {
        // Bundled artwork and fonts never change between builds of the page.
        if (path.startsWith('/portraits/') || path.startsWith('/fonts/'))
          response.headers
              .set('Cache-Control', 'private, max-age=604800, immutable');
        response.headers.contentType = ContentType.parse(
            asset.$2.startsWith('image/') || asset.$2.startsWith('font/')
                ? asset.$2
                : '${asset.$2}; charset=utf-8');
        response.add(await loadAsset(asset.$1));
        return;
      }
      if (!path.startsWith('/api/'))
        throw const WebProblem(404, 'Page not found.');
      response.headers.contentType = ContentType.json;
      final auth = request.headers.value('Authorization');
      final token = sessions.token(request);
      final authenticated =
          auth == null ? sessions.valid(token) : auth == 'Bearer $key';
      if (!authenticated) {
        throw const WebProblem(401, 'Enter the access key for this server.');
      }
      if (path == '/api/session' && request.method == 'POST') {
        if (auth != null) {
          sessions.login(request);
        } else {
          sessions.renew(request, token!);
        }
        response.write(jsonEncode(accountStatus()));
        return;
      }
      if (path == '/api/session' && request.method == 'DELETE') {
        if (token == null) throw const WebProblem(401, 'No browser session.');
        sessions.logout(request, token);
        response.write('{"signedIn":false}');
        return;
      }
      final setupRequest = path == '/api/session' || path == '/api/setup';
      if (!setupRequest) checkAccess();
      final chat = request.uri.queryParameters['chat'] ?? '';
      final offset = int.tryParse(request.uri.queryParameters['offset'] ?? '0');
      if (offset == null || offset < 0 || offset > 0x7fffffff) {
        throw const WebProblem(400, 'Invalid page offset.');
      }
      if (path == '/api/gif' && request.method == 'GET') {
        final image = await gifs.image(request.uri.queryParameters['id'] ?? '',
            request.uri.queryParameters['preview'] == '1');
        response.headers.contentType = ContentType.parse(image.$1);
        response.add(image.$2);
        return;
      }
      if (path == '/api/portrait' &&
          request.method == 'GET' &&
          portrait != null) {
        final row = portrait(request.uri.queryParameters['id'] ?? '');
        if (row == null)
          throw const WebProblem(404, 'Contact photo unavailable.');
        response.headers.contentType = ContentType.parse(row['mime'] as String);
        if (row['crop'] is String)
          response.headers.set('X-Portrait-Crop', row['crop'] as String);
        response.add(row['data'] as List<int>);
        return;
      }
      if (path == '/api/attachment' &&
          request.method == 'GET' &&
          attachment != null) {
        var file = await attachment(request.uri.queryParameters['id'] ?? '');
        if (request.uri.queryParameters['preview'] == '1') {
          final preview = await imagePreview(file);
          file = preview.$1;
          response.headers.contentType = ContentType.parse(preview.$2);
        } else if (request.uri.queryParameters['audio'] == '1') {
          file = await audioPreview(file);
          response.headers.contentType = ContentType('audio', 'mp4');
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
      } else if (path == '/api/thread' &&
          request.method == 'GET' &&
          thread != null &&
          chat.isNotEmpty) {
        result = thread(
            chat,
            request.uri.queryParameters['root'] ?? '',
            offset,
            request.uri.queryParameters.containsKey('part')
                ? checkedPart(
                    int.tryParse(request.uri.queryParameters['part']!) ?? -1)
                : null);
      } else if (path == '/api/gifs' && request.method == 'GET') {
        result =
            await gifs.search(request.uri.queryParameters['q'] ?? '', offset);
      } else if (path == '/api/library' &&
          request.method == 'GET' &&
          library != null) {
        final kind = request.uri.queryParameters['kind'],
            search = request.uri.queryParameters['q'] ?? '';
        if (!{'gif', 'sticker', 'photo', 'video', 'file'}.contains(kind) ||
            search.length > 200)
          throw const WebProblem(400, 'Invalid media search.');
        result =
            library(kind!, search, offset, request.uri.queryParameters['chat']);
      } else if (path == '/api/action' &&
          request.method == 'POST' &&
          messageAction != null &&
          chat.isNotEmpty) {
        final data = await readBody(request);
        checkAccess();
        await messageAction(chat, data);
        result = {'submitted': true};
      } else if (path == '/api/group-name' &&
          request.method == 'POST' &&
          chat.isNotEmpty &&
          renameGroup != null) {
        final name = (await readBody(request))['name'];
        if (name is! String ||
            name.length > 256 ||
            name.contains(RegExp(r'[\x00-\x1f\x7f]')))
          throw const WebProblem(
              400, 'Choose a group name of up to 256 characters.');
        checkAccess();
        final row = await renameGroup(chat, name.trim());
        result = {'group_name': row['group_name']};
      } else if (path == '/api/portrait' &&
          request.method == 'POST' &&
          chat.isNotEmpty &&
          setPortrait != null) {
        String? art;
        List<int>? photo;
        if (request.headers.contentType?.mimeType == 'image/jpeg') {
          final bytes = <int>[];
          await for (final chunk
              in request.timeout(const Duration(seconds: 15))) {
            if (bytes.length + chunk.length > 512 * 1024)
              throw const WebProblem(413, 'Photo exceeds 512 KB.');
            bytes.addAll(chunk);
          }
          if (bytes.length < 4 ||
              bytes[0] != 255 ||
              bytes[1] != 216 ||
              bytes[2] != 255 ||
              bytes[bytes.length - 2] != 255 ||
              bytes.last != 217)
            throw const WebProblem(415, 'Choose a JPEG photo.');
          photo = bytes;
        } else {
          final choice = (await readBody(request))['choice'];
          if (choice != 'automatic' &&
              choice != 'initials' &&
              !portraitArt.contains(choice))
            throw const WebProblem(400, 'Unknown portrait.');
          art = choice == 'automatic' ? null : choice as String;
        }
        checkAccess();
        result = {'portraitChoice': setPortrait(chat, art, photo)};
      } else if (path == '/api/move-pin' &&
          request.method == 'POST' &&
          movePin != null &&
          chat.isNotEmpty) {
        final before = (await readBody(request))['before'];
        if (before is! String || before.isEmpty)
          throw const WebProblem(400, 'Choose a pinned conversation.');
        checkAccess();
        movePin(chat, before);
        result = {'moved': true};
      } else if (path == '/api/pin' &&
          request.method == 'POST' &&
          chat.isNotEmpty &&
          setPinned != null) {
        final value = (await readBody(request))['pinned'];
        if (value is! bool) throw const WebProblem(400, 'Choose a pin state.');
        checkAccess();
        setPinned(chat, value);
        result = {'pinned': value};
      } else if (path == '/api/unmatched' &&
          request.method == 'GET' &&
          unmatched != null) {
        final term = (request.uri.queryParameters['q'] ?? '').trim();
        if (term.length > 256)
          throw const WebProblem(400, 'Search is too long.');
        result = unmatched(term, offset);
      } else if (path == '/api/contact-name' &&
          request.method == 'POST' &&
          chat.isNotEmpty &&
          setContactName != null) {
        final data = await readBody(request);
        final name = data['name'], address = data['address'];
        if (address is! String ||
            address.isEmpty ||
            address.length > 320 ||
            name is! String ||
            name.length > 128 ||
            name.contains(RegExp(r'[\x00-\x1f\x7f]')))
          throw const WebProblem(400, 'Enter a name of up to 128 characters.');
        checkAccess();
        setContactName(chat, address, name.trim());
        result = {'saved': true};
      } else if (path == '/api/contacts' &&
          request.method == 'GET' &&
          contacts != null) {
        final q = (request.uri.queryParameters['q'] ?? '').trim();
        result = q.isEmpty || q.length > 254 ? [] : contacts(q);
      } else if (path == '/api/signal' &&
          request.method == 'POST' &&
          chat.isNotEmpty &&
          signal != null) {
        final data = await readBody(request);
        checkAccess();
        await signal(chat, data);
        result = {'ok': true};
      } else if (path == '/api/read-receipts' &&
          request.method == 'POST' &&
          setReadReceipts != null) {
        final on = (await readBody(request))['on'];
        if (on is! bool)
          throw const WebProblem(400, 'Choose a read receipt setting.');
        checkAccess();
        setReadReceipts(on);
        result = {'on': on};
      } else if (path == '/api/call' &&
          request.method == 'POST' &&
          callAction != null) {
        final body = await readBody(request);
        checkAccess();
        result = await callAction(chat, body);
      } else if (path == '/api/changes' &&
          request.method == 'GET' &&
          changes != null) {
        final since = int.tryParse(request.uri.queryParameters['since'] ?? '');
        final mode = request.uri.queryParameters['alerts'];
        final revision = await changes(since);
        if (auth == null && !sessions.valid(token)) {
          throw const WebProblem(401, 'Browser session ended.');
        }
        checkAccess();
        result = {
          'revision': revision,
          if (since != null &&
              alerts != null &&
              mode != null &&
              since < revision)
            'alerts': alerts(since, mode == 'preview'),
          if (callStatus != null) 'call': callStatus(),
        };
      } else if (path == '/api/alert-chat' &&
          request.method == 'GET' &&
          alertChat != null) {
        final id = int.tryParse(request.uri.queryParameters['id'] ?? '');
        result = (id == null ? null : alertChat(id)) ??
            (throw const WebProblem(404, 'This notification has expired.'));
      } else if (path == '/api/chats' && request.method == 'POST') {
        final data = await readBody(request);
        final address = data['address'], recipients = data['recipients'];
        checkAccess();
        if (recipients != null && newConversation != null) {
          if (recipients is! List ||
              recipients.isEmpty ||
              recipients.length > 32 ||
              recipients.any((a) => a is! String || a.length > 254))
            throw const WebProblem(400, 'Invalid group recipients.');
          result = await newConversation(List<String>.from(recipients));
        } else {
          if (address is! String || address.length > 254)
            throw const WebProblem(400, 'Invalid recipient.');
          result = await newChat(address.trim());
        }
      } else if (path == '/api/chats' && request.method == 'GET') {
        result = await chats(offset);
      } else if (path == '/api/search' &&
          request.method == 'GET' &&
          search != null) {
        final term = (request.uri.queryParameters['q'] ?? '').trim();
        if (term.isEmpty || term.length > 256)
          throw const WebProblem(400, 'Enter 1–256 characters to search.');
        result = search(term, offset);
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
        final effect = checkedEffect(request.uri.queryParameters['effect']);
        final kind = request.uri.queryParameters['kind'];
        if (kind != null && !{'voice', 'sticker'}.contains(kind))
          throw const WebProblem(400, 'Unknown attachment type.');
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
            bytes,
            effect,
            kind,
            request.uri.queryParameters.containsKey('part')
                ? checkedPart(
                    int.tryParse(request.uri.queryParameters['part']!) ?? -1)
                : null);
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
        await enqueue(
            chat,
            text,
            parent as String?,
            checkedEffect(body['effect']),
            checkedSpans(text, body['spans']),
            checkedPart(body['part']));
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
