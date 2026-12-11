import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import '../.runtime/lib/crypto_utils.dart' show decryptAESCryptoJS;
import '../.runtime/lib/rust/api/api.dart' as api;
import '../.runtime/lib/rust/lib.dart' as native;
import '../host/server.dart';
import '../host/media.dart';
import 'history.dart';
import 'body.dart';
import 'cloud.dart';
import 'calls.dart';

/// One private server owns one Apple registration. The access key protects every step.
class Account {
  final String path;
  final History history;
  Account(this.path, this.history);

  String stage = 'hardware';
  bool busy = false;
  String? notice;
  late api.JoinedOsConfig config;
  late native.IdsngmIdentity identity;
  late native.ApsConnection conn;
  late native.ArcAnisetteClientDefaultAnisetteProvider anisette;
  late native.ArcIdmsAuthListener idms;
  late api.ReceiverApsMessage receiver;
  late native.ArcMutexAppleAccountDefaultAnisetteProvider apple;
  api.CircleClientSessionDefaultAnisetteProvider? circle;
  api.LoginState? loginState;
  List<api.TrustedPhoneNumber> phones = [];
  api.SharedPushState? messaging;
  List<String> handles = [];

  late final cloud = CloudSync(this);
  late final calls = Calls(this);
  String? receiveIssue;
  Row get status => {
        'stage': stage,
        if (stage == 'ready') ...{
          'handles': handles,
          'call': calls.status,
          'readReceipts': history.preference('read-receipts') == 'true',
          'sync': cloud.status,
          'receiveIssue': receiveIssue
        },
        if (notice != null) 'notice': notice,
        if (stage == 'verify')
          'canUseSms': loginState is api.LoginState_Needs2FAVerification,
        if (stage == 'phone')
          'phones': [
            for (final p in phones) {'id': p.id, 'name': p.numberWithDialCode}
          ]
      };

  Future<void> restore() async {
    final hardware = api.readHardware(path: path);
    if (hardware == null) {
      if (File('$path/hw_info.plist').existsSync() ||
          File('$path/id.plist').existsSync()) {
        throw const WebProblem(503, 'Saved registration could not be read.');
      }
      return;
    }
    config = hardware.osConfig;
    identity = hardware.identity;
    await connect(hardware.push);
    final users = api.restoreUsers(path: path);
    if (users != null && users.isNotEmpty)
      await startMessages(users);
    else if (File('$path/id.plist').existsSync())
      throw const WebProblem(503, 'Saved Apple identity could not be read.');
  }

  Future<void> connect(native.ApsState? saved) async {
    final result = await api.setupPush(
        config: config, identity: identity, state: saved, statePath: path);
    if (result.$2 != null)
      throw const WebProblem(502,
          'Apple Push registration failed. Check hardware activation and server connectivity.');
    conn = result.$1;
    anisette = await api.makeAnisette(path: path, config: config, conn: conn);
    receiver = api.subscribeConn(conn: conn);
    idms = await api.makeIdms(conn: conn);
    stage = 'account';
  }

  Future<api.JoinedOsConfig> hardware(String input) async {
    var code = input
        .trim()
        .replaceFirst(RegExp(r'^https://hw\.openbubbles\.app/code/'), '');
    List<int> bytes;
    if (RegExp(r'^[a-zA-Z0-9]{6}(?:-[a-zA-Z0-9]{4}){3}$').hasMatch(code)) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      try {
        final hash = sha256.convert(utf8.encode(code));
        final req =
            await client.getUrl(Uri.https('hw.openbubbles.app', '/code/$hash'));
        req.headers.set('X-OpenBubbles-Get', '');
        req.followRedirects = false;
        final res = await req.close().timeout(const Duration(seconds: 25));
        if (res.statusCode != 200)
          throw const WebProblem(422, 'Hardware code unavailable or expired.');
        final data = jsonDecode(
            await utf8.decodeStream(res).timeout(const Duration(seconds: 25)));
        bytes = decryptAESCryptoJS(data['data'] as String, code);
      } finally {
        client.close(force: true);
      }
    } else {
      try {
        bytes = base64Decode(code);
      } on FormatException {
        throw const WebProblem(
            422, 'Enter a Mac Hardware Info code or its base64 OABS export.');
      }
    }
    if (bytes.length < 6 ||
        ascii.decode(bytes.take(4).toList(), allowInvalid: true) != 'OABS') {
      throw const WebProblem(422, 'Invalid Mac hardware export.');
    }
    return api.configFromEncoded(encoded: bytes.sublist(5));
  }

  Future<Row> setup(Map body) async {
    if (busy || body['stage'] != stage)
      throw const WebProblem(409, 'Setup changed. Reopen the current step.');
    busy = true;
    notice = null;
    try {
      if ((stage == 'verify' || stage == 'phone') &&
          body['action'] == 'restart') {
        circle = null;
        stage = 'account';
        return status;
      }
      if (stage == 'verify' &&
          loginState is api.LoginState_Needs2FAVerification &&
          body['action'] == 'sms') {
        await advance(const api.LoginState.needsSms2Fa(), null);
        return status;
      }
      switch (stage) {
        case 'restore':
          await restore();
        case 'hardware':
          config = await hardware(field(body, 'hardware'));
          identity = api.newNgmIdentity();
          await connect(null);
        case 'account':
          final result = await api.tryAuth(
              path: path,
              conf: config,
              conn: conn,
              anisette: anisette,
              creds: (field(body, 'account').trim(), field(body, 'password')));
          apple = result.$1;
          await advance(result.$2, result.$3);
        case 'phone':
          final id = body['phone'];
          if (!phones.any((p) => p.id == id))
            throw const WebProblem(400, 'Choose a trusted number.');
          final challenge =
              await api.send2FaSms(account: apple, phoneId: id, locked: circle);
          circle = null;
          await advance(challenge, null);
        case 'verify':
          final code = field(body, 'code').trim();
          if (!RegExp(r'^\d{6}$').hasMatch(code))
            throw const WebProblem(
                400, 'Enter the six-digit verification code.');
          final state = loginState;
          final result = state is api.LoginState_NeedsSMS2FAVerification
              ? await api.verify2FaSms(
                  path: path,
                  accountMut: apple,
                  anisette: anisette,
                  config: config,
                  body: state.field0,
                  code: code)
              : await api.verify2Fa(
                  path: path,
                  client: circle!,
                  anisette: anisette,
                  osConfig: config,
                  watcher: receiver,
                  idms: idms,
                  account: apple,
                  code: code);
          await advance(result.$1, result.$2);
        default:
          throw const WebProblem(409, 'Account already connected.');
      }
      return status;
    } on WebProblem {
      rethrow;
    } catch (_) {
      throw WebProblem(
          502,
          switch (stage) {
            'hardware' =>
              'Hardware activation failed. Check the code and server internet connection.',
            'verify' =>
              'Verification failed. Check the code or start sign-in again.',
            'account' =>
              'Apple sign-in or iMessage registration failed. Check your account and server connection.',
            _ => 'Apple could not complete this step. Try again.',
          });
    } finally {
      busy = false;
    }
  }

  Future<void> advance(api.LoginState next, api.IdsUser? user) async {
    if (next is api.LoginState_NeedsDevice2FA) {
      final result = await api.send2FaToDevices(state: apple, conn: conn);
      circle = result.$1;
      next = result.$2;
    }
    if (next is api.LoginState_NeedsSMS2FA) {
      final options = await api.get2FaSmsOpts(state: apple);
      if (options.$2 != null) {
        next = options.$2!;
      } else {
        phones = options.$1;
        if (phones.isEmpty)
          throw const WebProblem(
              422, 'Apple returned no trusted phone numbers.');
        stage = 'phone';
        return;
      }
    }
    loginState = next;
    if (next is api.LoginState_Needs2FAVerification ||
        next is api.LoginState_NeedsSMS2FAVerification) {
      stage = 'verify';
      return;
    }
    stage = 'account';
    if (next is api.LoginState_NeedsLogin) {
      notice = 'Sign in again to finish verification.';
      return;
    }
    if (next is! api.LoginState_LoggedIn)
      throw const WebProblem(422,
          'Apple requires another account step. Complete it with Apple, then sign in again.');
    user ??= await api.doLogin(
        path: path, account: apple, anisette: anisette, osConfig: config);
    final result = await api.registerIds(
        path: path,
        config: config,
        aps: conn,
        identity: identity,
        users: [user]);
    if (result.$2 != null) throw WebProblem(422, result.$2!.body);
    stage = 'restore';
    await startMessages(result.$1!);
  }

  Future<void> startMessages(List<api.IdsUser> users) async {
    final im = await api.makeImclient(
        path: path, conn: conn, users: users, identity: identity);
    handles = await api.getHandles(state: im);
    if (handles.isEmpty)
      throw const WebProblem(422, 'Apple returned no iMessage addresses.');
    final watcher = api.importWatcher(queue: receiver, client: im);
    final state = api.SharedPushState(
        osConfig: config,
        cancelPoll: watcher.$1,
        confDir: path,
        localBroadcast: watcher.$2,
        anisette: anisette,
        conn: conn,
        client: im,
        ftClient: await api.makeFacetime(path: path, conn: conn, client: im),
        idmsClient: idms,
        activeCircleSessions: api.makeCircleSessions(),
        clientSession: api.makeClientSession(circle: circle));
    final split = api.dupDaemonDesk(state: state);
    messaging = split.$2;
    stage = 'ready';
    unawaited(receive(watcher.$3, split.$1));
    unawaited(cloud.fetchSharedProfiles());
    if (history.preference('sync-requested') == 'true' ||
        history.preference('last-sync') != null) {
      unawaited(cloud.action({}));
    }
  }

  Future<void> receive(
      api.ApsWatcher watcher, native.ArcSharedPushState state) async {
    while (true) {
      try {
        final result = await api.recvWait(watcher: watcher, state: state);
        if (result is api.PollResult_Stop) {
          stage = 'restore';
          return;
        }
        final event = (result as api.PollResult_Cont).field0;
        if (event is api.PushMessage_FaceTime)
          await calls.received(event.field0);
        if (event is api.PushMessage_SendConfirm) {
          history.confirm(event.uuid, event.error == null ? 'sent' : 'failed');
          _confirmations.remove(event.uuid)?.complete(event.error == null);
        }
        if (event is api.PushMessage_IMessage) {
          final msg = event.field0;
          await received(msg);
          if (!msg.verificationFailed && msg.message is api.Message_Message)
            await acknowledge(msg);
        }
        receiveIssue = null;
      } catch (_) {
        receiveIssue = "Message receiver is retrying.";
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
  }

  Future<void> acknowledge(api.MessageInst msg) async {
    final state = messaging!;
    if (msg.certifiedContext != null) {
      await api.certifyDelivery(
          state: state.client,
          context: msg.certifiedContext!,
          notify: msg.sendDelivered);
    } else if (msg.sendDelivered &&
        msg.sender != null &&
        !handles.contains(msg.sender) &&
        msg.conversation != null) {
      final c = msg.conversation!;
      final receipt = await api.newMsg(
          conversation: api.ConversationData(
              participants: [msg.sender!],
              cvName: c.cvName,
              senderGuid: c.senderGuid),
          sender: handles.firstWhere(c.participants.contains,
              orElse: () => handles.first),
          message: const api.Message.delivered());
      receipt.id = msg.id;
      receipt.target = msg.target;
      await api.send(
          state: state.client, local: state.localBroadcast, msg: receipt);
    }
  }

  Future<void> received(api.MessageInst msg) async {
    final c = msg.conversation, m = msg.message, sender = msg.sender;
    if (sender == null || msg.verificationFailed) return;
    final profile = switch (m) {
      api.Message_ShareProfile(:final field0) => field0,
      api.Message_Message(:final field0)
          when field0.service is api.MessageType_IMessage =>
        field0.embeddedProfile,
      api.Message_React(:final field0) => field0.embeddedProfile,
      _ => null
    };
    if (profile != null) {
      try {
        await cloud.queueProfile(sender, profile, msg.sentTimestamp);
      } on Exception {
        // An unusable profile must not interrupt delivery of its carrier message.
      }
    }
    if (m is api.Message_MarkUnread || m is api.Message_Read) {
      if (handles.contains(sender)) {
        history.deviceReadState(
            msg.id, msg.sentTimestamp, m is api.Message_MarkUnread);
      }
      if (m is api.Message_MarkUnread) return;
    }
    if (m is api.Message_Delivered || m is api.Message_Read) {
      history.receipt(
          msg.id, sender, m is api.Message_Read ? 'read' : 'delivered');
      return;
    }
    if (c == null) return;
    if (m is! api.Message_Typing &&
        m is! api.Message_Message &&
        m is! api.Message_RenameMessage &&
        m is! api.Message_React &&
        m is! api.Message_Edit &&
        m is! api.Message_Unsend) return;
    final addresses = {...c.participants, sender};
    final mine = handles.contains(sender);
    final own =
        handles.firstWhere(addresses.contains, orElse: () => handles.first);
    final members = addresses.where((p) => !handles.contains(p)).toList()
      ..sort();
    if (members.isEmpty) members.add(own);
    final id = members.length == 1
        ? members.first
        : history.groupThread(members, c.senderGuid, c.afterGuid, c.cvName);
    if (m is api.Message_RenameMessage) {
      if (members.length < 2 || !c.participants.any(handles.contains)) return;
      final known = history.db
          .select('SELECT members FROM chat WHERE id=?', [id]).firstOrNull;
      if (known != null) {
        final roster = jsonDecode(known['members'] as String) as List;
        if (roster.length < 2 || (!mine && !roster.contains(sender))) return;
      }
      cloud.transaction(() {
        if (known == null)
          history.saveChat(id, members, own, c.senderGuid, c.cvName);
        history.saveRename(
            id, msg.id, sender, m.field0.newName, msg.sentTimestamp, mine);
      });
      return;
    }
    if (m is api.Message_Typing) {
      if (!mine) history.typing(id, sender, m.field0);
      return;
    }
    if (!mine && m is api.Message_Message) history.typing(id, sender, false);
    if (m is! api.Message_Message) {
      applyAction(id, sender, m, msg.sentTimestamp);
      return;
    }
    final normal = m.field0;
    if (normal.service is! api.MessageType_IMessage) return;
    final text = normal.parts.field0
        .map((part) => switch (part.part_) {
              api.MessagePart_Text(:final field0) => field0,
              api.MessagePart_Mention(:final field1) => field1,
              api.MessagePart_Attachment() => '',
              _ => '',
            })
        .join();
    history.saveChat(id, members, own, c.senderGuid, c.cvName);
    if (c.senderGuid != null)
      history.db.execute(
          'INSERT OR REPLACE INTO cloud_chat VALUES(?,?)', [c.senderGuid, id]);
    final inserted = history.saveMessage(
        msg.id,
        id,
        sender,
        [
          if (normal.subject?.isNotEmpty == true) normal.subject!,
          if (text.isNotEmpty)
            text
          else if (normal.parts.field0
              .any((p) => p.part_ is api.MessagePart_Attachment))
            'Attachment'
        ].join('\n'),
        mine,
        msg.sentTimestamp,
        'sent');
    final runs = nativeRuns(msg.id, normal.parts);
    if (runs.isNotEmpty && normal.subject?.isNotEmpty == true)
      runs.first['subject'] = normal.subject;
    cloud.transaction(() => history.saveParts(msg.id, runs));
    replayChanges(id, msg.id);
    if (history.withdrawn(msg.id)) return;
    history.setEffect(msg.id, normal.effect);
    if (inserted && !mine) history.incoming(id, msg.id);
    if (normal.replyGuid != null)
      history.linkReply(msg.id, normal.replyGuid!, normal.replyPart);
    for (var i = 0; i < normal.parts.field0.length; i++) {
      final part = normal.parts.field0[i].part_;
      if (part is api.MessagePart_Attachment)
        await saveFile(msg.id, i, part.field0,
            partIndex: runs
                .where((r) => r['file'] == 'live/${msg.id}/$i')
                .first['part'] as int,
            kind: normal.voice
                ? 'voice'
                : (normal.parts.field0[i].ext is api.PartExtension_Sticker ||
                        normal.app?.bundleId.contains('Animoji') == true)
                    ? 'sticker'
                    : null);
    }
  }

  static String recipient(String address) {
    address = address.trim();
    if (RegExp(r'^[^\s@:,]+@[^\s@:,]+\.[^\s@:,]+$').hasMatch(address))
      return 'mailto:${address.toLowerCase()}';
    if (RegExp(r'^\+[1-9]\d{6,14}$').hasMatch(address)) return 'tel:$address';
    throw const WebProblem(
        400, 'Enter an email or phone number with country code.');
  }

  Future<Row> newChat(String address) => newConversation([address]);
  Future<Row> newConversation(List<String> addresses) async {
    final members = addresses.map(recipient).toSet().toList()..sort();
    if (members.length > 1) members.removeWhere(handles.contains);
    if (members.isEmpty) throw const WebProblem(400, 'Choose a recipient.');
    final matches = await api.validateTargets(
        state: messaging!.client, targets: members, sender: handles.first);
    if (!members.every(matches.contains))
      throw const WebProblem(422, 'A recipient is unavailable on iMessage.');
    final String id;
    String? guid;
    if (members.length == 1) {
      id = members.first;
    } else {
      final ids = history.db.select(
          'SELECT id,guid FROM chat WHERE members=? ORDER BY rowid DESC',
          [jsonEncode(members)]);
      guid = ids.isEmpty ? calls.uuid() : ids.first['guid'] as String?;
      id = ids.isEmpty ? guid! : ids.first['id'] as String;
    }
    history.saveChat(id, members, handles.first, guid, null);
    return {'id': id, 'name': history.chat(id)['name'], 'members': members};
  }

  final _confirmations = <String, Completer<bool>>{};
  final _sentReading = <String>{};
  Future<void> signal(String chatId, Map data) async {
    final chat = history.chat(chatId);
    final signal = field(data, 'action'), sender = chat['sender'] as String;
    final api.Message message;
    String? readId;
    if (signal == 'typing' && data['on'] is bool) {
      message = api.Message.typing(data['on'] as bool);
    } else if (signal == 'read') {
      if (history.preference('read-receipts') != 'true' ||
          (jsonDecode(chat['members'] as String) as List).length != 1) return;
      readId = field(data, 'id');
      if (history.preference('receipt-$chatId') == readId ||
          _sentReading.contains(chatId)) return;
      final latest = history.db.select(
          'SELECT id FROM message WHERE chat_id=? AND mine=0 ORDER BY time DESC,rowid DESC LIMIT 1',
          [chatId]);
      if (latest.firstOrNull?['id'] != readId) return;
      message = const api.Message.read();
    } else {
      throw const WebProblem(400, 'Unknown messaging signal.');
    }
    if (readId != null) _sentReading.add(chatId);
    try {
      final msg = await api.newMsg(
          sender: sender, conversation: conversation(chat), message: message);
      if (readId != null) msg.id = readId;
      await api.send(
          state: messaging!.client, local: messaging!.localBroadcast, msg: msg);
      if (readId != null) history.setPreference('receipt-$chatId', readId);
    } finally {
      if (readId != null) _sentReading.remove(chatId);
    }
  }

  Future<void> saveFile(String id, int index, api.Attachment file,
      {String? kind, int partIndex = 0}) async {
    final record = 'live/$id/$index';
    final data = await api.saveAttachment(att: file);
    final size = await file.getSize();
    cloud.transaction(() {
      final stored = history.part(id, partIndex);
      if (history.withdrawn(id) ||
          stored?['withdrawn'] == 1 ||
          (stored?['edited'] != null &&
              !(stored!['runs'] as List).any((r) => r['file'] == record)))
        return;
      history.db.execute(
          'INSERT OR REPLACE INTO live_file VALUES(?,?)', [record, data]);
      history.db.execute(
          'INSERT OR REPLACE INTO cloud_file(record,guid,name,bytes,mime) VALUES(?,?,?,?,?)',
          [record, record, file.name, size, file.mime]);
      if (kind != null)
        history.db.execute(
            'INSERT OR REPLACE INTO media_kind VALUES(?,?)', [record, kind]);
      history.db.execute(
          'INSERT OR IGNORE INTO message_file VALUES(?,?)', [id, record]);
    });
  }

  Future<void> sendFile(
      String id,
      String name,
      String mime,
      String? parent,
      Stream<List<int>> bytes,
      String? effect,
      String? kind,
      int? selected) async {
    history.chat(id);
    if (parent != null) history.replyTarget(id, parent, selected: selected);
    final temp = await Directory(path).createTemp('upload-');
    try {
      var file = File('${temp.path}/asset');
      await bytes.pipe(file.openWrite());
      if (kind == 'voice') {
        file =
            await encodeVoice(file, mime, File('${temp.path}/recording.m4a'));
        name = 'Audio Message.m4a';
        mime = 'audio/mp4';
      }
      if (kind == 'sticker' &&
          !{'image/png', 'image/webp', 'image/gif', 'image/jpeg'}
              .contains(mime))
        throw const WebProblem(415, 'Choose an image sticker.');
      api.PartExtension? extension;
      if (kind == 'sticker') {
        // A standalone sticker uses an unrotated placement and its image digest as asset identity.
        final actual = await imagePreview(file);
        if (actual.$2 != mime)
          throw const WebProblem(
              415, 'Sticker image format does not match its content.');
        final hash = (await sha256.bind(file.openRead()).first).toString();
        extension = api.PartExtension.sticker(
            msgWidth: 224,
            rotation: 0,
            scale: 1,
            normalizedX: 0.5,
            normalizedY: 0.5,
            version: BigInt.one,
            sai: BigInt.zero,
            sli: BigInt.zero,
            safi: BigInt.zero,
            effectType: 0,
            hash: hash,
            stickerId: hash);
      }
      final uti = const {
            'audio/mp4': 'public.mpeg-4-audio',
            'image/jpeg': 'public.jpeg',
            'image/png': 'public.png',
            'image/gif': 'com.compuserve.gif',
            'image/webp': 'org.webmproject.webp',
            'image/heic': 'public.heic',
            'application/pdf': 'com.adobe.pdf',
            'video/mp4': 'public.mpeg-4',
            'text/plain': 'public.plain-text'
          }[mime] ??
          'public.data';
      api.Attachment? attachment;
      await for (final progress in api.uploadAttachment(
          aps: messaging!.conn,
          path: file.path,
          mime: mime,
          uti: uti,
          name: name)) {
        attachment = progress.attachment ?? attachment;
      }
      if (attachment == null)
        throw const WebProblem(502, 'File upload did not finish.');
      await send(id, name, parent, effect,
          attachment: attachment,
          kind: kind,
          extension: extension,
          selected: selected);
    } finally {
      await temp.delete(recursive: true);
    }
  }

  static const reactions = <String, api.Reaction>{
    '❤️': api.Reaction.heart(),
    '👍': api.Reaction.like(),
    '👎': api.Reaction.dislike(),
    '😂': api.Reaction.laugh(),
    '‼️': api.Reaction.emphasize(),
    '❓': api.Reaction.question(),
  };
  static const plain = api.TextFormat.flags(api.TextFlags(
      bold: false, italic: false, underline: false, strikethrough: false));
  static const _emojiUnit =
      r'\p{Extended_Pictographic}[\uFE0E\uFE0F]?\p{Emoji_Modifier}?';
  static final _emoji = RegExp(
      r'^(?:\p{Regional_Indicator}{2}|[0-9#*]\uFE0F?\u20E3|'
      '$_emojiUnit(?:\u200D$_emojiUnit)*'
      r'(?:[\u{E0020}-\u{E007E}]+\u{E007F})?)$',
      unicode: true);
  static api.Reaction tapback(String icon) {
    final classic = reactions[icon];
    if (classic != null) return classic;
    if (icon.length > 64 || !_emoji.hasMatch(icon) || icon.trim() != icon)
      throw const WebProblem(400, 'Choose a single emoji for this Tapback.');
    return api.Reaction.emoji(icon);
  }

  api.ConversationData conversation(Row chat) => api.ConversationData(
      participants: {
        ...List<String>.from(jsonDecode(chat['members'] as String)),
        chat['sender'] as String
      }.toList(),
      cvName: chat['group_name'] as String?,
      senderGuid: chat['guid'] as String?,
      afterGuid: history.lastGuid(chat['id'] as String));

  void applyAction(String chat, String sender, api.Message message, int time) {
    if (message is api.Message_React) {
      final event = message.field0, change = event.reaction;
      if (change is! api.ReactMessageType_React) return;
      final icon = reactions.entries
              .where((e) => e.value == change.reaction)
              .firstOrNull
              ?.key ??
          (change.reaction is api.Reaction_Emoji
              ? (change.reaction as api.Reaction_Emoji).field0
              : null);
      if (icon != null)
        history.react(chat, event.toUuid, sender, event.toPart ?? 0,
            change.enable ? icon : null, time);
      return;
    }
    final target = switch (message) {
      api.Message_Edit(:final field0) => field0.tuuid,
      api.Message_Unsend(:final field0) => field0.tuuid,
      _ => null
    };
    if (target == null) return;
    final withdrawn = message is api.Message_Unsend;
    final part = withdrawn
        ? message.field0.editPart
        : (message as api.Message_Edit).field0.editPart;
    final runs = withdrawn
        ? <Row>[]
        : nativeRuns(target, (message as api.Message_Edit).field0.newParts);
    applyEdit(chat, target, sender,
        withdrawn ? 'Message unsent' : runText(runs), withdrawn, time,
        part: part, runs: runs);
  }

  void applyEdit(String chat, String target, String sender, String text,
      bool withdrawn, int time,
      {int part = 0, List<Row>? runs}) {
    final row = history.db.select(
        'SELECT sender,mine FROM message WHERE id=? AND chat_id=?',
        [target, chat]).firstOrNull;
    final structured = history.partsFor({target})[target] ?? [];
    final selected = structured.where((r) => r['part'] == part).firstOrNull;
    if (row == null || (part != 0 && structured.isEmpty)) {
      history.db
          .execute('INSERT OR IGNORE INTO pending_part VALUES(?,?,?,?,?,?,?)', [
        chat,
        target,
        sender,
        time,
        part,
        jsonEncode(runs ??
            [
              {'text': text}
            ]),
        withdrawn ? 1 : 0
      ]);
      return;
    }
    if (selected == null && structured.isNotEmpty) return;
    if (sender != row['sender'] &&
        !(row['mine'] == 1 && handles.contains(sender))) return;
    final meta = selected ??
        history.db.select(
            'SELECT edited,withdrawn FROM message_extra WHERE id=?',
            [target]).firstOrNull;
    if (meta?['withdrawn'] == 1 ||
        (!withdrawn && (meta?['edited'] as int? ?? -1) >= time)) return;
    cloud.transaction(() {
      var allGone = withdrawn, preview = text;
      if (selected != null) {
        final previous = selected['runs'] as List<Row>;
        final nextRuns = <Row>[
          if (!withdrawn)
            for (final r in runs ??
                [
                  {'text': text}
                ])
              {...r, 'part': part}
        ];
        if (nextRuns.isNotEmpty && previous.firstOrNull?['subject'] != null)
          nextRuns.first['subject'] = previous.first['subject'];
        for (final r in previous) {
          if (r['file'] != null &&
              !nextRuns.any((n) => n['file'] == r['file'])) {
            history.db.execute(
                'DELETE FROM message_file WHERE message=? AND guid=?',
                [target, r['file']]);
          }
        }
        history.db.execute(
            'UPDATE body_part SET runs=?,edited=?,edits=edits+1,withdrawn=? WHERE id=? AND part=?',
            [jsonEncode(nextRuns), time, withdrawn ? 1 : 0, target, part]);
        final remaining = (history.partsFor({target})[target] ?? [])
            .where((p) => p['withdrawn'] != 1);
        allGone = remaining.isEmpty;
        if (!allGone) {
          final surviving =
              remaining.expand((p) => p['runs'] as List<Row>).toList();
          preview = [
            if (surviving.firstOrNull?['subject'] != null)
              surviving.first['subject'],
            runText(surviving)
          ].join('\n');
        }
      }
      history.db.execute('UPDATE message SET text=? WHERE id=?',
          [allGone ? 'Message unsent' : preview, target]);
      history.db.execute(
          'INSERT INTO message_extra(id,edited,withdrawn,edits) VALUES(?,?,?,1) ON CONFLICT(id) DO UPDATE SET edited=max(coalesce(edited,0),excluded.edited),withdrawn=excluded.withdrawn,edits=edits+1',
          [target, time, allGone ? 1 : 0]);
      if (withdrawn) {
        history.db.execute(
            'DELETE FROM reaction WHERE chat=? AND target=? AND part=?',
            [chat, target, part]);
        if (allGone)
          history.db
              .execute('DELETE FROM message_file WHERE message=?', [target]);
      }
    });
  }

  void replayChanges(String chat, String target) {
    final pending = history.db.select(
        'SELECT * FROM pending_change WHERE chat=? AND target=? ORDER BY time',
        [chat, target]);
    final pendingParts = history.db.select(
        'SELECT * FROM pending_part WHERE chat=? AND target=? ORDER BY time',
        [chat, target]);
    if (pending.isEmpty && pendingParts.isEmpty) return;
    cloud.transaction(() {
      for (final row in pending) {
        applyEdit(chat, target, row['sender'] as String, row['text'] as String,
            row['withdrawn'] == 1, row['time'] as int);
      }
      for (final row in pendingParts) {
        if (row['part'] != 0 &&
            history.part(target, row['part'] as int) == null) continue;
        final runs = (jsonDecode(row['runs'] as String) as List).cast<Row>();
        applyEdit(chat, target, row['sender'] as String, runText(runs),
            row['withdrawn'] == 1, row['time'] as int,
            part: row['part'] as int, runs: runs);
        history.db.execute(
            'DELETE FROM pending_part WHERE chat=? AND target=? AND sender=? AND time=? AND part=? AND withdrawn=?',
            [
              chat,
              target,
              row['sender'],
              row['time'],
              row['part'],
              row['withdrawn']
            ]);
      }
      history.db.execute('DELETE FROM pending_change WHERE chat=? AND target=?',
          [chat, target]);
    });
  }

  final activeActions = <String>{};
  Future<void> action(String chatId, Map body) async {
    final id = field(body, 'id');
    if (!activeActions.add(id))
      throw const WebProblem(
          409, 'Another action on this message is in progress.');
    try {
      await _action(chatId, body);
    } finally {
      activeActions.remove(id);
    }
  }

  Future<void> _action(String chatId, Map body) async {
    final chat = history.chat(chatId),
        id = field(body, 'id'),
        action = field(body, 'action');
    final row = history.db.select(
        """SELECT m.*,x.edits,x.withdrawn, EXISTS(SELECT 1 FROM message_file f WHERE f.message=m.id) AS has_files
      FROM message m LEFT JOIN message_extra x ON x.id=m.id WHERE m.id=? AND m.chat_id=?
      AND NOT EXISTS (SELECT 1 FROM group_rename g WHERE g.id=m.id)""",
        [id, chatId]).firstOrNull;
    if (row == null || row['withdrawn'] == 1)
      throw const WebProblem(404, 'Message unavailable.');
    final parts = history.partsFor({id})[id] ?? [];
    final idx =
        checkedPart(body['part']) ?? (parts.firstOrNull?['part'] as int? ?? 0);
    final selected = parts.where((p) => p['part'] == idx).firstOrNull;
    if ((selected == null && (idx != 0 || parts.isNotEmpty)) ||
        selected?['withdrawn'] == 1)
      throw const WebProblem(404, 'Message part unavailable.');
    final selectedRuns = selected?['runs'] as List<Row>?;
    final sender = chat['sender'] as String,
        now = DateTime.now().millisecondsSinceEpoch;
    late api.Message mutation;
    if (action == 'react') {
      final icon = field(body, 'icon'), enabled = body['enabled'];
      if (enabled is! bool) throw const WebProblem(400, 'Invalid Tapback.');
      mutation = api.Message.react(api.ReactMessage(
          toUuid: id,
          toPart: idx,
          toText: selectedRuns == null
              ? row['text'] as String
              : runText(selectedRuns),
          reaction: api.ReactMessageType.react(
              reaction: tapback(icon), enable: enabled)));
    } else if (action == 'edit' || action == 'unsend') {
      final edit = action == 'edit';
      if (row['mine'] != 1 ||
          ['failed', 'unconfirmed', 'sending'].contains(row['status']) ||
          now - (row['time'] as int) > (edit ? 15 : 2) * 60000 ||
          (edit &&
              (((selected ?? row)['edits'] as int? ?? 0) >= 5 ||
                  (selectedRuns?.any((r) => r['file'] != null) ??
                      (row['has_files'] == 1))))) {
        throw const WebProblem(409, 'This message can no longer be changed.');
      }
      if (edit) {
        final text = field(body, 'text');
        if (text.trim().isEmpty || text.length > 8000)
          throw const WebProblem(400, 'Enter 1–8000 characters.');
        mutation = api.Message.edit(api.EditMessage(
            tuuid: id,
            editPart: idx,
            newParts: formatText(text, checkedSpans(text, body['spans']))));
      } else {
        mutation =
            api.Message.unsend(api.UnsendMessage(tuuid: id, editPart: idx));
      }
    } else {
      throw const WebProblem(400, 'Unknown message action.');
    }
    final msg = await api.newMsg(
        sender: sender, conversation: conversation(chat), message: mutation);
    msg.sentTimestamp = now;
    await sendConfirmed(msg);
    applyAction(chatId, sender, mutation, msg.sentTimestamp);
  }

  Future<void> sendConfirmed(api.MessageInst msg) async {
    final confirmation = Completer<bool>();
    _confirmations[msg.id] = confirmation;
    try {
      final pending = await api.send(
          state: messaging!.client, local: messaging!.localBroadcast, msg: msg);
      if (pending &&
          !await confirmation.future.timeout(const Duration(seconds: 60),
              onTimeout: () => throw const WebProblem(504,
                  'Action delivery unconfirmed. Check the conversation before retrying.'))) {
        throw const WebProblem(502, 'iMessage could not deliver this action.');
      }
    } finally {
      _confirmations.remove(msg.id);
    }
  }

  final _renaming = <String>{};
  Future<Row> renameGroup(String id, String name) async {
    final chat = history.chat(id);
    if ((jsonDecode(chat['members'] as String) as List).length < 2)
      throw const WebProblem(400, 'Choose a group conversation.');
    if ((chat['group_name'] ?? '') == name) return chat;
    if (!_renaming.add(id))
      throw const WebProblem(409, 'A group name change is in progress.');
    try {
      final msg = await api.newMsg(
          sender: chat['sender'] as String,
          conversation: conversation(chat),
          message: api.Message.renameMessage(api.RenameMessage(newName: name)));
      msg.sentTimestamp = DateTime.now().millisecondsSinceEpoch;
      await sendConfirmed(msg);
      cloud.transaction(() => history.saveRename(
          id, msg.id, chat['sender'] as String, name, msg.sentTimestamp, true));
      return history.chat(id);
    } finally {
      _renaming.remove(id);
    }
  }

  Future<api.MessageInst> buildOutgoing(
      String id, String text, String? parent, String? effect,
      {api.Attachment? attachment,
      String? kind,
      api.PartExtension? extension,
      List<Row> spans = const [],
      int? selected}) async {
    final target = parent == null
        ? null
        : history.replyTarget(id, parent, selected: selected);
    final root = (target?['parent'] ?? target?['id']) as String?;
    final part = target == null
        ? null
        : (target['part'] as String? ??
            '0:0:${(target['text'] as String).length}');
    final chat = history.chat(id);
    final sender = chat['sender'] as String;
    return api.newMsg(
        conversation: conversation(chat),
        sender: sender,
        message: api.Message.message(api.NormalMessage(
            parts: attachment == null
                ? formatText(text, spans)
                : api.MessageParts(field0: [
                    api.IndexedMessagePart(
                        ext: extension,
                        part_: api.MessagePart.attachment(attachment))
                  ]),
            effect: effect,
            replyGuid: root,
            replyPart: part,
            service: const api.MessageType.iMessage(),
            voice: kind == 'voice')));
  }

  Future<void> send(String id, String text, String? parent, String? effect,
      {api.Attachment? attachment,
      String? kind,
      api.PartExtension? extension,
      List<Row> spans = const [],
      int? selected}) async {
    final msg = await buildOutgoing(id, text, parent, effect,
        attachment: attachment,
        kind: kind,
        extension: extension,
        spans: spans,
        selected: selected);
    final normal = (msg.message as api.Message_Message).field0;
    final sender = msg.sender!,
        root = normal.replyGuid,
        part = normal.replyPart;
    final uuid = msg.id;
    final time = DateTime.now().millisecondsSinceEpoch;
    msg.sentTimestamp = time;
    history.saveMessage(uuid, id, sender, text, true, time, 'sending');
    cloud.transaction(
        () => history.saveParts(uuid, nativeRuns(uuid, normal.parts)));
    history.setEffect(uuid, effect);
    if (root != null) history.linkReply(uuid, root, part);
    try {
      if (attachment != null) await saveFile(uuid, 0, attachment, kind: kind);
      final pending = await api.send(
          state: messaging!.client, local: messaging!.localBroadcast, msg: msg);
      if (!pending) history.confirm(uuid, 'sent');
    } catch (_) {
      history.confirm(uuid, 'failed');
      throw const WebProblem(502, 'OpenBubbles could not submit this message.');
    }
  }
}

String field(Map data, String key) {
  final value = data[key];
  if (value is! String || value.isEmpty || value.length > 16000)
    throw const WebProblem(400, 'Invalid input.');
  return value;
}
