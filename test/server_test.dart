import 'dart:convert';
import 'dart:async';
import 'dart:io';
import '../host/server.dart';
import '../host/gifs.dart';
import '../host/sessions.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

Future<void> main() async {
  const key = 'local-test-key-0123456789abcdef0123456789';
  var allowed = true;
  final queue = <String>[];
  final temp = await Directory.systemTemp.createTemp('inbox-media-test');
  final gif = File('${temp.path}/original');
  final other = File('${temp.path}/other');
  await gif.writeAsBytes(
      base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw=='));
  await other.writeAsString('<html>example</html>');
  String? uploadEffect, uploadKind;
  final changed = Completer<int>();
  final database = sqlite3.openInMemory();
  final server = await serveInbox(
    key: key,
    database: database,
    port: 0,
    attachment: (id) async => id == 'gif' ? gif : other,
    setPinned: (id, value) {
      if (id != 'chat+1') throw const WebProblem(404, 'Unknown chat');
    },
    contacts: (q) => [
      {'name': 'Test contact', 'address': 'tel:+12345678901'}
    ],
    search: (term, offset) => {'query': term, 'offset': offset},
    unmatched: (term, offset) => [
      {'q': term, 'offset': offset}
    ],
    setContactName: (chat, address, name) {},
    renameGroup: (chat, name) async => {'group_name': name},
    setPortrait: (chat, art, photo) => art,
    thread: (chat, root, offset, part) => chat == 'chat+1' && root == 'original'
        ? [
            {'text': 'root'}
          ]
        : [],
    library: (kind, search, offset, chat) => [
      {'kind': kind, if (chat != null) 'chat': chat}
    ],
    messageAction: (chat, data) async {
      if (chat != 'chat+1') throw const WebProblem(404, 'Unknown');
    },
    callAction: (chat, data) async => {'call': null},
    setReadReceipts: (on) {},
    signal: (chat, data) async {},
    movePin: (chat, before) {},
    newConversation: (addresses) async => {'count': addresses.length},
    alerts: (since, preview) => [
      {'id': 2, if (preview) 'body': 'Hello'}
    ],
    alertChat: (id) => id == 2 ? {'id': 'chat+1'} : null,
    changes: (previous) async => previous == 1 ? changed.future : 1,
    accountStatus: () => {'stage': 'hardware'},
    setup: (data) async => {'stage': 'account'},
    newChat: (address) async => {'name': address},
    loadAsset: (name) => File('web/$name').readAsBytes(),
    checkAccess: () {
      if (!allowed) throw const WebProblem(403, 'Locked');
    },
    chats: (offset) async => offset == 0
        ? [
            {'id': 'chat+1', 'name': 'Test'}
          ]
        : [],
    messages: (id, offset) async {
      if (id != 'chat+1') throw const WebProblem(404, 'Missing');
      return [
        {'text': 'Hello', 'mine': false}
      ];
    },
    locate: (id, parent) => id == 'chat+1' && parent == 'original'
        ? 50
        : throw const WebProblem(404, 'Missing'),
    sendFile: (id, name, mime, parent, bytes, effect, kind, part) async {
      uploadEffect = effect;
      uploadKind = kind;
      final data = await bytes.expand((chunk) => chunk).toList();
      if (id != 'chat+1' || name != 'test.bin' || data.length != 3)
        throw StateError('Invalid upload');
    },
    enqueue: (id, text, parent, effect, spans, part) async =>
        queue.add('$id $text ${effect ?? ""}'),
  );
  final client = HttpClient();
  Future<(int, String)> call(String path, {String? auth, String? body}) async {
    final url = Uri.parse('http://127.0.0.1:${server.port}$path');
    final req = await client.openUrl(body == null ? 'GET' : 'POST', url);
    if (auth != null) req.headers.set('Authorization', 'Bearer $auth');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(body);
    }
    final response = await req.close();
    return (response.statusCode, await utf8.decodeStream(response));
  }

  void check(bool value, String test) {
    if (!value) throw StateError(test);
  }

  Future<(int, Cookie?)> browser(String method,
      {String? auth,
      Cookie? cookie,
      bool header = true,
      String site = 'same-origin'}) async {
    final req = await client.openUrl(
        method, Uri.parse('http://127.0.0.1:${server.port}/api/session'));
    if (header) req.headers.set('X-OBWeb', '1');
    req.headers.set('Sec-Fetch-Site', site);
    req.headers.set('Origin', 'https://inbox.example');
    if (auth != null) req.headers.set('Authorization', 'Bearer $auth');
    if (cookie != null) req.cookies.add(cookie);
    final res = await req.close();
    await res.drain<void>();
    return (res.statusCode, res.cookies.firstOrNull);
  }

  try {
    check(server.address.isLoopback, 'Local servers bind only to loopback');
    check((await browser('POST')).$1 == 401, 'No anonymous login');
    final login = await browser('POST', auth: key);
    final cookie = login.$2!;
    check(
        login.$1 == 200 &&
            cookie.httpOnly &&
            cookie.secure &&
            cookie.sameSite == SameSite.strict &&
            cookie.path == '/api/' &&
            cookie.domain == null &&
            cookie.maxAge! > 0 &&
            cookie.value != key,
        'Persistent private browser cookie');
    check(
        BrowserSessions(database, key).valid(cookie.value) &&
            !BrowserSessions(database, 'rotated').valid(cookie.value),
        'Restart and key rotation');
    check(
        (await browser('POST', cookie: cookie)).$1 == 200 &&
            (await browser('GET', cookie: cookie)).$1 == 200 &&
            (await browser('POST', cookie: cookie, auth: 'bad')).$1 == 401 &&
            (await browser('GET', cookie: cookie, header: false)).$1 == 401 &&
            (await browser('DELETE', cookie: cookie, site: 'cross-site')).$1 ==
                401,
        'Only same-origin session requests');
    database.execute('UPDATE browser_session SET expires=?',
        [DateTime.now().add(const Duration(days: 3)).millisecondsSinceEpoch]);
    final renewed = (await browser('POST', cookie: cookie)).$2;
    check(renewed?.value == cookie.value && renewed?.maxAge == cookie.maxAge,
        'Returning browser renews a valid session');
    final otherBrowser = (await browser('POST', auth: key)).$2!;
    final logout = await browser('DELETE', cookie: cookie);
    check(
        logout.$1 == 200 &&
            logout.$2?.maxAge == 0 &&
            (await browser('POST', cookie: cookie)).$1 == 401 &&
            (await browser('GET', cookie: otherBrowser)).$1 == 200,
        'Log out only the current browser and revoke its token');
    database.execute('UPDATE browser_session SET expires=0');
    check((await browser('POST', cookie: otherBrowser)).$1 == 401,
        'Expired session cannot renew');
    for (final path in assets.keys) {
      if (path.endsWith('.woff2')) {
        final response = await (await client
                .getUrl(Uri.parse('http://127.0.0.1:${server.port}$path')))
            .close();
        final bytes = await response.expand((chunk) => chunk).toList();
        check(
            response.headers.contentType?.mimeType == 'font/woff2' &&
                ascii.decode(bytes.take(4).toList()) == 'wOF2',
            'Local WOFF2 font');
        continue;
      }
      check((await call(path)).$1 == 200, 'Bundled asset $path');
    }
    check((await call('/api/chats')).$1 == 401, 'Private list');
    const rename = '/api/group-name?chat=team';
    check(
        (await call(rename, body: '{"name":"Book club"}')).$1 == 401 &&
            (await call(rename,
                        auth: key, body: jsonEncode({'name': 'X' * 257})))
                    .$1 ==
                400 &&
            (await call(rename, auth: key, body: '{"name":" Book club "}'))
                    .$2 ==
                '{"group_name":"Book club"}',
        'Private group-name changes validate before dispatch');
    check(
        (await call('/api/search?q=blue')).$1 == 401 &&
            (await call('/api/search?q=%20', auth: key)).$1 == 400 &&
            (await call('/api/search?q=blue&offset=50', auth: key)).$2 ==
                '{"query":"blue","offset":50}',
        'Private paginated inbox search');
    const photoRoute = '/api/portrait?chat=chat%2B1';
    check(
        (await call(photoRoute, body: '{"choice":"fox"}')).$1 == 401 &&
            (await call(photoRoute, auth: key, body: '{"choice":"../invalid"}'))
                    .$1 ==
                400 &&
            (await call(photoRoute, auth: key, body: '{"choice":"fox"}')).$2 ==
                '{"portraitChoice":"fox"}',
        'Private validated portrait selection');
    check((await call('/api/chats', auth: 'wrong')).$1 == 401, 'Bad key');
    const archive = '/api/unmatched?q=hello&offset=50';
    check(
        (await call(archive)).$1 == 401 &&
            (await call(archive, auth: key)).$2 ==
                '[{"q":"hello","offset":50}]' &&
            (await call(archive, auth: key, body: '{}')).$1 != 200,
        'Authenticated read-only unmatched messages');
    const changeName = '/api/contact-name?chat=team';
    check(
        (await call(changeName, auth: key, body: '{"name":1}')).$1 == 400 &&
            (await call(changeName,
                        auth: key,
                        body:
                            '{"address":"mailto:a@example.org","name":"Ren"}'))
                    .$1 ==
                200,
        'Validated contact names');
    check((await call('/api/chats', auth: key)).$2.contains('chat+1'),
        'Chat list');
    check((await call('/api/chats?offset=50', auth: key)).$2 == '[]',
        'Pagination');
    check((await call('/api/chats?offset=-1', auth: key)).$1 == 400,
        'Invalid page');
    const path = '/api/messages?chat=chat%2B1';
    check((await call(path, auth: key)).$2.contains('Hello'), 'Read thread');
    check((await call('/api/messages?chat=missing', auth: key)).$1 == 404,
        'Unknown thread');
    check((await call(path, body: '{"text":"hi"}')).$1 == 401,
        'Unauthenticated write');
    check((await call(path, auth: key, body: '{')).$1 == 400, 'Malformed JSON');
    check((await call(path, auth: key, body: '{"text":" "}')).$1 == 400,
        'Empty text');
    check((await call(path, auth: key, body: 'x' * 65537)).$1 == 413,
        'Bounded body');
    check((await call(path, auth: key, body: '{"text":"hi"}')).$1 == 202,
        'Queue reply');
    const locate = '/api/locate?chat=chat%2B1&id=original';
    check(
        (await call(locate)).$1 == 401 &&
            (await call(locate, auth: key)).$2 == '{"offset":50}',
        'Authenticated quote locator');
    check(
        (await call('/api/locate?chat=another&id=original', auth: key)).$1 ==
            404,
        'Chat-bound lookup');
    check(
        (await call(path, auth: key, body: '{"text":"test","parent":false}'))
                .$1 ==
            400,
        'Invalid reply reference');
    const upload = '/api/files?chat=chat%2B1&name=test.bin';
    check(
        (await call(upload, body: 'abc')).$1 == 401 &&
            (await call(upload, auth: key, body: 'abc')).$1 == 202,
        'Authorized file upload');
    check(
        (await call('/api/files?chat=c&name=a%2Fb', auth: key, body: 'abc'))
                .$1 ==
            400,
        'Invalid file name');
    const effect = 'com.apple.messages.effect.CKConfettiEffect';
    check(
        (await call(path,
                        auth: key,
                        body: jsonEncode({'text': 'party', 'effect': effect})))
                    .$1 ==
                202 &&
            queue.last.endsWith(effect),
        'Native effect passed to sender');
    check(
        (await call(path, auth: key, body: '{"text":"bad","effect":"invalid"}'))
                .$1 ==
            400,
        'Unknown effects rejected');
    check(
        (await call('$upload&effect=$effect&kind=sticker',
                        auth: key, body: 'abc'))
                    .$1 ==
                202 &&
            uploadEffect == effect &&
            uploadKind == 'sticker',
        'Effect and sticker kind passed to upload');
    check(
        (await call('/api/library?kind=photo&chat=chat%2B1', auth: key)).$2 ==
            '[{"kind":"photo","chat":"chat+1"}]',
        'Scoped photo library');
    for (final route in [
      '/api/thread?chat=chat%2B1&root=original',
      '/api/library?kind=gif'
    ]) {
      check(
          (await call(route)).$1 == 401 &&
              (await call(route, auth: key)).$1 == 200,
          'Private feature route $route');
    }
    check(
        (await call('/api/action?chat=chat%2B1', body: '{}')).$1 == 401 &&
            (await call('/api/action?chat=chat%2B1', auth: key, body: '{}'))
                    .$1 ==
                200,
        'Private message action');
    check((await call('/api/attachment?id=other&audio=1', auth: key)).$1 == 415,
        'Audio preview content validation');
    final tenor = GifSearch();
    final items = tenor.parseResults("""
      <a href="/view/happy-gif-123"><picture><img src="https://media.tenor.com/abc/happy.gif"></picture></a>
      <a href="/view/happy-gif-123"><img src="https://media.tenor.com/abc/happy.gif"></a>
      <a href="/view/other-456"><img src="https://media.tenor.com.example.org/abc/other.gif"></a>
      <a href="/view/other-789"><img src="https://media.tenor.com/abc/still.webp"></a>
      <a href="/view/other-890"><img src="http://localhost/abc/private.gif"></a>
    """);
    check(
        items.single['name'] == 'happy.gif' &&
            items.single['source'] == 'https://tenor.com/view/happy-gif-123' &&
            items.single['record'] == 'tenor:123',
        'Only unique Tenor GIFs from allowed hosts');
    tenor.http.close(force: true);
    for (final route in [
      '/api/gifs?q=test',
      '/api/gif?id=unknown',
      '/api/portrait?id=unknown'
    ]) {
      check((await call(route)).$1 == 401, 'Authenticated media $route');
    }
    check(
        (await call('/api/gif?id=unknown', auth: key)).$1 == 404 &&
            (await call('/api/gifs?q=', auth: key)).$1 == 400,
        'Reject invalid GIF download or empty search');
    for (final route in [
      '/api/call?chat=test',
      '/api/read-receipts',
      '/api/signal?chat=test',
      '/api/move-pin?chat=test'
    ]) {
      check((await call(route, body: '{}')).$1 == 401,
          'Authenticated control $route');
    }
    check(
        (await call('/api/chats',
                    auth: key, body: '{"recipients":["a@b.co","b@c.co"]}'))
                .$2 ==
            '{"count":2}',
        'Group recipients passed to transport');
    check(
        (await call('/api/chats', auth: key, body: '{"recipients":[true]}'))
                .$1 ==
            400,
        'Group recipient type checked');
    const pin = '/api/pin?chat=chat%2B1';
    check(
        (await call(pin, body: '{"pinned":true}')).$1 == 401 &&
            (await call(pin, auth: key, body: '{"pinned":true}')).$2 ==
                '{"pinned":true}',
        'Authenticated pin');
    check((await call(pin, auth: key, body: '{"pinned":1}')).$1 == 400,
        'Pin type');
    check(
        (await call('/api/contacts?q=test')).$1 == 401 &&
            (await call('/api/contacts?q=test', auth: key))
                .$2
                .contains('Test contact'),
        'Private contact search');
    const preview = '/api/attachment?id=gif&preview=1';
    check((await call(preview)).$1 == 401, 'Preview requires authentication');
    final req = await client
        .getUrl(Uri.parse('http://127.0.0.1:${server.port}$preview'));
    req.headers.set('Authorization', 'Bearer $key');
    final image = await req.close();
    check(
        image.headers.contentType?.mimeType == 'image/gif' &&
            image.headers.value('Cache-Control') == 'no-store',
        'Private inline GIF MIME');
    check(
        base64Encode(await image.expand((s) => s).toList()) ==
            base64Encode(await gif.readAsBytes()),
        'GIF preserves source bytes');
    check(
        (await call('/api/attachment?id=other&preview=1', auth: key)).$1 == 415,
        'Unrecognized preview content');
    check(
        (await call('/api/changes')).$1 == 401, 'Private change notifications');
    final update = call('/api/changes?since=1', auth: key);
    changed.complete(2);
    check((await update).$2 == '{"revision":2}', 'Wake waiting client');
    check(
        (await call('/api/changes?alerts=preview', auth: key)).$2 ==
            '{"revision":1}',
        'No alerts on first load');
    check(
        (await call('/api/changes?since=1&alerts=private', auth: key)).$2 ==
            '{"revision":2,"alerts":[{"id":2}]}',
        'No message text by default');
    check(
        (await call('/api/alert-chat?id=2')).$1 == 401 &&
            (await call('/api/alert-chat?id=2', auth: key)).$1 == 200 &&
            (await call('/api/alert-chat?id=9', auth: key)).$1 == 404,
        'Private notification navigation');
    for (final invalid in [
      [
        {
          'start': 1,
          'end': 2,
          'styles': ['bold']
        }
      ],
      [
        {
          'start': 0,
          'end': 3,
          'styles': ['bold', 'ripple']
        }
      ],
      [
        {
          'start': 0,
          'end': 3,
          'styles': ['unknown']
        }
      ],
      [
        {
          'start': 0,
          'end': 3,
          'styles': ['bold']
        },
        {
          'start': 2,
          'end': 3,
          'styles': ['italic']
        }
      ],
      [
        {
          'start': -1,
          'end': 1,
          'styles': ['bold']
        }
      ],
    ]) {
      check(
          (await call(path,
                      auth: key,
                      body: jsonEncode({'text': '🎉x', 'spans': invalid})))
                  .$1 ==
              400,
          'Reject malformed rich text');
    }
    check(
        (await call(path, auth: key, body: '{"text":"hi","part":false}')).$1 ==
            400,
        'Validate selected part');
    allowed = false;
    check((await call(path, auth: key)).$1 == 403, 'Locked read');
    check((await call(path, auth: key, body: '{"text":"blocked"}')).$1 == 403,
        'Locked write');
    check(queue.length == 2 && queue.first == 'chat+1 hi ',
        'Only accepted send reached queue');
    print('Web host checks passed.');
  } finally {
    client.close(force: true);
    await server.close(force: true);
    database.dispose();
    await temp.delete(recursive: true);
  }
}
