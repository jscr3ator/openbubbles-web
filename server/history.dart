import 'dart:async';
import 'dart:convert';
import 'package:sqlite3/sqlite3.dart' show Database, sqlite3;
import '../host/server.dart';

class History {
  final Database db;
  int _revision = DateTime.now().microsecondsSinceEpoch;
  var _changed = Completer<void>();
  Future<int> changes(int? previous) async {
    if (previous == _revision) {
      await _changed.future
          .timeout(const Duration(seconds: 22), onTimeout: () {});
    }
    return _revision;
  }

  History(String path) : db = sqlite3.open(path) {
    db.execute('PRAGMA foreign_keys=ON');
    db.execute('''
      CREATE TABLE IF NOT EXISTS chat (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, members TEXT NOT NULL,
        sender TEXT NOT NULL, guid TEXT, group_name TEXT, unread INTEGER NOT NULL DEFAULT 0
      );
      CREATE TABLE IF NOT EXISTS message (
        id TEXT PRIMARY KEY, chat_id TEXT NOT NULL REFERENCES chat(id),
        sender TEXT NOT NULL, text TEXT NOT NULL, mine INTEGER NOT NULL,
        time INTEGER NOT NULL, status TEXT NOT NULL
      );
      CREATE INDEX IF NOT EXISTS thread_time ON message(chat_id,time DESC);
    ''');
    db.execute("""
      CREATE TABLE IF NOT EXISTS pin (chat_id TEXT PRIMARY KEY REFERENCES chat(id));
      CREATE TABLE IF NOT EXISTS reply (id TEXT PRIMARY KEY, parent TEXT NOT NULL, part TEXT);
      CREATE TABLE IF NOT EXISTS preference (name TEXT PRIMARY KEY, value TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS cloud_chat (alias TEXT PRIMARY KEY, chat_id TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS cloud_file (record TEXT PRIMARY KEY, guid TEXT NOT NULL, name TEXT NOT NULL, bytes INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS live_file (record TEXT PRIMARY KEY, data TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS message_file (message TEXT, guid TEXT, PRIMARY KEY(message,guid));
      CREATE TABLE IF NOT EXISTS contact (address TEXT PRIMARY KEY COLLATE NOCASE, name TEXT NOT NULL);
    """);
    db.execute(
        'CREATE INDEX IF NOT EXISTS cloud_file_guid ON cloud_file(guid)');
    if (!db
        .select('PRAGMA table_info(cloud_file)')
        .any((r) => r['name'] == 'mime')) {
      db.execute('ALTER TABLE cloud_file ADD COLUMN mime TEXT');
    }
    // A crash between network submission and confirmation has an unknown outcome.
    db.execute(
        "UPDATE message SET status='unconfirmed' WHERE status='sending'");
    db.commits.listen((_) {
      _revision++;
      _changed.complete();
      _changed = Completer<void>();
    });
  }

  List<Row> chats(int offset) => db.select('''
    SELECT c.id, coalesce(contact.name,c.name) AS name, c.members,
           (SELECT json_group_array(coalesce(n.name, substr(p.value,instr(p.value,':')+1)))
              FROM json_each(c.members) p LEFT JOIN contact n ON n.address=p.value) AS memberNames,
           pin.rowid IS NOT NULL AS pinned, c.group_name, c.unread, m.text AS preview, m.time
    FROM chat c LEFT JOIN pin ON pin.chat_id=c.id LEFT JOIN contact ON contact.address=c.id LEFT JOIN message m ON m.rowid = (
      SELECT rowid FROM message WHERE chat_id=c.id ORDER BY time DESC, rowid DESC LIMIT 1)
    ORDER BY pinned DESC, pin.rowid, m.time DESC, c.rowid DESC LIMIT 50 OFFSET ?
  ''', [offset]).map((r) {
        final names = List<String>.from(jsonDecode(r['memberNames'] as String));
        return {
          ...r,
          'name':
              r['group_name'] ?? (names.isEmpty ? r['name'] : names.join(', ')),
          'memberNames': names,
          'pinned': r['pinned'] == 1,
          'members': jsonDecode(r['members'] as String),
          'unread': r['unread'] == 1
        };
      }).toList();

  void setPinned(String id, bool pinned) {
    chat(id);
    db.execute(
        pinned
            ? 'INSERT OR IGNORE INTO pin VALUES(?)'
            : 'DELETE FROM pin WHERE chat_id=?',
        [id]);
  }

  List<Row> contacts(String term) => db
      .select(
          'SELECT address,name FROM contact WHERE instr(lower(name),lower(?)) OR instr(lower(address),lower(?)) ORDER BY name COLLATE NOCASE,address LIMIT 8',
          [term, term])
      .map((r) => <String, Object?>{...r})
      .toList();

  List<Row> messages(String id, int offset) {
    final thread = chat(id);
    final rows = db.select(
        """SELECT m.*, (SELECT json_group_array(json_object('record',f.record,'name',f.name,'mime',f.mime,'bytes',f.bytes))
             FROM message_file mf JOIN cloud_file f ON f.guid=mf.guid WHERE mf.message=m.id) AS files, r.parent, q.text AS quote, q.mine AS quote_mine, coalesce(author.name,q.sender) AS quote_sender, coalesce(contact.name,m.sender) AS display_sender
           FROM message m LEFT JOIN reply r ON r.id=m.id
           LEFT JOIN message q ON q.id=r.parent AND q.chat_id=m.chat_id
           LEFT JOIN contact author ON author.address=q.sender
           LEFT JOIN contact ON contact.address=m.sender
           WHERE m.chat_id=? ORDER BY m.time DESC,m.rowid DESC LIMIT 50 OFFSET ?""",
        [id, offset]);
    if (offset == 0 && thread['unread'] == 1)
      db.execute('UPDATE chat SET unread=0 WHERE id=?', [id]);
    return rows
        .map((r) => {
              ...r,
              'files': jsonDecode(r['files'] as String),
              'mine': r['mine'] == 1,
              'failed': r['status'] == 'failed'
            })
        .toList();
  }

  int locate(String chat, String id) {
    final target = db.select(
        'SELECT time,rowid FROM message WHERE chat_id=? AND id=?',
        [chat, id]).firstOrNull;
    if (target == null)
      throw const WebProblem(404, 'Original message unavailable.');
    final position = db.select(
        'SELECT count(*) AS n FROM message WHERE chat_id=? AND (time,rowid)>(?,?)',
        [chat, target['time'], target['rowid']]).single['n'] as int;
    return (position ~/ 50) * 50;
  }

  Row chat(String id) {
    final rows = db.select('SELECT * FROM chat WHERE id=?', [id]);
    if (rows.isEmpty) throw const WebProblem(404, 'Conversation unavailable.');
    return rows.first;
  }

  String? preference(String key) => db.select(
      'SELECT value FROM preference WHERE name=?',
      [key]).firstOrNull?['value'] as String?;
  void setPreference(String key, String value) =>
      db.execute('INSERT OR REPLACE INTO preference VALUES(?,?)', [key, value]);

  String groupThread(
      List<String> members, String? guid, String? after, String? title) {
    if (guid != null) {
      final known = db.select(
          'SELECT id FROM chat WHERE id=? OR guid=? UNION SELECT chat_id FROM cloud_chat WHERE alias=? LIMIT 1',
          [guid, guid, guid]);
      if (known.isNotEmpty) return known.first['id'] as String;
    }
    final encoded = jsonEncode(members);
    if (after != null) {
      final prior = db.select(
          'SELECT c.id FROM chat c JOIN message m ON m.chat_id=c.id WHERE m.id=? AND c.members=?',
          [after, encoded]);
      if (prior.isNotEmpty) return prior.first['id'] as String;
    }
    final matches = db.select(
        'SELECT id FROM chat WHERE members=? AND (group_name IS ? OR ? IS NULL) LIMIT 2',
        [encoded, title, title]);
    return matches.length == 1
        ? matches.first['id'] as String
        : guid ?? encoded;
  }

  String? lastGuid(String chat) => db.select(
      'SELECT id FROM message WHERE chat_id=? AND status!=? ORDER BY time DESC,rowid DESC LIMIT 1',
      [chat, 'failed']).firstOrNull?['id'] as String?;

  Row replyTarget(String chat, String id) {
    final row = db.select(
        'SELECT m.id,m.text,r.parent,r.part FROM message m LEFT JOIN reply r ON r.id=m.id WHERE m.chat_id=? AND m.id=?',
        [chat, id]).firstOrNull;
    if (row == null)
      throw const WebProblem(400, 'The original message is unavailable.');
    return row;
  }

  void linkReply(String id, String parent, String? part) => db.execute(
      'INSERT OR REPLACE INTO reply VALUES(?,?,?)', [id, parent, part]);

  void saveChat(String id, List<String> members, String sender, String? guid,
      String? groupName) {
    final name = groupName ??
        members
            .map((m) => m.replaceFirst(RegExp('^(mailto:|tel:)'), ''))
            .join(', ');
    db.execute('''
      INSERT INTO chat(id,name,members,sender,guid,group_name) VALUES(?,?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET members=excluded.members, sender=excluded.sender,
        guid=coalesce(excluded.guid,chat.guid), group_name=coalesce(excluded.group_name,chat.group_name),
        name=coalesce(excluded.group_name,chat.group_name,excluded.name)
    ''', [id, name, jsonEncode(members), sender, guid, groupName]);
  }

  void saveMessage(String id, String chatId, String sender, String text,
      bool mine, int time, String status,
      {bool historical = false}) {
    db.execute('INSERT OR IGNORE INTO message VALUES(?,?,?,?,?,?,?)',
        [id, chatId, sender, text, mine ? 1 : 0, time, status]);
    if (!mine && !historical && db.updatedRows != 0)
      db.execute('UPDATE chat SET unread=1 WHERE id=?', [chatId]);
  }

  void confirm(String id, String status) => db.execute(
      "UPDATE message SET status=? WHERE id=? AND mine=1 AND (status NOT IN ('delivered','read') OR (status='delivered' AND ?='read'))",
      [status, id, status]);
}
