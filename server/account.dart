import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import '../.runtime/lib/crypto_utils.dart' show decryptAESCryptoJS;
import '../.runtime/lib/rust/api/api.dart' as api;
import '../.runtime/lib/rust/lib.dart' as native;
import '../host/server.dart';
import 'history.dart';
import 'cloud.dart';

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
  String? receiveIssue;
  Row get status => {
        'stage': stage,
        if (stage == 'ready') ...{
          'handles': handles,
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
        if (event is api.PushMessage_SendConfirm)
          history.confirm(event.uuid, event.error == null ? 'sent' : 'failed');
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
    if (!msg.verificationFailed &&
        msg.sender != null &&
        !handles.contains(msg.sender)) {
      if (msg.message is api.Message_Delivered)
        history.confirm(msg.id, 'delivered');
      if (msg.message is api.Message_Read) history.confirm(msg.id, 'read');
    }
    final c = msg.conversation, m = msg.message, sender = msg.sender;
    if (c == null ||
        sender == null ||
        m is! api.Message_Message ||
        msg.verificationFailed) return;
    final normal = m.field0;
    if (normal.service is! api.MessageType_IMessage) return;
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
    history.saveMessage(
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
    if (normal.replyGuid != null)
      history.linkReply(msg.id, normal.replyGuid!, normal.replyPart);
    for (var i = 0; i < normal.parts.field0.length; i++) {
      final part = normal.parts.field0[i].part_;
      if (part is api.MessagePart_Attachment)
        await saveFile(msg.id, i, part.field0);
    }
  }

  Future<Row> newChat(String address) async {
    final email = RegExp(r'^[^\s@:]+@[^\s@:]+\.[^\s@:]+$').hasMatch(address);
    if (!email && !RegExp(r'^\+[1-9]\d{6,14}$').hasMatch(address)) {
      throw const WebProblem(
          400, 'Enter an email or phone number with country code.');
    }
    final id = email ? 'mailto:$address' : 'tel:$address';
    final matches = await api.validateTargets(
        state: messaging!.client, targets: [id], sender: handles.first);
    if (!matches.contains(id))
      throw const WebProblem(422, 'This address is unavailable on iMessage.');
    history.saveChat(id, [id], handles.first, null, null);
    return {'id': id, 'name': address};
  }

  Future<void> saveFile(String id, int index, api.Attachment file) async {
    final record = 'live/$id/$index';
    final data = await api.saveAttachment(att: file);
    final size = await file.getSize();
    cloud.transaction(() {
      history.db.execute(
          'INSERT OR REPLACE INTO live_file VALUES(?,?)', [record, data]);
      history.db.execute(
          'INSERT OR REPLACE INTO cloud_file(record,guid,name,bytes,mime) VALUES(?,?,?,?,?)',
          [record, record, file.name, size, file.mime]);
      history.db.execute(
          'INSERT OR IGNORE INTO message_file VALUES(?,?)', [id, record]);
    });
  }

  Future<void> sendFile(String id, String name, String mime, String? parent,
      Stream<List<int>> bytes) async {
    history.chat(id);
    if (parent != null) history.replyTarget(id, parent);
    final temp = await Directory(path).createTemp('upload-');
    try {
      final file = File('${temp.path}/asset');
      await bytes.pipe(file.openWrite());
      final uti = const {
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
      await send(id, name, parent, attachment: attachment);
    } finally {
      await temp.delete(recursive: true);
    }
  }

  Future<void> send(String id, String text, String? parent,
      {api.Attachment? attachment}) async {
    final target = parent == null ? null : history.replyTarget(id, parent);
    final root = (target?['parent'] ?? target?['id']) as String?;
    final part = target == null
        ? null
        : (target['part'] as String? ??
            '0:0:${(target['text'] as String).length}');
    final chat = history.chat(id);
    final members = List<String>.from(jsonDecode(chat['members'] as String));
    final sender = chat['sender'] as String;
    final c = api.ConversationData(
        participants: {...members, sender}.toList(),
        cvName: chat['group_name'] as String?,
        senderGuid: chat['guid'] as String?,
        afterGuid: history.lastGuid(id));
    const format = api.TextFormat.flags(api.TextFlags(
        bold: false, italic: false, underline: false, strikethrough: false));
    final msg = await api.newMsg(
        conversation: c,
        sender: sender,
        message: api.Message.message(api.NormalMessage(
            parts: api.MessageParts(field0: [
              api.IndexedMessagePart(
                  part_: attachment == null
                      ? api.MessagePart.text(text, format)
                      : api.MessagePart.attachment(attachment))
            ]),
            replyGuid: root,
            replyPart: part,
            service: const api.MessageType.iMessage(),
            voice: false)));
    final uuid = msg.id;
    final time = DateTime.now().millisecondsSinceEpoch;
    msg.sentTimestamp = time;
    history.saveMessage(uuid, id, sender, text, true, time, 'sending');
    if (root != null) history.linkReply(uuid, root, part);
    try {
      if (attachment != null) await saveFile(uuid, 0, attachment);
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
