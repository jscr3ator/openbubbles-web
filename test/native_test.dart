import 'dart:io';
import '../host/server.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import '../.runtime/lib/rust/api/api.dart' as api;
import '../.runtime/lib/rust/frb_generated.dart';
import '../server/account.dart';
import '../server/contacts.dart';
import '../host/media.dart';
import 'dart:convert';
import '../server/history.dart';

void check(bool condition, String name) {
  if (!condition) throw StateError(name);
}

Future<void> main() async {
  await RustLib.init(
      externalLibrary:
          ExternalLibrary.open('.runtime/librust_lib_bluebubbles.so'));
  final tmp = await Directory.systemTemp.createTemp('obweb-test-');
  final path = '${tmp.path}/messages.sqlite';
  var store = History(path);
  try {
    final account = Account(tmp.path, store)
      ..handles = ['mailto:me@example.com'];
    await account.restore();
    check(account.stage == 'hardware',
        'New server starts at hardware activation');
    // Exercise the actual release's message constructor and decode its returned payload.
    final message = await api.newMsg(
        sender: 'mailto:friend@example.com',
        conversation: api.ConversationData(participants: [
          'mailto:me@example.com',
          'mailto:friend@example.com'
        ]),
        message: api.Message.message(api.NormalMessage(
            service: const api.MessageType.iMessage(),
            voice: false,
            parts: api.MessageParts(field0: [
              api.IndexedMessagePart(
                  part_: const api.MessagePart.text(
                      'hello',
                      api.TextFormat.flags(api.TextFlags(
                          bold: false,
                          italic: false,
                          underline: false,
                          strikethrough: false))))
            ]))));
    message.sentTimestamp = 1700000000000;
    await account.received(message);
    await account.received(message);
    final chat = store.chats(0).single;
    check(chat['name'] == 'friend@example.com' && chat['unread'] == true,
        'Incoming conversation');
    final rows = store.messages(chat['id'] as String, 0);
    check(rows.single['text'] == 'hello' && rows.single['mine'] == false,
        'Duplicate suppression');
    check(store.chats(0).single['unread'] == false, 'Read status');
    final id = chat['id'] as String;
    final root = message.id;
    const confetti = 'com.apple.messages.effect.CKConfettiEffect';
    const ink = 'com.apple.MobileSMS.expressivesend.invisibleink';
    final outgoing =
        await account.buildOutgoing(id, 'celebrate', root, confetti);
    final built = (outgoing.message as api.Message_Message).field0;
    check(
        built.effect == confetti &&
            built.replyGuid == root &&
            built.replyPart == '0:0:5',
        'Native outgoing effect and reply');
    final reaction = api.Message.react(api.ReactMessage(
        toUuid: root,
        toPart: 0,
        toText: 'hello',
        reaction: const api.ReactMessageType.react(
            reaction: api.Reaction.heart(), enable: true)));
    final event = await api.newMsg(
        sender: message.sender!,
        conversation: message.conversation!,
        message: reaction);
    event.sentTimestamp = message.sentTimestamp + 3;
    await account.received(event);
    await account.received(event);
    check(
        (store.messages(id, 0).single['reactions'] as List).single['icon'] ==
            '❤️',
        'Native Tapback is idempotent');
    account.applyAction(
        id,
        message.sender!,
        api.Message.react(api.ReactMessage(
            toUuid: root,
            toPart: 0,
            toText: 'hello',
            reaction: const api.ReactMessageType.react(
                reaction: api.Reaction.heart(), enable: false))),
        event.sentTimestamp + 1);
    await account.received(event);
    check((store.messages(id, 0).single['reactions'] as List).isEmpty,
        'Stale reaction cannot resurrect a removed Tapback');
    final normal = (message.message as api.Message_Message).field0;
    message.id = 'new-reply';
    normal.effect = confetti;
    normal.replyGuid = root;
    normal.replyPart = '0:0:5';
    normal.parts = api.MessageParts(field0: [
      api.IndexedMessagePart(
          part_: api.MessagePart.attachment(api.Attachment(
              aType: api.AttachmentType.inline(Uint8List.fromList([1, 2, 3])),
              part_: 0,
              utiType: 'public.data',
              mime: 'application/octet-stream',
              name: 'fixture.bin',
              iris: false)))
    ]);
    await account.received(message);
    await account.received(message);
    final reply = store.messages(id, 0).first;
    check(
        reply['parent'] == root &&
            reply['quote'] == 'hello' &&
            store.replyTarget(id, 'new-reply')['part'] == '0:0:5',
        'Incoming thread and quoted text');
    check((reply['files'] as List).single['name'] == 'fixture.bin',
        'Incoming attachment survives native serialization');
    check(
        reply['effect'] == confetti &&
            store.thread(id, root, 0).length == 2 &&
            store.thread('other', root, 0).isEmpty,
        'Effect, thread count, chat isolation');
    store.setEffect(root, ink);
    check(store.messages(id, 0).first['quote'] == 'Invisible ink',
        'Covered quote stays concealed');
    store.setEffect('new-reply', ink);
    check(store.chats(0).single['preview'] == 'Invisible ink',
        'Covered sidebar stays concealed');
    store.setEffect(root, confetti);
    final fileData = (reply['files'] as List).single;
    final cached = await account.cloud.download(fileData['record'] as String);
    check((await cached.readAsBytes()).join(',') == '1,2,3',
        'Download native inline bytes through the real cache');
    check(
        fileData['mime'] == 'application/octet-stream' &&
            fileData['bytes'] == 3,
        'File metadata');
    final rev = await store.changes(null);
    final wake = store.changes(rev);
    store.db.execute('INSERT INTO contact VALUES(?,?)', [id, 'Avery']);
    check(await wake.timeout(const Duration(seconds: 1)) != rev,
        'Committed changes wake the inbox');
    store.setPinned(id, true);
    check(
        store.chats(0).single['pinned'] == true &&
            store.contacts('ave').single['address'] == id,
        'Persistent pins and contact lookup');
    store.setPinned(id, false);
    check(store.chats(0).single['pinned'] == false, 'Unpin');
    check((store.chats(0).single['memberNames'] as List).single == 'Avery',
        'Member name from contacts');
    account.cloud.importChat(
        'ck-chat',
        api.CloudChat(
            style: 45,
            isFiltered: 0,
            successfulQuery: 1,
            state: 3,
            chatIdentifier: 'cloud-id',
            groupId: 'cloud-group',
            serviceName: 'iMessage',
            originalGroupId: 'cloud-group',
            participants: [api.CloudParticipant(uri: 'friend@example.com')],
            prop001: const api.CloudProp001(syndicationType: 0),
            lastReadMessageTimestamp: 0,
            lastAddressedHandle: 'me@example.com',
            guid: 'ck-chat'));
    final cloudMessage = api.CloudMessage(
        type: 0,
        error: 0,
        chatId: 'cloud-id',
        sender: 'friend@example.com',
        time: 1,
        destinationCallerId: 'me@example.com',
        msgProto: api.encodeMessageproto(
            messageproto: const api.MessageProto(
                unk1: 1, text: 'old reply', effect: confetti)),
        flags: api.MessageFlags.fromBitsTruncate(val: 0),
        guid: 'older',
        service: 'iMessage',
        msgProto2: api.encodeMessageproto2(
            messageproto2: api.MessageProto2(reply: 'r:0:0:5:$root')));
    account.cloud.importMessage('record', cloudMessage);
    account.cloud.importMessage('record', cloudMessage);
    check(
        store.chats(0).single['unread'] == false &&
            store.messages(id, 0).last['quote'] == 'hello',
        'Cloud thread import and dedup');
    check(store.messages(id, 0).last['effect'] == confetti,
        'Cloud effect import');
    void cloudReaction(int type, int time) => account.cloud.importMessage(
        'associated',
        api.CloudMessage(
            type: 0,
            error: 0,
            chatId: 'cloud-id',
            sender: 'friend@example.com',
            time: time,
            destinationCallerId: 'me@example.com',
            msgProto: api.encodeMessageproto(
                messageproto: api.MessageProto(
                    unk1: 1,
                    associatedMessageGuid: 'p:0/older',
                    associatedMessageType: type)),
            flags: api.MessageFlags.fromBitsTruncate(val: 0),
            guid: 'react-$time',
            service: 'iMessage'));
    cloudReaction(2001, 1000000);
    check(
        (store.messages(id, 0).last['reactions'] as List).single['icon'] ==
            '👍',
        'Cloud reaction attaches to target');
    cloudReaction(3001, 2000000);
    cloudReaction(2001, 1000000);
    check((store.messages(id, 0).last['reactions'] as List).isEmpty,
        'Cloud removal survives replay');
    final mutation = api.Message.edit(api.EditMessage(
        tuuid: 'new-reply',
        editPart: 0,
        newParts: api.MessageParts(field0: [
          api.IndexedMessagePart(
              part_: const api.MessagePart.text('corrected', Account.plain))
        ])));
    account.applyAction(id, 'mailto:other@example.org', mutation, 5);
    check(store.messages(id, 0).first['text'] == 'Attachment',
        'Wrong author cannot edit');
    account.applyAction(id, message.sender!, mutation, 6);
    account.applyAction(id, message.sender!, mutation, 6);
    check(
        store.messages(id, 0).first['text'] == 'corrected' &&
            store.messages(id, 0).first['edits'] == 1,
        'Edit, deduplication');
    final undo =
        api.Message.unsend(api.UnsendMessage(tuuid: 'new-reply', editPart: 0));
    account.applyAction(id, message.sender!, undo, 7);
    check(
        store.messages(id, 0).first['withdrawn'] == 1 &&
            (store.messages(id, 0).first['files'] as List).isEmpty,
        'Undo Send');
    final photo = vcardPhoto(
        'PHOTO;ENCODING=b:${base64Encode([255, 216, 255, 0, 0, 0, 0, 0])}');
    check(
        photo != null &&
            portraitMime(photo) == 'image/jpeg' &&
            vcardPhoto('PHOTO:https://example.org/no') == null,
        'Private embedded contact portrait only');
    final caf = File('${tmp.path}/fixture.caf');
    final audio = await Process.run('ffmpeg', [
      '-nostdin',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'anullsrc',
      '-t',
      '0.12',
      '-c:a',
      'pcm_s16le',
      caf.path
    ]);
    check(audio.exitCode == 0, 'Create short silent audio fixture');
    final webm = File('${tmp.path}/sample.webm');
    final browserAudio = await Process.run('ffmpeg', [
      '-nostdin',
      '-v',
      'error',
      '-i',
      caf.path,
      '-c:a',
      'libopus',
      webm.path
    ]);
    check(browserAudio.exitCode == 0, 'Create browser audio fixture');
    final voice =
        await encodeVoice(webm, 'audio/webm', File('${tmp.path}/sample.m4a'));
    final att = api.Attachment(
        aType: api.AttachmentType.inline(await voice.readAsBytes()),
        part_: 0,
        utiType: 'public.mpeg-4-audio',
        mime: 'audio/mp4',
        name: 'Audio Message.m4a',
        iris: false);
    final nativeVoice = await account.buildOutgoing(
        id, 'Audio Message.m4a', null, confetti,
        attachment: att, kind: 'voice');
    final voiceBody = (nativeVoice.message as api.Message_Message).field0;
    check(
        voiceBody.voice &&
            voiceBody.effect == confetti &&
            voiceBody.parts.field0.single.part_ is api.MessagePart_Attachment,
        'Browser recording reaches native audio-message payload');
    final sticker = api.PartExtension.sticker(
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
        hash: 'fixture',
        stickerId: 'fixture');
    final stamp = api.Attachment(
        aType: api.AttachmentType.inline(
            base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==')),
        part_: 0,
        utiType: 'com.compuserve.gif',
        mime: 'image/gif',
        name: 'stamp.gif',
        iris: false);
    final nativeStamp = await account.buildOutgoing(id, 'stamp.gif', root, null,
        attachment: stamp, kind: 'sticker', extension: sticker);
    final stampBody = (nativeStamp.message as api.Message_Message).field0;
    check(
        stampBody.parts.field0.single.ext is api.PartExtension_Sticker &&
            stampBody.replyGuid == root,
        'Sticker extension and thread survive native serialization');
    final encoded = await audioPreview(caf);
    check(
        latin1.decode((await encoded.readAsBytes()).sublist(4, 8)) == 'ftyp' &&
            (await audioPreview(caf)).path == encoded.path,
        'CAF converts to cached MPEG-4 audio');
    for (var i = 0; i < 52; i++) {
      store.saveMessage('later-$i', id, 'me', 'later', true,
          message.sentTimestamp + 1, 'sent');
    }
    check(
        store.locate(id, root) == 50 &&
            store.messages(id, 50).any((r) => r['id'] == root),
        'Locate parent across pages');
    try {
      store.locate('another-chat', root);
      throw StateError('Locate crossed conversations');
    } on WebProblem catch (e) {
      check(e.status == 404, 'Unavailable parent');
    }
    store.confirm('later-1', 'read');
    store.confirm('later-1', 'sent');
    check(
        store.db
                .select("SELECT status FROM message WHERE id='later-1'")
                .single['status'] ==
            'read',
        'Receipts never regress');
    store.saveChat('second', ['second'], 'me', null, null);
    store.setPinned('second', true);
    store.setPinned(id, true);
    store.movePin(id, 'second');
    check(store.chats(0).first['id'] == id, 'Pin order after move');
    try {
      store.movePin('missing', id);
      throw StateError('Invalid move accepted');
    } on WebProblem {
      check(store.chats(0).first['id'] == id, 'Invalid move rolls back');
    }
    final lateEdit = api.Message.edit(api.EditMessage(
        tuuid: 'late-target',
        editPart: 0,
        newParts: api.MessageParts(field0: [
          api.IndexedMessagePart(
              part_: const api.MessagePart.text('new body', Account.plain))
        ])));
    account.applyAction(id, 'friend', lateEdit, 44);
    account.applyAction(id, 'other', lateEdit, 45);
    store.saveMessage(
        'late-target', id, 'friend', 'old body', false, 20, 'sent');
    account.replayChanges(id, 'late-target');
    check(store.replyTarget(id, 'late-target')['text'] == 'new body',
        'Out-of-order edit replays only for the message author');
    await account.received(message);
    check(
        store.db.select('SELECT 1 FROM message_file WHERE message=?',
            ['new-reply']).isEmpty,
        'Duplicate delivery cannot revive an unsent attachment');
    final calls = account.calls
      ..room = 'A'
      ..phase = 'connected';
    api.FTMessage join(String room) =>
        api.FTMessage.letMeInRequest(api.LetMeInRequest(
            sharedSecret: Uint8List(0),
            pseud: 'test',
            requestor: 'guest',
            nickname: 'Fixture',
            token: Uint8List(0),
            usage: 'obweb-$room'));
    await calls.received(join('B'));
    check(calls.guests.isEmpty, 'Reject join request from a different room');
    await calls.received(join('A'));
    check(calls.guests.length == 1,
        'Matching guest waits for explicit admission');
    calls.clear();
    check(calls.status == null && calls.guests.isEmpty,
        'End call clears pending requests');
    store.typing(id, 'friend', true);
    check((store.chats(0).first['typing'] as List).single == 'friend',
        'Peer typing');
    store.typing(id, 'friend', false);
    check((store.chats(0).first['typing'] as List).isEmpty, 'Typing stops');
    store.db.dispose();
    store = History(path);
    check(
        store.chats(0).first['pinned'] == true &&
            store.chats(0).first['id'] == id,
        'Pins and order survive restart');
    check(store.messages(id, 50).any((r) => r['quote'] == 'hello'),
        'Durable inbox');
    print('Native library and local inbox checks passed.');
  } finally {
    store.db.dispose();
    await tmp.delete(recursive: true);
  }
}
