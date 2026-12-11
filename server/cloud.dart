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
import '../host/media.dart' show imagePreview;
import 'account.dart';
import 'body.dart';
import 'contacts.dart';

class CloudSync {
  final Account account;
  CloudSync(this.account);
  Database get db => account.history.db;
  native.ArcCloudMessagesClientDefaultAnisetteProvider? client;
  native.ArcKeychainClientDefaultAnisetteProvider? keys;
  native.ArcCloudKitClientDefaultAnisetteProvider? kit;
  native.ArcProfilesClientDefaultAnisetteProvider? profiles;
  bool fetchingProfiles = false, profilesChanged = false;
  List<api.ViableBottle> devices = [];
  bool running = false;
  String phase = 'idle', detail = '';
  int processed = 0;
  final skippedByReason = <String, int>{};
  void skip(String reason) =>
      skippedByReason.update(reason, (value) => value + 1, ifAbsent: () => 1);
  int get skipped =>
      skippedByReason.values.fold(0, (sum, count) => sum + count);
  Row get status => {
        'phase': phase,
        'running': running,
        'detail': detail,
        'processed': processed,
        'skipped': skipped,
        'skipReasons': {...skippedByReason},
        'unmatched':
            db.select('SELECT count(*) AS n FROM unmatched').single['n'],
        'contacts': db.select('SELECT count(*) AS n FROM contact').single['n'],
        'lastHistoryCheck': jsonDecode(
            account.history.preference('last-history-check') ?? 'null'),
        'library': {
          ...db.select('''SELECT (SELECT count(*) FROM chat) AS conversations,
          (SELECT count(*) FROM message) AS messages, (SELECT count(*) FROM message_file) AS attachments''').single
        },
        'last': account.history.preference('last-sync'),
        'devices': [for (final b in devices) b.deviceName]
      };
  Future<Row> action(Map input) async {
    if (running) return status;
    if (input.containsKey('recheck') && input['recheck'] is! bool)
      throw const WebProblem(400, 'Invalid history recheck.');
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
    if (account.history.preference('sync-requested') == null)
      account.history.setPreference('sync-requested', 'true');
    if (input['recheck'] == true) restartImport();
    running = true;
    detail = '';
    processed = 0;
    skippedByReason.clear();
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
              savePhoto: (addresses, bytes, crop) => transaction(() {
                    final hash = bytes == null
                        ? null
                        : sha256.convert(
                            [...bytes, ...utf8.encode(crop ?? '')]).toString();
                    if (bytes != null)
                      db.execute(
                          'INSERT OR IGNORE INTO portrait(hash,mime,data,crop) VALUES(?,?,?,?)',
                          [hash, portraitMime(bytes), bytes, crop]);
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
                'DELETE FROM portrait WHERE hash NOT IN (SELECT hash FROM contact_portrait UNION SELECT hash FROM shared_profile WHERE hash IS NOT NULL UNION SELECT hash FROM group_portrait WHERE hash IS NOT NULL UNION SELECT choice FROM chat_portrait)');
          });
        } catch (_) {
          contactError = 'iCloud Contacts unavailable.';
        }
      }
      phase = 'Checking encrypted history';
      if (client == null) {
        kit ??= await api.makeCloudkit(
            path: account.path,
            anisette: account.messaging!.anisette,
            config: account.messaging!.osConfig,
            tokenProvider: provider);
        if (kit == null)
          throw const WebProblem(
              409, 'iCloud Messages is unavailable for this account.');
        keys = api.makeKeychain(
            path: account.path,
            cloudkit: kit!,
            anisette: account.messaging!.anisette,
            config: account.messaging!.osConfig,
            tokenProvider: provider);
        if (keys == null)
          throw const WebProblem(409, 'iCloud Keychain is unavailable.');
        client = api.makeCloudMessagesClient(cloudkit: kit!, keychain: keys!);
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
      await fetchGroupPortraits();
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
      final finished = DateTime.now().toUtc().toIso8601String();
      account.history.setPreference('last-sync', finished);
      if (account.history.preference('history-check-issues')
          case final String report) {
        transaction(() {
          account.history.setPreference('last-history-check',
              jsonEncode({'time': finished, 'issues': jsonDecode(report)}));
          db.execute(
              "DELETE FROM preference WHERE name='history-check-issues'");
        });
      }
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

  static String cursorKey(String name) {
    final version =
        switch (name) { 'Messages' => 5, 'Conversations' => 3, _ => 2 };
    return 'cursor-v$version-$name';
  }

  void restartImport() => transaction(() {
        for (final dataset in ['Conversations', 'Attachments', 'Messages']) {
          db.execute(
              'DELETE FROM preference WHERE name=?', [cursorKey(dataset)]);
        }
      });

  Future<void> pages<T>(
      String name,
      Future<(Uint8List, Map<String, T?>, int)> Function(Uint8List?) fetch,
      void Function(String, T) apply) async {
    phase = 'Syncing ${name.toLowerCase()}';
    // Replay chat aliases and message records once to recover previously unlinked history.
    final key = cursorKey(name);
    var cursor = account.history.preference(key);
    if (name == 'Messages' && cursor == null)
      account.history.setPreference('history-check-issues', '{}');
    final report = name == 'Messages'
        ? account.history.preference('history-check-issues')
        : null;
    final prior = report == null
        ? null
        : Map<String, int>.from(jsonDecode(report) as Map);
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
        if (prior != null) {
          final counts = {...prior};
          for (final issue in skippedByReason.entries) {
            counts.update(issue.key, (n) => n + issue.value,
                ifAbsent: () => issue.value);
          }
          account.history
              .setPreference('history-check-issues', jsonEncode(counts));
        }
      });
      if (state == 3) return;
      if (encoded == cursor) throw StateError('Stalled sync page');
      cursor = encoded;
    }
  }

  String address(String s) => s.startsWith('mailto:') || s.startsWith('tel:')
      ? s
      : (s.contains('@') ? 'mailto:$s' : 'tel:$s');

  Future<void> queueProfile(
      String sender, api.ShareProfileMessage profile, int time) async {
    if (account.handles.contains(sender)) return;
    final record = profile.cloudKitRecordKey;
    if (record.isEmpty || profile.cloudKitDecryptionRecordKey.isEmpty) return;
    final current = db.select(
        'SELECT record,time FROM shared_profile WHERE address=?',
        [sender]).firstOrNull;
    if (current != null && (current['time'] as int) >= time) return;
    if (current?['record'] == record) {
      db.execute(
          'UPDATE shared_profile SET time=? WHERE address=?', [time, sender]);
      return;
    }
    final descriptor = await api.encodeProfileMessage(
        p: api.ShareProfileMessage(
            cloudKitRecordKey: record,
            cloudKitDecryptionRecordKey: profile.cloudKitDecryptionRecordKey));
    db.execute(
        '''INSERT INTO shared_profile(address,record,time,pending) VALUES(?,?,?,?)
      ON CONFLICT(address) DO UPDATE SET record=excluded.record,time=excluded.time,pending=excluded.pending
      WHERE excluded.time>shared_profile.time''',
        [sender, record, time, descriptor]);
    if (db.updatedRows > 0) {
      profilesChanged = true;
      unawaited(fetchSharedProfiles());
    }
  }

  Future<void> fetchSharedProfiles() async {
    final state = account.messaging;
    if (state == null || fetchingProfiles) return;
    fetchingProfiles = true;
    try {
      do {
        profilesChanged = false;
        final pending = db.select(
            'SELECT address,record,pending FROM shared_profile WHERE pending IS NOT NULL');
        if (pending.isEmpty) return;
        if (kit == null) {
          final apple = await api.restoreAccount(
              path: account.path,
              anisette: state.anisette,
              config: state.osConfig,
              conn: state.conn);
          if (apple == null) return;
          kit = await api.makeCloudkit(
              path: account.path,
              anisette: state.anisette,
              config: state.osConfig,
              tokenProvider: api.makeTokenProvider(
                  account: apple, config: state.osConfig));
        }
        if (kit == null) return;
        profiles ??= await api.makeProfiles(cloudkit: kit!);
        for (final row in pending) {
          try {
            final descriptor =
                await api.decodeProfileMessage(s: row['pending'] as String);
            final profile = await api.fetchProfile(
                profiles: profiles!, message: descriptor);
            await saveSharedProfile(
                row['address'] as String, row['record'] as String, profile);
          } catch (_) {
            // Keep this sender's descriptor for retry without holding up other contacts.
          }
        }
      } while (profilesChanged);
    } catch (_) {
      // CloudKit may be unavailable even while ordinary iMessages are arriving.
    } finally {
      fetchingProfiles = false;
    }
  }

  Future<void> saveSharedProfile(
      String sender, String record, api.IMessageNicknameRecord profile) async {
    final name = profile.name.name.trim(), source = profile.image;
    Uint8List? bytes;
    String? mime;
    if (source != null &&
        source.isNotEmpty &&
        source.length <= 10 * 1024 * 1024) {
      final temp = await Directory(account.path).createTemp('shared-photo-');
      try {
        final original =
            await File('${temp.path}/original').writeAsBytes(source);
        final preview = await imagePreview(original);
        if (await preview.$1.length() <= 10 * 1024 * 1024) {
          bytes = await preview.$1.readAsBytes();
          mime = preview.$2;
        }
      } on WebProblem catch (error) {
        if (error.status != 415) rethrow;
      } finally {
        await temp.delete(recursive: true);
      }
    }
    final hash = bytes == null ? null : sha256.convert(bytes).toString();
    transaction(() {
      db.execute(
          'UPDATE shared_profile SET name=?, hash=?, pending=NULL WHERE address=? AND record=? AND pending IS NOT NULL',
          [name.isEmpty ? null : name, hash, sender, record]);
      if (db.updatedRows > 0 && bytes != null)
        db.execute(
            'INSERT OR IGNORE INTO portrait(hash,mime,data) VALUES(?,?,?)',
            [hash, mime, bytes]);
    });
  }

  void importChat(String record, api.CloudChat c) {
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
    if (c.groupPhoto != null) {
      final version = c.groupPhotoGuid ?? c.properties?.groupPhotoGuid;
      db.execute('''
        INSERT INTO group_portrait(chat,record,version) VALUES(?,?,?)
        ON CONFLICT(chat) DO UPDATE SET record=excluded.record,version=excluded.version,hash=NULL
        WHERE excluded.version IS NULL OR version IS NOT excluded.version OR record!=excluded.record
      ''', [id, record, version]);
    } else {
      db.execute('DELETE FROM group_portrait WHERE chat=?', [id]);
    }
    for (final alias in {
      record,
      c.chatIdentifier,
      c.guid,
      c.groupId,
      c.originalGroupId,
      ...?c.properties?.legacyGroupIdentifiers
    }.where((s) => s.isNotEmpty)) {
      db.execute('INSERT OR REPLACE INTO cloud_chat VALUES(?,?)', [alias, id]);
    }
  }

  Future<void> fetchGroupPortraits() async {
    final pending =
        db.select('SELECT chat,record FROM group_portrait WHERE hash IS NULL');
    if (pending.isEmpty) return;
    phase = 'Syncing group photos';
    final temp = await Directory(account.path).createTemp('group-photos-');
    try {
      for (final row in pending) {
        final file = File(
            '${temp.path}/${sha256.convert(utf8.encode(row['record'] as String))}');
        try {
          await api.downloadCloudGroupPhotos(
              cloudMessagesClient: client!,
              files: [(file.path, row['record'] as String)]);
          await saveGroupPortrait(
              row['chat'] as String, row['record'] as String, file);
        } on Exception {
          // Keep the pending record for the next sync. Other history can still import.
          skip('groupPhoto');
        }
      }
    } finally {
      await temp.delete(recursive: true);
    }
  }

  Future<void> saveGroupPortrait(
      String chat, String record, File original) async {
    final preview = await imagePreview(original);
    if (await preview.$1.length() > 10 * 1024 * 1024)
      throw const FormatException('Group photo exceeds 10 MB.');
    final bytes = await preview.$1.readAsBytes();
    final hash = sha256.convert(bytes).toString();
    transaction(() {
      db.execute('INSERT OR IGNORE INTO portrait(hash,mime,data) VALUES(?,?,?)',
          [hash, preview.$2, bytes]);
      db.execute('UPDATE group_portrait SET hash=? WHERE chat=? AND record=?',
          [hash, chat, record]);
    });
  }

  String? setPortrait(String chat, String? art, List<int>? bytes) {
    account.history.chat(chat);
    final choice = bytes == null ? art : sha256.convert(bytes).toString();
    transaction(() {
      if (bytes != null)
        db.execute(
            'INSERT OR IGNORE INTO portrait(hash,mime,data) VALUES(?,?,?)',
            [choice, 'image/jpeg', Uint8List.fromList(bytes)]);
      if (choice == null) {
        db.execute('DELETE FROM chat_portrait WHERE chat=?', [chat]);
      } else {
        db.execute(
            'INSERT OR REPLACE INTO chat_portrait VALUES(?,?)', [chat, choice]);
      }
    });
    return choice;
  }

  String? resolveCloudChat(api.CloudMessage message) {
    final ref = message.chatId;
    String? lookup(String alias) => db.select(
        'SELECT chat_id FROM cloud_chat WHERE alias=?',
        [alias]).firstOrNull?['chat_id'] as String?;
    final known = lookup(ref);
    if (known != null) return known;
    if (message.msgProto4 != null) {
      try {
        final guid =
            api.decodeMessageproto4(wrapped: message.msgProto4!).groupId;
        final linked = guid == null || guid.isEmpty ? null : lookup(guid);
        if (linked != null) return linked;
      } on Exception {
        // The chat reference is independent of this optional message extension.
      }
    }
    final parts = ref.split(';');
    if (parts.length != 3 ||
        !{'iMessage', 'any'}.contains(parts[0]) ||
        parts[2].isEmpty) return null;
    final knownAddress = lookup(parts[2]);
    if (knownAddress != null && (parts[1] == '-' || parts[1] == '+'))
      return knownAddress;
    // A direct message still identifies its peer when the separate chat record is gone.
    // A group identifier alone cannot reconstruct its roster.
    if (parts[1] != '-') return null;
    final String peer;
    try {
      peer = Account.recipient(
          parts[2].replaceFirst(RegExp('^(mailto:|tel:)'), ''));
    } on WebProblem {
      return null;
    }
    final own = address(message.destinationCallerId);
    account.history.saveChat(
        peer,
        [peer],
        account.handles.contains(own) ? own : account.handles.first,
        null,
        null);
    db.execute('INSERT OR IGNORE INTO cloud_chat VALUES(?,?)', [ref, peer]);
    return peer;
  }

  void importMessage(String _, api.CloudMessage m) {
    if (m.service != 'iMessage') return;
    final id = resolveCloudChat(m);
    if (id != null) db.execute('DELETE FROM unmatched WHERE id=?', [m.guid]);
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
      if (id == null) {
        final reaction = icon ?? 'a Tapback';
        saveUnmatched(
            m.guid,
            sender,
            mine,
            time,
            type >= 3000 ? 'Removed $reaction' : 'Reacted with $reaction',
            null, []);
        return;
      }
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
    final runs = <Row>[];
    if (proto.attributedBody != null) {
      try {
        final bodies = api
            .nscoderDecode(data: proto.attributedBody!)
            .map((v) => api.NSAttributedString.decode(val: v));
        final parts = <String>[];
        for (final body in bodies) {
          parts.add(body.text);
          runs.addAll(cloudRuns(body));
          for (final range in body.ranges) {
            final v = range.$2.field0['__kIMFileTransferGUIDAttributeName'];
            if (v != null) guids.add(api.NSString.decode(val: v).field0);
          }
        }
        if (text.isEmpty) text = parts.join();
      } catch (_) {
        runs.clear();
        if (text.isEmpty) skip('messageBody');
      }
    }
    text = [
      if (proto.subject?.isNotEmpty == true) proto.subject!,
      text.replaceAll('\uFFFC', '').trim()
    ].where((s) => s.isNotEmpty).join('\n');
    if (id == null) {
      if (proto.messageSummaryInfo != null) {
        // Do not expose the original text or files of a retracted or edited part.
        final info = api.decodeMessageInfo(data: proto.messageSummaryInfo!);
        if (info.rp.isNotEmpty || info.ep.isNotEmpty) {
          guids.clear();
          text = info.rp.isNotEmpty ? 'Message unsent' : 'Edited message';
          if (info.rp.isEmpty && info.ep.length == 1 && info.ep.first == 0) {
            final edit = info.ec['0']?.lastOrNull;
            if (edit != null) {
              final current = api
                  .nscoderDecode(data: edit.t)
                  .expand(
                      (v) => cloudRuns(api.NSAttributedString.decode(val: v)))
                  .toList();
              text = runText(current);
            }
          }
        }
      }
      saveUnmatched(m.guid, sender, mine, time, text, proto.effect, guids);
      return;
    }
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
    if (runs.isNotEmpty && proto.subject?.isNotEmpty == true)
      runs.first['subject'] = proto.subject;
    account.history.saveParts(m.guid, runs);
    account.replayChanges(id, m.guid);
    if (proto.messageSummaryInfo != null) {
      final summary = api.decodeMessageInfo(data: proto.messageSummaryInfo!);
      for (final part in summary.ep) {
        final versions = summary.ec['$part'] ?? [];
        for (final edit in versions.skip(1)) {
          if (!edit.d.isFinite) continue;
          final timeMs = edit.d > 100000000000
              ? edit.d.round()
              : (edit.d * 1000).round() + 978307200000;
          final updated = api
              .nscoderDecode(data: edit.t)
              .expand((v) => cloudRuns(api.NSAttributedString.decode(val: v)))
              .toList();
          account.applyEdit(id, m.guid, sender, runText(updated), false, timeMs,
              part: part, runs: updated);
        }
      }
      for (final part in summary.rp) {
        // Older snapshots can omit part identifiers from a mixed body.
        if (runs.isNotEmpty || (part == 0 && guids.isEmpty && text.isEmpty))
          account.applyEdit(id, m.guid, sender, 'Message unsent', true, time,
              part: part);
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
      final idx =
          runs.where((r) => r['file'] == g).firstOrNull?['part'] as int?;
      if (idx != null) {
        final stored = account.history.part(m.guid, idx);
        if (stored?['withdrawn'] == 1 ||
            (stored?['edited'] != null &&
                !(stored!['runs'] as List).any((r) => r['file'] == g)))
          continue;
      }
      db.execute('INSERT OR IGNORE INTO message_file VALUES(?,?)', [m.guid, g]);
    }
  }

  void saveUnmatched(String guid, String sender, bool mine, int time,
      String text, String? effect, List<String> files) {
    db.execute('''
      INSERT OR REPLACE INTO unmatched(id,sender,mine,time,text,effect,files)
      SELECT ?,?,?,?,?,?,? WHERE NOT EXISTS(SELECT 1 FROM message WHERE id=?)
    ''', [
      guid,
      sender,
      mine ? 1 : 0,
      time,
      text,
      effect,
      jsonEncode(files),
      guid
    ]);
  }

  final _downloads = <String, Future<File>>{};
  Future<File> download(String record) => _downloads.putIfAbsent(
      record,
      () => _download(record).whenComplete(() {
            _downloads.remove(record);
          }));

  Future<File> _download(String record) async {
    if (db.select('''SELECT 1 FROM cloud_file f WHERE f.record=? AND
          (EXISTS (SELECT 1 FROM message_file mf WHERE mf.guid=f.guid)
            OR EXISTS (SELECT 1 FROM unmatched u, json_each(u.files) a WHERE a.value=f.guid))''',
        [record]).isEmpty)
      throw const WebProblem(404, 'Attachment unavailable.');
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
