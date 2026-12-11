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
      CREATE TABLE IF NOT EXISTS message_extra (id TEXT PRIMARY KEY, effect TEXT, edited INTEGER, withdrawn INTEGER DEFAULT 0, edits INTEGER DEFAULT 0);
      CREATE TABLE IF NOT EXISTS pending_change (chat TEXT,target TEXT,sender TEXT,time INTEGER,text TEXT,withdrawn INTEGER,PRIMARY KEY(chat,target,sender,time,withdrawn));
      CREATE TABLE IF NOT EXISTS reaction (chat TEXT,target TEXT,sender TEXT,part INTEGER,icon TEXT,time INTEGER,PRIMARY KEY(chat,target,sender,part));
      CREATE TABLE IF NOT EXISTS media_kind (record TEXT PRIMARY KEY, kind TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS reply (id TEXT PRIMARY KEY, parent TEXT NOT NULL, part TEXT);
      CREATE INDEX IF NOT EXISTS reply_parent ON reply(parent);
      CREATE TABLE IF NOT EXISTS preference (name TEXT PRIMARY KEY, value TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS cloud_chat (alias TEXT PRIMARY KEY, chat_id TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS cloud_file (record TEXT PRIMARY KEY, guid TEXT NOT NULL, name TEXT NOT NULL, bytes INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS live_file (record TEXT PRIMARY KEY, data TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS message_file (message TEXT, guid TEXT, PRIMARY KEY(message,guid));
      CREATE TABLE IF NOT EXISTS portrait (hash TEXT PRIMARY KEY,mime TEXT NOT NULL, data BLOB NOT NULL);
      CREATE TABLE IF NOT EXISTS contact_portrait (address TEXT PRIMARY KEY COLLATE NOCASE,hash TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS vcard_etag (url TEXT PRIMARY KEY,tag TEXT NOT NULL);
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
    db.commits.listen((_) => notify());
  }
  void notify() {
    _revision++;
    _changed.complete();
    _changed = Completer<void>();
  }

  final _typing = <(String, String), Timer>{};
  void typing(String chat, String sender, bool on) {
    final key = (chat, sender);
    final previous = _typing.remove(key);
    previous?.cancel();
    if (on)
      _typing[key] = Timer(const Duration(seconds: 10), () {
        _typing.remove(key);
        notify();
      });
    if (on != (previous != null)) notify();
  }

  List<Row> chats(int offset) => db.select('''
    SELECT c.id, coalesce(contact.name,c.name) AS name, c.members,
           (SELECT json_group_array(coalesce(n.name, substr(p.value,instr(p.value,':')+1)))
              FROM json_each(c.members) p LEFT JOIN contact n ON n.address=p.value) AS memberNames,
           (SELECT json_group_array(cp.hash) FROM json_each(c.members) p LEFT JOIN contact_portrait cp ON cp.address=p.value) AS photos,
           pin.rowid IS NOT NULL AS pinned, c.group_name, c.unread, CASE WHEN x.effect='com.apple.MobileSMS.expressivesend.invisibleink' THEN 'Invisible ink' ELSE m.text END AS preview, m.time
    FROM chat c LEFT JOIN pin ON pin.chat_id=c.id LEFT JOIN contact ON contact.address=c.id LEFT JOIN message m ON m.rowid = (
      SELECT rowid FROM message WHERE chat_id=c.id ORDER BY time DESC, rowid DESC LIMIT 1) LEFT JOIN message_extra x ON x.id=m.id
    ORDER BY pinned DESC, pin.rowid, m.time DESC, c.rowid DESC LIMIT 50 OFFSET ?
  ''', [offset]).map((r) {
        final names = List<String>.from(jsonDecode(r['memberNames'] as String));
        return {
          ...r,
          'name':
              r['group_name'] ?? (names.isEmpty ? r['name'] : names.join(', ')),
          'memberNames': names,
          'typing': _typing.keys
              .where((pair) => pair.$1 == r['id'])
              .map((pair) => pair.$2)
              .toList(),
          'photos': jsonDecode(r['photos'] as String),
          'pinned': r['pinned'] == 1,
          'members': jsonDecode(r['members'] as String),
          'unread': r['unread'] == 1
        };
      }).toList();

  void movePin(String id, String before) {
    if (id == before) return;
    db.execute('BEGIN IMMEDIATE');
    try {
      final pins = db
          .select('SELECT chat_id FROM pin ORDER BY rowid')
          .map((r) => r['chat_id'] as String)
          .toList();
      if (!pins.remove(id) || !pins.contains(before))
        throw const WebProblem(409, 'Pinned conversations changed.');
      pins.insert(pins.indexOf(before), id);
      db.execute('DELETE FROM pin');
      for (final chat in pins) {
        db.execute('INSERT INTO pin VALUES(?)', [chat]);
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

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
        """SELECT m.*, x.effect, x.edited,x.edits, coalesce(x.withdrawn,0) AS withdrawn,
           (SELECT count(*) FROM reply rr JOIN message child ON child.id=rr.id WHERE rr.parent=m.id AND child.chat_id=m.chat_id) AS replyCount,
           (SELECT count(*) FROM reply rr JOIN message child ON child.id=rr.id WHERE rr.parent=r.parent AND child.chat_id=m.chat_id) AS threadCount,
           (SELECT json_group_array(json_object('icon',a.icon,'sender',a.sender,'part',a.part)) FROM reaction a WHERE a.target=m.id AND a.chat=m.chat_id AND a.icon IS NOT NULL) AS reactions, (SELECT json_group_array(json_object('record',f.record,'name',f.name,'mime',f.mime,'bytes',f.bytes,'kind',k.kind))
             FROM message_file mf JOIN cloud_file f ON f.guid=mf.guid LEFT JOIN media_kind k ON k.record=f.record WHERE mf.message=m.id) AS files, r.parent, CASE WHEN qx.effect='com.apple.MobileSMS.expressivesend.invisibleink' THEN 'Invisible ink' ELSE q.text END AS quote, q.mine AS quote_mine, coalesce(author.name,q.sender) AS quote_sender, coalesce(contact.name,m.sender) AS display_sender
           FROM message m LEFT JOIN message_extra x ON x.id=m.id LEFT JOIN reply r ON r.id=m.id
           LEFT JOIN message q ON q.id=r.parent AND q.chat_id=m.chat_id
           LEFT JOIN message_extra qx ON qx.id=q.id
           LEFT JOIN contact author ON author.address=q.sender
           LEFT JOIN contact ON contact.address=m.sender
           WHERE m.chat_id=? ORDER BY m.time DESC,m.rowid DESC LIMIT 50 OFFSET ?""",
        [id, offset]);
    if (offset == 0 && thread['unread'] == 1)
      db.execute('UPDATE chat SET unread=0 WHERE id=?', [id]);
    return rows
        .map((r) => {
              ...r,
              'files':
                  r['withdrawn'] == 1 ? [] : jsonDecode(r['files'] as String),
              'reactions': jsonDecode(r['reactions'] as String),
              'mine': r['mine'] == 1,
              'failed': r['status'] == 'failed'
            })
        .toList();
  }

  List<Row> thread(String chat, String root, int offset) => db
      .select("""
    SELECT m.id,m.text,m.time,m.mine,coalesce(c.name,m.sender) AS sender,x.effect,coalesce(x.withdrawn,0) AS withdrawn
    FROM message m LEFT JOIN contact c ON c.address=m.sender LEFT JOIN reply r ON r.id=m.id LEFT JOIN message_extra x ON x.id=m.id
    WHERE m.chat_id=? AND (m.id=? OR r.parent=?) ORDER BY m.id!=?,m.time,m.rowid LIMIT 50 OFFSET ?
  """, [chat, root, root, root, offset])
      .map((r) => <String, Object?>{...r, 'mine': r['mine'] == 1})
      .toList();

  List<Row> library(String kind, String search, int offset) => db.select("""
    SELECT f.record,f.name,f.mime,f.bytes,k.kind FROM cloud_file f LEFT JOIN media_kind k ON k.record=f.record
    WHERE EXISTS(SELECT 1 FROM message_file mf WHERE mf.guid=f.guid) AND instr(lower(f.name),lower(?)) AND CASE ?
      WHEN 'gif' THEN lower(f.mime)='image/gif' OR lower(f.name) LIKE '%.gif'
      WHEN 'sticker' THEN k.kind='sticker'
      ELSE lower(f.mime) LIKE 'image/%' OR lower(f.name) GLOB '*.jpg' OR lower(f.name) GLOB '*.jpeg' OR lower(f.name) GLOB '*.png' OR lower(f.name) GLOB '*.heic' OR lower(f.name) GLOB '*.gif' END
    ORDER BY f.rowid DESC LIMIT 30 OFFSET ?
  """, [search, kind, offset]).map((r) => <String, Object?>{...r}).toList();

  bool withdrawn(String id) => db.select(
      'SELECT 1 FROM message_extra WHERE id=? AND withdrawn=1',
      [id]).isNotEmpty;
  void setEffect(String id, String? effect) {
    if (effect != null)
      db.execute(
          'INSERT INTO message_extra(id,effect) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET effect=excluded.effect WHERE effect IS NOT excluded.effect',
          [id, effect]);
  }

  void react(String chat, String target, String sender, int part, String? icon,
          int time) =>
      db.execute(
          'INSERT INTO reaction VALUES(?,?,?,?,?,?) ON CONFLICT(chat,target,sender,part) DO UPDATE SET icon=excluded.icon,time=excluded.time WHERE time <= excluded.time',
          [chat, target, sender, part, icon, time]);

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
