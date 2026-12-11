import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart' show Database;
import '../.runtime/lib/rust/api/api.dart' as api;
import '../.runtime/lib/rust/lib.dart' as native;
import '../host/server.dart';
import 'account.dart';
import 'contacts.dart';

class CloudSync {
  final Account account;
  CloudSync(this.account);
  Database get db => account.history.db;
  native.ArcCloudMessagesClientDefaultAnisetteProvider? client;
  native.ArcKeychainClientDefaultAnisetteProvider? keys;
  List<api.ViableBottle> devices = [];
  bool running = false;
  String phase = 'idle', detail = '';
  int processed = 0, skipped = 0;
  Row get status => {
        'phase': phase,
        'running': running,
        'detail': detail,
        'processed': processed,
        'skipped': skipped,
        'last': account.history.preference('last-sync'),
        'devices': [for (final b in devices) b.deviceName]
      };
  Future<Row> action(Map input) async {
    if (running) return status;
    if (input['device'] != null &&
        (phase != 'approval' ||
            input['device'] is! int ||
            input['device'] < 0 ||
            input['device'] >= devices.length ||
            input['passcode'] is! String ||
            input['passcode'].isEmpty)) {
      throw const WebProblem(
          400, 'Choose a trusted device and enter its passcode.');
    }
    running = true;
    detail = '';
    processed = 0;
    skipped = 0;
    unawaited(run(input));
    return status;
  }

  Future<void> run(Map input) async {
    String contactError = '';
    try {
      phase = 'Connecting to iCloud';
      final apple = await api.restoreAccount(
          path: account.path,
          anisette: account.messaging!.anisette,
          config: account.messaging!.osConfig,
          conn: account.messaging!.conn);
      if (apple == null)
        throw const WebProblem(409, 'Apple Account session unavailable.');
      final provider = api.makeTokenProvider(
          account: apple, config: account.messaging!.osConfig);
      if (input['device'] == null) {
        phase = 'Syncing contacts';
        try {
          final headers = await api.getContactsHeaders(
              path: account.path,
              state: account.messaging!.anisette,
              tokenProvider: provider,
              config: account.messaging!.osConfig);
          final names = await fetchContacts(headers,
              hasCard: (url, tag) => db.select(
                  'SELECT 1 FROM vcard_etag WHERE url=? AND tag=?',
                  [url, tag]).isNotEmpty,
              savedCard: (url, tag) => db.execute(
                  'INSERT OR REPLACE INTO vcard_etag VALUES(?,?)', [url, tag]),
              savePhoto: (addresses, bytes) => transaction(() {
                    final hash =
                        bytes == null ? null : sha256.convert(bytes).toString();
                    if (bytes != null)
                      db.execute('INSERT OR IGNORE INTO portrait VALUES(?,?,?)',
                          [hash, portraitMime(bytes), bytes]);
                    for (final address in addresses) {
                      if (hash != null) {
                        db.execute(
                            'INSERT OR REPLACE INTO contact_portrait VALUES(?,?)',
                            [address, hash]);
                      } else {
                        db.execute(
                            'DELETE FROM contact_portrait WHERE address=?',
                            [address]);
                      }
                    }
                  }));

          transaction(() {
            db.execute('DELETE FROM contact');
            for (final e in names.entries) {
              db.execute('INSERT OR REPLACE INTO contact VALUES(?,?)',
                  [e.key, e.value]);
            }
            db.execute(
                'DELETE FROM contact_portrait WHERE address NOT IN (SELECT address FROM contact)');
            db.execute(
                'DELETE FROM portrait WHERE hash NOT IN (SELECT hash FROM contact_portrait)');
          });
        } catch (_) {
          contactError = 'iCloud Contacts unavailable.';
        }
      }
      phase = 'Checking encrypted history';
      if (client == null) {
        final kit = await api.makeCloudkit(
            path: account.path,
            anisette: account.messaging!.anisette,
            config: account.messaging!.osConfig,
            tokenProvider: provider);
        if (kit == null)
          throw const WebProblem(
              409, 'iCloud Messages is unavailable for this account.');
        keys = api.makeKeychain(
            path: account.path,
            cloudkit: kit,
            anisette: account.messaging!.anisette,
            config: account.messaging!.osConfig,
            tokenProvider: provider);
        if (keys == null)
          throw const WebProblem(409, 'iCloud Keychain is unavailable.');
        client = api.makeCloudMessagesClient(cloudkit: kit, keychain: keys!);
      }
      if (!await api.isInClique(keychain: keys!)) {
        if (input['device'] != null) {
          final file = File('${account.path}/cloud-device-passcode');
          if (!file.existsSync())
            file.writeAsStringSync(
                Random.secure().nextInt(1000000).toString().padLeft(6, '0'),
                flush: true);
          try {
            await api.joinCliqueWithBottle(
                keychain: keys!,
                bottle: devices[input['device']].escrow,
                password: input['passcode'],
                devicePassword: file.readAsStringSync().trim());
          } catch (_) {
            phase = 'approval';
            detail = 'Apple could not verify that device passcode.';
            return;
          }
        } else {
          devices = await api.getBottles(keychain: keys!);
          if (devices.isEmpty)
            throw const WebProblem(409,
                'Apple returned no trusted devices for encrypted history. Check Messages in iCloud on an Apple device.');
          phase = 'approval';
          detail =
              'Approve encrypted history with the passcode of a trusted Apple device. $contactError'
                  .trim();
          return;
        }
      }
      devices = [];
      final c = client!;
      await pages<api.CloudChat>(
          'Conversations',
          (t) => api.syncChats(cloudMessagesClient: c, continuationToken: t),
          importChat);
      await pages<api.CloudAttachment>(
          'Attachments',
          (t) =>
              api.syncAttachments(cloudMessagesClient: c, continuationToken: t),
          (record, a) {
        final m = api.decodeAttachmentmeta(wrapped: a.cm);
        db.execute(
            'INSERT OR REPLACE INTO cloud_file(record,guid,name,bytes,mime) VALUES(?,?,?,?,?)',
            [
              record,
              m.guid,
              m.transferName ?? m.filename ?? 'Attachment',
              m.totalBytes,
              m.mimeType
            ]);
        if (m.isSticker)
          db.execute("INSERT OR REPLACE INTO media_kind VALUES(?, 'sticker')",
              [record]);
      });
      await pages<api.CloudMessage>(
          'Messages',
          (t) => api.syncMessages(cloudMessagesClient: c, continuationToken: t),
          importMessage);
      phase = 'complete';
      detail = contactError;
      account.history
          .setPreference('last-sync', DateTime.now().toUtc().toIso8601String());
    } catch (e) {
      detail = e is WebProblem
          ? e.message
          : '$phase could not finish. Check Messages in iCloud and try again.';
      phase = 'error';
    } finally {
      running = false;
    }
  }

  void transaction(void Function() apply) {
    if (!db.autocommit) {
      apply();
      return;
    }
    db.execute('BEGIN IMMEDIATE');
    try {
      apply();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  Future<void> pages<T>(
      String name,
      Future<(Uint8List, Map<String, T?>, int)> Function(Uint8List?) fetch,
      void Function(String, T) apply) async {
    phase = 'Syncing ${name.toLowerCase()}';
    // New cursors replay existing history once to recover effect, reaction and sticker metadata.
    final key = name == 'Conversations' ? 'cursor-$name' : 'cursor-v2-$name';
    var cursor = account.history.preference(key);
    while (true) {
      final (next, changes, state) =
          await fetch(cursor == null ? null : base64Decode(cursor));
      final encoded = base64Encode(next);
      transaction(() {
        for (final entry in changes.entries) {
          // This is a history import. Keep local history when a cloud record expires.
          if (entry.value != null) {
            apply(entry.key, entry.value as T);
            processed++;
          }
        }
        account.history.setPreference(key, encoded);
      });
      if (state == 3) return;
      if (encoded == cursor) throw StateError('Stalled sync page');
      cursor = encoded;
    }
  }

  String address(String s) => s.startsWith('mailto:') || s.startsWith('tel:')
      ? s
      : (s.contains('@') ? 'mailto:$s' : 'tel:$s');
  void importChat(String _, api.CloudChat c) {
    if (c.serviceName != 'iMessage') return;
    final own = address(c.lastAddressedHandle);
    final members = c.participants
        .map((p) => address(p.uri))
        .where((s) => !account.handles.contains(s))
        .toSet()
        .toList()
      ..sort();
    if (members.isEmpty) members.add(own);
    final id = c.style == 45 && members.length == 1
        ? members.first
        : account.history.groupThread(members, c.groupId, null, c.displayName);
    account.history.saveChat(
        id,
        members,
        account.handles.contains(own) ? own : account.handles.first,
        c.groupId,
        c.displayName);
    for (final alias in {c.chatIdentifier, c.guid, c.groupId, c.originalGroupId}
        .where((s) => s.isNotEmpty)) {
      db.execute('INSERT OR REPLACE INTO cloud_chat VALUES(?,?)', [alias, id]);
    }
  }

  void importMessage(String _, api.CloudMessage m) {
    if (m.service != 'iMessage') return;
    final rows =
        db.select('SELECT chat_id FROM cloud_chat WHERE alias=?', [m.chatId]);
    if (rows.isEmpty) {
      skipped++;
      return;
    }
    final id = rows.first['chat_id'] as String;
    final proto = api.decodeMessageproto(wrapped: m.msgProto);
    final time = m.time ~/ 1000000 + 978307200000;
    final mine = (m.flags.bits() & 4) != 0;
    final sender =
        address(mine && m.sender.isEmpty ? m.destinationCallerId : m.sender);
    final type = proto.associatedMessageType ?? 0;
    final target = proto.associatedMessageGuid;
    if (target != null &&
        ((type >= 2000 && type <= 2006) || (type >= 3000 && type <= 3006))) {
      final index = type % 1000;
      final icon = index == 6
          ? (m.msgProto4 == null
              ? null
              : api
                  .decodeMessageproto4(wrapped: m.msgProto4!)
                  .associatedMessageEmoji)
          : Account.reactions.keys.elementAt(index);
      final prefix = RegExp(r'^p:(\d+)/').firstMatch(target);
      final guid = prefix == null ? target : target.substring(prefix.end);
      if (icon != null || type >= 3000)
        account.history.react(
            id,
            guid,
            sender,
            int.tryParse(prefix?.group(1) ?? '') ?? 0,
            type >= 3000 ? null : icon,
            time);
      // Older builds imported these records as ordinary transcript bubbles.
      db.execute('DELETE FROM message WHERE id=? AND chat_id=?', [m.guid, id]);
      return;
    }
    var text = proto.text ?? '';
    final guids = <String>[];
    if (proto.attributedBody != null) {
      try {
        final bodies = api
            .nscoderDecode(data: proto.attributedBody!)
            .map((v) => api.NSAttributedString.decode(val: v));
        final parts = <String>[];
        for (final body in bodies) {
          parts.add(body.text);
          for (final range in body.ranges) {
            final v = range.$2.field0['__kIMFileTransferGUIDAttributeName'];
            if (v != null) guids.add(api.NSString.decode(val: v).field0);
          }
        }
        if (text.isEmpty) text = parts.join();
      } catch (_) {
        if (text.isEmpty) skipped++;
      }
    }
    text = [
      if (proto.subject?.isNotEmpty == true) proto.subject!,
      text.replaceAll('\uFFFC', '').trim()
    ].where((s) => s.isNotEmpty).join('\n');
    account.history.saveMessage(
        m.guid,
        id,
        sender,
        text.isEmpty ? (guids.isEmpty ? 'Message event' : 'Attachment') : text,
        mine,
        time,
        m.error != 0
            ? 'failed'
            : (proto.dateRead ?? 0) > 0
                ? 'read'
                : (proto.dateDelivered ?? 0) > 0
                    ? 'delivered'
                    : 'sent',
        historical: true);
    account.replayChanges(id, m.guid);
    if (proto.messageSummaryInfo != null) {
      final summary = api.decodeMessageInfo(data: proto.messageSummaryInfo!);
      if (summary.rp.contains(0) && guids.isEmpty && text.isEmpty) {
        account.applyEdit(id, m.guid, sender, 'Message unsent', true, time);
      } else if (summary.ep.contains(0) && guids.isEmpty) {
        final versions = summary.ec['0'] ?? [];
        for (final edit in versions.skip(1)) {
          if (!edit.d.isFinite) continue;
          final timestamp = edit.d > 100000000000
              ? edit.d.round()
              : (edit.d * 1000).round() + 978307200000;
          final editedText = api
              .nscoderDecode(data: edit.t)
              .map((v) => api.NSAttributedString.decode(val: v).text)
              .join();
          account.applyEdit(id, m.guid, sender, editedText, false, timestamp);
        }
      }
    }
    if (account.history.withdrawn(m.guid)) return;
    account.history.setEffect(m.guid, proto.effect);
    if (m.msgProto2 != null) {
      final reply =
          api.decodeMessageproto2(wrapped: m.msgProto2!).reply?.split(':');
      if (reply != null && reply.length >= 3 && reply.first == 'r')
        account.history.linkReply(
            m.guid, reply.last, reply.sublist(1, reply.length - 1).join(':'));
    }
    for (final g in guids) {
      db.execute('INSERT OR IGNORE INTO message_file VALUES(?,?)', [m.guid, g]);
    }
  }

  final _downloads = <String, Future<File>>{};
  Future<File> download(String record) => _downloads.putIfAbsent(
      record,
      () => _download(record).whenComplete(() {
            _downloads.remove(record);
          }));

  Future<File> _download(String record) async {
    if (db.select(
        'SELECT 1 FROM cloud_file f JOIN message_file mf ON mf.guid=f.guid WHERE f.record=? LIMIT 1',
        [
          record
        ]).isEmpty) throw const WebProblem(404, 'Attachment unavailable.');
    final dir = Directory('${account.path}/media')..createSync(recursive: true);
    final dest = File('${dir.path}/${sha256.convert(utf8.encode(record))}');
    if (dest.existsSync()) return dest;
    final temp = await dir.createTemp('download-');
    try {
      final file = File('${temp.path}/asset');
      final live = db.select(
          'SELECT data FROM live_file WHERE record=?', [record]).firstOrNull;
      if (live != null) {
        final attachment = api.restoreAttachment(data: live['data'] as String);
        if (attachment.aType is api.AttachmentType_Inline) {
          await file.writeAsBytes(
              (attachment.aType as api.AttachmentType_Inline).field0);
        } else {
          await api
              .downloadAttachment(
                  aps: account.messaging!.conn,
                  attachment: attachment,
                  path: file.path)
              .drain();
        }
      } else {
        if (client == null)
          throw const WebProblem(409, 'Run Sync Now to connect to iCloud.');
        await api.downloadCloudAttachments(
            cloudMessagesClient: client!, files: [(file.path, record)]);
      }
      return await file.rename(dest.path);
    } finally {
      await temp.delete(recursive: true);
    }
  }
}
