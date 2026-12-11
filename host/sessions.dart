import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart' show Database;

class BrowserSessions {
  final Database db;
  final Hmac _mac;
  final _random = Random.secure();
  static const _name = 'obweb-session';
  static const _lifetime = Duration(days: 400);

  BrowserSessions(this.db, String key) : _mac = Hmac(sha256, utf8.encode(key)) {
    db.execute('CREATE TABLE IF NOT EXISTS browser_session '
        '(digest TEXT PRIMARY KEY, expires INTEGER NOT NULL)');
  }

  // A key rotation invalidates every session. Only digests go into SQLite.
  String _digest(String token) => _mac.convert(utf8.encode(token)).toString();

  String? token(HttpRequest request) {
    // Cross-origin forms and image loads cannot set this header. No CORS.
    if (request.headers.value('X-OBWeb') != '1') return null;
    final site = request.headers.value('Sec-Fetch-Site');
    if (site != null && site != 'same-origin') return null;
    return request.cookies.where((c) => c.name == _name).firstOrNull?.value;
  }

  bool valid(String? token) =>
      token != null &&
      db.select('SELECT 1 FROM browser_session WHERE digest=? AND expires>?',
          [_digest(token), DateTime.now().millisecondsSinceEpoch]).isNotEmpty;

  void _cookie(HttpRequest request, String token) {
    final origin = Uri.tryParse(request.headers.value('Origin') ?? '');
    final local = origin?.scheme == 'http' &&
        const {'127.0.0.1', 'localhost', '::1'}.contains(origin?.host);
    request.response.cookies.add(Cookie(_name, token)
      ..path = '/api/'
      ..httpOnly = true
      ..secure = !local
      ..sameSite = SameSite.strict
      ..maxAge = token.isEmpty ? 0 : _lifetime.inSeconds);
  }

  void login(HttpRequest request) {
    final now = DateTime.now();
    final value =
        base64Url.encode(List.generate(32, (_) => _random.nextInt(256)));
    db.execute('DELETE FROM browser_session WHERE expires<=? OR digest=?',
        [now.millisecondsSinceEpoch, _digest(token(request) ?? '')]);
    db.execute('INSERT INTO browser_session VALUES (?,?)',
        [_digest(value), now.add(_lifetime).millisecondsSinceEpoch]);
    _cookie(request, value);
  }

  void logout(HttpRequest request, String value) {
    db.execute('DELETE FROM browser_session WHERE digest=?', [_digest(value)]);
    _cookie(request, '');
  }

  void renew(HttpRequest request, String value) {
    final expiry = DateTime.now().add(_lifetime);
    db.execute(
        'UPDATE browser_session SET expires=? WHERE digest=? AND expires<?', [
      expiry.millisecondsSinceEpoch,
      _digest(value),
      expiry.subtract(const Duration(days: 1)).millisecondsSinceEpoch
    ]);
    if (db.updatedRows > 0) _cookie(request, value);
  }
}
