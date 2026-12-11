import 'dart:async';
import 'dart:convert';
import 'package:sqlite3/sqlite3.dart'
    show AllowedArgumentCount, Database, sqlite3;
import '../host/server.dart';
import 'body.dart';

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

  // Only live, newly inserted messages enter this short-lived notification list.
  final _alerts = <int, (String, String)>{};
  void incoming(String chat, String message) {
    notify();
    _alerts[_revision] = (chat, message);
    if (_alerts.length > 100) _alerts.remove(_alerts.keys.first);
  }

  Row? alertChat(int revision) {
    final event = _alerts[revision];
    if (event == null) return null;
    return _chatRows(0, where: 'WHERE c.id=?', args: [event.$1], limit: 1)
        .firstOrNull;
  }

  List<Row> alerts(int since, bool previews) {
    final result = <Row>[];
    for (final event in _alerts.entries) {
      if (event.key <= since) continue;
      final (chat, message) = event.value;
      final row = db.select("""
        SELECT CASE WHEN x.effect='com.apple.MobileSMS.expressivesend.invisibleink'
          THEN 'Invisible ink' ELSE substr(m.text,1,160) END AS body
        FROM message m LEFT JOIN message_extra x ON x.id=m.id
        WHERE m.id=? AND m.chat_id=? AND m.mine=0 AND coalesce(x.withdrawn,0)=0
      """, [message, chat]).firstOrNull;
      if (row == null) continue;
      result.add({
        'id': event.key,
        if (previews) 'title': alertChat(event.key)?['name'],
        if (previews) 'body': row['body'],
      });
    }
    return result;
  }

  History(String path) : db = sqlite3.open(path) {
    db.createFunction(
        functionName: 'inbox_lower',
        argumentCount: const AllowedArgumentCount(1),
        deterministic: true,
        function: (args) => (args.single as String?)?.toLowerCase());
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
      CREATE TABLE IF NOT EXISTS group_rename (id TEXT PRIMARY KEY REFERENCES message(id) ON DELETE CASCADE, chat TEXT NOT NULL REFERENCES chat(id), time INTEGER NOT NULL, title TEXT NOT NULL);
      CREATE INDEX IF NOT EXISTS group_rename_time ON group_rename(chat,time DESC,id DESC);
      CREATE TABLE IF NOT EXISTS read_state_time (chat TEXT PRIMARY KEY REFERENCES chat(id), time INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS message_extra (id TEXT PRIMARY KEY, effect TEXT, edited INTEGER, withdrawn INTEGER DEFAULT 0, edits INTEGER DEFAULT 0);
      CREATE TABLE IF NOT EXISTS pending_change (chat TEXT,target TEXT,sender TEXT,time INTEGER,text TEXT,withdrawn INTEGER,PRIMARY KEY(chat,target,sender,time,withdrawn));
      CREATE TABLE IF NOT EXISTS body_part (id TEXT,part INTEGER,ordinal INTEGER,start INTEGER,length INTEGER,runs TEXT NOT NULL,edited INTEGER,edits INTEGER DEFAULT 0,withdrawn INTEGER DEFAULT 0,PRIMARY KEY(id,part));
      CREATE TABLE IF NOT EXISTS pending_part (chat TEXT,target TEXT,sender TEXT,time INTEGER,part INTEGER,runs TEXT,withdrawn INTEGER,PRIMARY KEY(chat,target,sender,time,part,withdrawn));
      CREATE TABLE IF NOT EXISTS reaction (chat TEXT,target TEXT,sender TEXT,part INTEGER,icon TEXT,time INTEGER,PRIMARY KEY(chat,target,sender,part));
      CREATE TABLE IF NOT EXISTS media_kind (record TEXT PRIMARY KEY, kind TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS reply (id TEXT PRIMARY KEY, parent TEXT NOT NULL, part TEXT);
      CREATE INDEX IF NOT EXISTS reply_parent ON reply(parent);
      CREATE TABLE IF NOT EXISTS preference (name TEXT PRIMARY KEY, value TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS unmatched (
        id TEXT PRIMARY KEY, sender TEXT NOT NULL, mine INTEGER NOT NULL, time INTEGER NOT NULL,
        text TEXT NOT NULL, effect TEXT, files TEXT NOT NULL
      );
      CREATE TRIGGER IF NOT EXISTS matched_message AFTER INSERT ON message
        BEGIN DELETE FROM unmatched WHERE id=NEW.id; END;
      CREATE INDEX IF NOT EXISTS unmatched_time ON unmatched(time DESC,id DESC);
      CREATE TABLE IF NOT EXISTS local_name(address TEXT PRIMARY KEY COLLATE NOCASE, name TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS cloud_chat (alias TEXT PRIMARY KEY, chat_id TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS cloud_file (record TEXT PRIMARY KEY, guid TEXT NOT NULL, name TEXT NOT NULL, bytes INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS live_file (record TEXT PRIMARY KEY, data TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS message_file (message TEXT, guid TEXT, PRIMARY KEY(message,guid));
      CREATE INDEX IF NOT EXISTS message_file_guid ON message_file(guid);
      CREATE TABLE IF NOT EXISTS portrait (hash TEXT PRIMARY KEY,mime TEXT NOT NULL, data BLOB NOT NULL);
      CREATE TABLE IF NOT EXISTS contact_portrait (address TEXT PRIMARY KEY COLLATE NOCASE,hash TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS chat_portrait (chat TEXT PRIMARY KEY REFERENCES chat(id), choice TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS group_portrait (chat TEXT PRIMARY KEY REFERENCES chat(id), record TEXT NOT NULL, version TEXT, hash TEXT);
      CREATE TABLE IF NOT EXISTS vcard_etag (url TEXT PRIMARY KEY,tag TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS contact (address TEXT PRIMARY KEY COLLATE NOCASE, name TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS shared_profile (address TEXT PRIMARY KEY COLLATE NOCASE, record TEXT NOT NULL, time INTEGER NOT NULL, pending TEXT, name TEXT, hash TEXT);
      CREATE VIEW IF NOT EXISTS inbox_contact AS
        SELECT address,name FROM contact UNION ALL SELECT s.address,'Maybe: ' || s.name FROM shared_profile s
        WHERE s.name IS NOT NULL AND NOT EXISTS (SELECT 1 FROM contact c WHERE c.address=s.address);
      CREATE VIEW IF NOT EXISTS display_contact AS
        SELECT address,name FROM local_name UNION ALL SELECT i.address,i.name FROM inbox_contact i
        WHERE NOT EXISTS (SELECT 1 FROM local_name l WHERE l.address=i.address);
    """);
    db.execute(
        'CREATE INDEX IF NOT EXISTS cloud_file_guid ON cloud_file(guid)');
    if (!db
        .select('PRAGMA table_info(portrait)')
        .any((r) => r['name'] == 'crop')) {
      db.execute('ALTER TABLE portrait ADD COLUMN crop TEXT');
    }
    if (!db
        .select('PRAGMA table_info(cloud_file)')
        .any((r) => r['name'] == 'mime')) {
      db.execute('ALTER TABLE cloud_file ADD COLUMN mime TEXT');
    }
    db.execute("UPDATE chat SET group_name=NULL WHERE trim(group_name)=''");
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

  List<Row> chats(int offset) => _chatRows(offset);

  Row? callContact(String chatId) {
    final chat = _chatRows(0, where: 'WHERE c.id=?', args: [chatId], limit: 1)
        .firstOrNull;
    if (chat == null) return null;
    return {
      for (final key in [
        'id',
        'name',
        'members',
        'photos',
        'groupPhoto',
        'portraitChoice'
      ])
        key: chat[key]
    };
  }

  List<Row> _chatRows(int offset,
          {String where = '', List<Object?> args = const [], int limit = 50}) =>
      db.select('''
    SELECT c.id, coalesce(contact.name,c.name) AS name, c.members,
           (SELECT json_group_array(coalesce(n.name, substr(p.value,instr(p.value,':')+1)))
              FROM json_each(c.members) p LEFT JOIN display_contact n ON n.address=p.value) AS memberNames,
           (SELECT json_group_array(l.name) FROM json_each(c.members) p
              LEFT JOIN local_name l ON l.address=p.value) AS localNames,
           (SELECT json_group_array(coalesce(cp.hash,s.hash)) FROM json_each(c.members) p
              LEFT JOIN contact_portrait cp ON cp.address=p.value LEFT JOIN shared_profile s ON s.address=p.value) AS photos,
           (SELECT hash FROM group_portrait WHERE chat=c.id) AS groupPhoto,
           (SELECT choice FROM chat_portrait WHERE chat=c.id) AS portraitChoice,
           pin.rowid IS NOT NULL AS pinned, nullif(trim(c.group_name),'') AS group_name, c.unread, m.mine AS previewMine, CASE WHEN x.effect='com.apple.MobileSMS.expressivesend.invisibleink' THEN 'Invisible ink' ELSE m.text END AS preview, m.time
    FROM chat c LEFT JOIN pin ON pin.chat_id=c.id LEFT JOIN contact ON contact.address=c.id LEFT JOIN message m ON m.rowid = (
      SELECT rowid FROM message WHERE chat_id=c.id ORDER BY time DESC, rowid DESC LIMIT 1) LEFT JOIN message_extra x ON x.id=m.id
    $where
    ORDER BY pinned DESC, pin.rowid, m.time DESC, c.rowid DESC LIMIT ? OFFSET ?
  ''', [...args, limit, offset]).map((r) {
        final names = List<String>.from(jsonDecode(r['memberNames'] as String));
        return {
          ...r,
          'name':
              r['group_name'] ?? (names.isEmpty ? r['name'] : names.join(', ')),
          'memberNames': names,
          'localNames': jsonDecode(r['localNames'] as String),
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

  Row search(String query, int offset) {
    final term = query.toLowerCase();
    // SQLite's built-in lower handles ASCII. Use Unicode folding for other terms.
    final fold = term.codeUnits.every((u) => u < 128) ? 'lower' : 'inbox_lower';
    final conversations = _chatRows(offset,
        args: [term],
        limit: 51,
        where: '''
      WHERE instr($fold(c.name), ?1) OR EXISTS (
        SELECT 1 FROM json_each(c.members) p LEFT JOIN display_contact n ON n.address=p.value
        WHERE instr($fold(p.value), ?1) OR instr($fold(n.name), ?1))
    ''');
    final messages = db.select('''
      WITH files AS (
        SELECT mf.message, min(f.name) AS name FROM cloud_file f
        JOIN message_file mf ON mf.guid=f.guid
        WHERE instr($fold(f.name),?1) GROUP BY mf.message
      ), hits AS (
        SELECT m.id,m.chat_id,m.time,m.rowid AS sequence,
          CASE WHEN instr($fold(m.text),?1) THEN m.text ELSE files.name END AS body
        FROM message m LEFT JOIN message_extra x ON x.id=m.id
        LEFT JOIN files ON files.message=m.id
        WHERE coalesce(x.withdrawn,0)=0 AND x.effect IS NOT 'com.apple.MobileSMS.expressivesend.invisibleink'
      )
      SELECT id,chat_id,time,substr(body,max(1,instr($fold(body),?1)-24),length(?1)+96) AS preview
      FROM hits WHERE body IS NOT NULL ORDER BY time DESC,sequence DESC LIMIT 51 OFFSET ?2
    ''', [term, offset]);
    final page = messages.take(50);
    final ids = page.map((row) => row['chat_id'] as String).toSet();
    final threads = ids.isEmpty
        ? <Row>[]
        : _chatRows(0,
            where: 'WHERE c.id IN (${List.filled(ids.length, '?').join(',')})',
            args: ids.toList());
    return {
      'chats': conversations.take(50).toList(),
      'messages': [
        for (final row in page) {...row}
      ],
      'threads': {for (final thread in threads) thread['id'] as String: thread},
      'more': conversations.length > 50 || messages.length > 50
    };
  }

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

  void setContactName(String chatId, String address, String name) {
    final members = jsonDecode(chat(chatId)['members'] as String) as List;
    if (!members.contains(address))
      throw const WebProblem(404, 'Contact unavailable.');
    if (name.isEmpty) {
      db.execute('DELETE FROM local_name WHERE address=?', [address]);
    } else {
      db.execute(
          'INSERT OR REPLACE INTO local_name VALUES(?,?)', [address, name]);
    }
  }

  List<Row> unmatched(String term, int offset) {
    final rows = db.select('''
      SELECT u.id,u.mine,u.time,u.text,u.effect,coalesce(n.name,u.sender) AS sender,
        (SELECT json_group_array(json_object('record',f.record,'name',f.name,'bytes',f.bytes,'mime',f.mime))
           FROM json_each(u.files) a JOIN cloud_file f ON f.guid=a.value) AS files
      FROM unmatched u LEFT JOIN display_contact n ON n.address=u.sender
      WHERE ?1='' OR instr(inbox_lower(n.name),?1) OR instr(inbox_lower(u.sender),?1)
        OR (u.effect IS NOT 'com.apple.MobileSMS.expressivesend.invisibleink' AND instr(inbox_lower(u.text),?1))
      ORDER BY u.time DESC,u.id DESC LIMIT 50 OFFSET ?2
    ''', [term.toLowerCase(), offset]);
    return [
      for (final row in rows)
        {
          ...row,
          'mine': row['mine'] == 1,
          'files': jsonDecode(row['files'] as String)
        }
    ];
  }

  List<Row> contacts(String term) => db
      .select(
          'SELECT address,name FROM display_contact WHERE instr(lower(name),lower(?)) OR instr(lower(address),lower(?)) ORDER BY name COLLATE NOCASE,address LIMIT 8',
          [term, term])
      .map((r) => <String, Object?>{...r})
      .toList();

  List<Row> messages(String id, int offset) {
    return transcript(id, offset);
  }

  List<Row> thread(String chat, String root, int offset, [int? part]) =>
      transcript(chat, offset, root: root, part: part);
  List<Row> transcript(String id, int offset, {String? root, int? part}) {
    final thread = root == null ? chat(id) : null;
    final filter = root == null
        ? ''
        : "AND (m.id=? OR (r.parent=? AND (? IS NULL OR CAST(coalesce(r.part,'0') AS INTEGER)=?)))";
    final order =
        root == null ? 'm.time DESC,m.rowid DESC' : 'm.id!=?,m.time,m.rowid';
    final rows = db.select(
        """SELECT m.*, g.title AS renamedTo, x.effect, x.edited,x.edits, coalesce(x.withdrawn,0) AS withdrawn,
           (SELECT count(*) FROM reply rr JOIN message child ON child.id=rr.id WHERE rr.parent=m.id AND child.chat_id=m.chat_id) AS replyCount,
           (SELECT count(*) FROM reply rr JOIN message child ON child.id=rr.id WHERE rr.parent=r.parent AND child.chat_id=m.chat_id AND CAST(coalesce(rr.part,'0') AS INTEGER)=CAST(coalesce(r.part,'0') AS INTEGER)) AS threadCount,
           (SELECT json_group_array(json_object('icon',a.icon,'sender',a.sender,'part',a.part)) FROM reaction a WHERE a.target=m.id AND a.chat=m.chat_id AND a.icon IS NOT NULL) AS reactions, (SELECT json_group_array(json_object('record',f.record,'guid',f.guid,'name',f.name,'mime',f.mime,'bytes',f.bytes,'kind',k.kind))
             FROM message_file mf JOIN cloud_file f ON f.guid=mf.guid LEFT JOIN media_kind k ON k.record=f.record WHERE mf.message=m.id) AS files, r.parent,r.part AS replyPart,qx.effect='com.apple.MobileSMS.expressivesend.invisibleink' AS quoteHidden, CASE WHEN qx.effect='com.apple.MobileSMS.expressivesend.invisibleink' THEN 'Invisible ink' ELSE q.text END AS quote, q.mine AS quote_mine, coalesce(author.name,q.sender) AS quote_sender, coalesce(contact.name,m.sender) AS display_sender
           FROM message m LEFT JOIN group_rename g ON g.id=m.id LEFT JOIN message_extra x ON x.id=m.id LEFT JOIN reply r ON r.id=m.id
           LEFT JOIN message q ON q.id=r.parent AND q.chat_id=m.chat_id
           LEFT JOIN message_extra qx ON qx.id=q.id
           LEFT JOIN display_contact author ON author.address=q.sender
           LEFT JOIN display_contact contact ON contact.address=m.sender
           WHERE m.chat_id=? $filter ORDER BY $order LIMIT 50 OFFSET ?""",
        [
          id,
          if (root != null) ...[root, root, part, part, root],
          offset
        ]);
    if (root == null && offset == 0 && thread?['unread'] == 1) {
      _setUnread(id, null, false);
    }
    final bodies = partsFor({
      for (final row in rows) row['id'] as String,
      for (final row in rows)
        if (row['parent'] != null && row['quote_mine'] != null)
          row['parent'] as String
    });
    if (bodies.isNotEmpty) {
      final ids = bodies.keys.toList();
      final counts = db.select(
          "SELECT r.parent,CAST(coalesce(r.part,'0') AS INTEGER) AS idx,count(*) AS n FROM reply r JOIN message m ON m.id=r.id WHERE m.chat_id=? AND r.parent IN (${List.filled(ids.length, '?').join(',')}) GROUP BY r.parent,idx",
          [id, ...ids]);
      for (final tally in counts) {
        final part = bodies[tally['parent']]
            ?.where((p) => p['part'] == tally['idx'])
            .firstOrNull;
        if (part != null) part['replyCount'] = tally['n'];
      }
    }
    return rows
        .map((r) => {
              ...r,
              'parts': bodies[r['id']] ?? [],
              if (r['parent'] != null &&
                  r['quote_mine'] != null &&
                  r['quoteHidden'] != 1)
                'quote':
                    partQuote(bodies[r['parent']], r['replyPart'] as String?) ??
                        r['quote'],
              'files':
                  r['withdrawn'] == 1 ? [] : jsonDecode(r['files'] as String),
              'reactions': jsonDecode(r['reactions'] as String),
              'mine': r['mine'] == 1,
              'failed': r['status'] == 'failed'
            })
        .toList();
  }

  Map<String, List<Row>> partsFor(Set<String> ids) {
    if (ids.isEmpty) return {};
    final placeholders = List.filled(ids.length, '?').join(',');
    final result = <String, List<Row>>{};
    for (final row in db.select(
        'SELECT * FROM body_part WHERE id IN ($placeholders) ORDER BY ordinal',
        ids.toList())) {
      (result[row['id'] as String] ??= []).add({
        ...row,
        'runs': (jsonDecode(row['runs'] as String) as List).cast<Row>()
      });
    }
    return result;
  }

  String? partQuote(List<Row>? rows, String? range) {
    final idx = int.tryParse(range?.split(':').first ?? '');
    final part = rows?.where((p) => p['part'] == idx).firstOrNull;
    if (part == null) return null;
    return part['withdrawn'] == 1
        ? 'Message unsent'
        : runText(part['runs'] as List<Row>);
  }

  void saveParts(String id, List<Row> runs) {
    // A duplicate from another source can have different asset IDs. Retain the first complete representation.
    if (runs.isEmpty ||
        db.select(
            'SELECT 1 FROM body_part WHERE id=? LIMIT 1', [id]).isNotEmpty ||
        db.select(
            'SELECT 1 FROM message_extra WHERE id=? AND (withdrawn=1 OR edited IS NOT NULL)',
            [id]).isNotEmpty) return;
    final parts = <int, List<Row>>{},
        starts = <int, int>{},
        lengths = <int, int>{};
    var offset = 0;
    for (final run in runs) {
      final part = run['part'] as int,
          length = run['file'] != null ? 1 : (run['text'] as String).length;
      starts.putIfAbsent(part, () => offset);
      // OpenBubbles replyPart encodes the first attributed run of the chosen bubble.
      lengths.putIfAbsent(part, () => length);
      (parts[part] ??= []).add(run);
      offset += length;
    }
    var order = 0;
    for (final e in parts.entries) {
      db.execute(
          'INSERT INTO body_part(id,part,ordinal,start,length,runs) VALUES(?,?,?,?,?,?)',
          [
            id,
            e.key,
            order++,
            starts[e.key],
            lengths[e.key],
            jsonEncode(e.value)
          ]);
    }
  }

  Row? part(String id, int idx) =>
      partsFor({id})[id]?.where((p) => p['part'] == idx).firstOrNull;
  List<Row> library(String kind, String search, int offset, [String? chat]) =>
      db
          .select("""
    SELECT f.record,f.name,f.mime,f.bytes,k.kind,max(m.time) AS time FROM message_file mf
    JOIN message m ON m.id=mf.message JOIN cloud_file f ON f.guid=mf.guid
    LEFT JOIN message_extra x ON x.id=m.id LEFT JOIN media_kind k ON k.record=f.record
    WHERE (? IS NULL OR m.chat_id=?) AND coalesce(x.withdrawn,0)=0
      AND x.effect IS NOT 'com.apple.MobileSMS.expressivesend.invisibleink'
    AND instr(lower(f.name),lower(?)) AND CASE ?
      WHEN 'gif' THEN lower(f.mime)='image/gif' OR lower(f.name) LIKE '%.gif'
      WHEN 'sticker' THEN k.kind='sticker'
      ELSE ? = CASE
        WHEN lower(f.mime) LIKE 'image/%' OR lower(f.name) GLOB '*.jpg' OR lower(f.name) GLOB '*.jpeg' OR lower(f.name) GLOB '*.png' OR lower(f.name) GLOB '*.hei[cf]' OR lower(f.name) GLOB '*.gif' OR lower(f.name) GLOB '*.webp' OR lower(f.name) GLOB '*.avif' THEN 'photo'
        WHEN lower(f.mime) LIKE 'video/%' OR (coalesce(lower(f.mime),'') NOT LIKE 'audio/%' AND
          (lower(f.name) GLOB '*.mov' OR lower(f.name) GLOB '*.mp4' OR lower(f.name) GLOB '*.m4v' OR lower(f.name) GLOB '*.webm')) THEN 'video'
        ELSE 'file' END END
    GROUP BY f.record ORDER BY max(m.time) DESC, f.record LIMIT 30 OFFSET ?
  """, [chat, chat, search, kind, kind, offset])
          .map((r) => <String, Object?>{...r})
          .toList();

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

  Row replyTarget(String chat, String id, {int? selected}) {
    final row = db.select(
        'SELECT m.id,m.text,r.parent,r.part FROM message m LEFT JOIN reply r ON r.id=m.id WHERE m.chat_id=? AND m.id=? AND NOT EXISTS (SELECT 1 FROM group_rename g WHERE g.id=m.id)',
        [chat, id]).firstOrNull;
    if (row == null)
      throw const WebProblem(400, 'The original message is unavailable.');
    if (row['parent'] != null) return row;
    final parts = partsFor({id})[id] ?? [];
    final part = selected == null
        ? parts.firstOrNull
        : parts.where((p) => p['part'] == selected).firstOrNull;
    if (part == null && selected != null && (selected != 0 || parts.isNotEmpty))
      throw const WebProblem(400, 'The selected part is unavailable.');
    if (part != null)
      return {
        ...row,
        'part': "${part['part']}:${part['start']}:${part['length']}"
      };
    final hasFile = db.select(
        'SELECT 1 FROM message_file WHERE message=? LIMIT 1', [id]).isNotEmpty;
    return hasFile ? {...row, 'part': '0:0:1'} : row;
  }

  void linkReply(String id, String parent, String? part) => db.execute(
      'INSERT OR REPLACE INTO reply VALUES(?,?,?)', [id, parent, part]);

  void saveChat(String id, List<String> members, String sender, String? guid,
      String? groupName) {
    if (groupName != null && groupName.trim().isEmpty) groupName = null;
    if (groupName != null &&
        db.select(
            'SELECT 1 FROM group_rename WHERE chat=? LIMIT 1', [id]).isNotEmpty)
      groupName = null;
    final name = groupName ?? memberLabel(members);
    db.execute('''
      INSERT INTO chat(id,name,members,sender,guid,group_name) VALUES(?,?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET members=excluded.members, sender=excluded.sender,
        guid=coalesce(excluded.guid,chat.guid), group_name=coalesce(nullif(trim(excluded.group_name),''),chat.group_name),
        name=coalesce(nullif(trim(excluded.group_name),''),chat.group_name,excluded.name)
    ''', [id, name, jsonEncode(members), sender, guid, groupName]);
  }

  String memberLabel(List<String> members) => members
      .map((m) => m.replaceFirst(RegExp('^(mailto:|tel:)'), ''))
      .join(', ');

  void saveRename(String chat, String id, String sender, String title, int time,
      bool mine) {
    final message =
        title.isEmpty ? 'Removed the group name' : 'Named the group “$title”';
    saveMessage(id, chat, sender, message, mine, time, 'sent');
    db.execute('''
      INSERT OR IGNORE INTO group_rename(id,chat,time,title)
      SELECT id,chat_id,?,? FROM message WHERE id=? AND chat_id=? AND sender=?
    ''', [time, title, id, chat, sender]);
    if (db.updatedRows == 0) return;
    db.execute('UPDATE message SET text=? WHERE id=?', [message, id]);
    final label = title.isNotEmpty
        ? title
        : memberLabel((jsonDecode(this.chat(chat)['members'] as String) as List)
            .cast<String>());
    db.execute('''UPDATE chat SET group_name=nullif(?,''), name=?
      WHERE id=? AND (SELECT id FROM group_rename WHERE chat=? ORDER BY time DESC,id DESC LIMIT 1)=?
    ''', [title, label, chat, chat, id]);
  }

  bool saveMessage(String id, String chatId, String sender, String text,
      bool mine, int time, String status,
      {bool historical = false}) {
    db.execute('INSERT OR IGNORE INTO message VALUES(?,?,?,?,?,?,?)',
        [id, chatId, sender, text, mine ? 1 : 0, time, status]);
    final inserted = db.updatedRows != 0;
    if (!mine && !historical && inserted)
      db.execute('UPDATE chat SET unread=1 WHERE id=?', [chatId]);
    return inserted;
  }

  void confirm(String id, String status) => db.execute(
      "UPDATE message SET status=? WHERE id=? AND mine=1 AND (status NOT IN ('delivered','read') OR (status='delivered' AND ?='read'))",
      [status, id, status]);

  void receipt(String id, String sender, String status) {
    final recipient = db.select(
        'SELECT 1 FROM message m JOIN chat c ON c.id=m.chat_id, json_each(c.members) p '
        'WHERE m.id=? AND m.mine=1 AND p.value=? LIMIT 1',
        [id, sender]);
    if (recipient.isNotEmpty) confirm(id, status);
  }

  void deviceReadState(String message, int time, bool unread) {
    final row = db.select('''
      SELECT m.chat_id, EXISTS(SELECT 1 FROM message newer
        WHERE newer.chat_id=m.chat_id AND newer.mine=0
          AND (newer.time,newer.rowid) > (m.time,m.rowid)) AS has_newer
      FROM message m WHERE m.id=? AND m.mine=0
    ''', [message]).firstOrNull;
    if (row == null || (!unread && row['has_newer'] == 1)) return;
    _setUnread(row['chat_id'] as String, time, unread);
  }

  void _setUnread(String chat, int? time, bool unread) {
    db.execute('SAVEPOINT inbox_read_state');
    try {
      db.execute('''
        INSERT INTO read_state_time VALUES(?,?) ON CONFLICT(chat) DO UPDATE SET time=max(time,excluded.time)
        WHERE ? OR time < excluded.time
      ''', [
        chat,
        time ?? DateTime.now().millisecondsSinceEpoch,
        time == null ? 1 : 0
      ]);
      if (db.updatedRows != 0) {
        db.execute(
            'UPDATE chat SET unread=? WHERE id=?', [unread ? 1 : 0, chat]);
      }
    } catch (_) {
      db.execute('ROLLBACK TO inbox_read_state');
      rethrow;
    } finally {
      db.execute('RELEASE inbox_read_state');
    }
  }
}
