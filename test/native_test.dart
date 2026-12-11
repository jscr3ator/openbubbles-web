import 'dart:io';
import '../host/server.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import '../.runtime/lib/rust/api/api.dart' as api;
import '../.runtime/lib/rust/frb_generated.dart';
import '../server/account.dart';
import '../server/body.dart';
import '../server/contacts.dart';
import '../host/media.dart';
import 'dart:convert';
import '../server/history.dart';

void check(bool condition, String name) {
  if (!condition) throw StateError(name);
}

// The chat importer only checks for asset presence. The native downloader owns the opaque value.
class FixtureGroupPhoto implements api.Asset {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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
    final baseline = await store.changes(null);
    message.sentTimestamp = 1700000000000;
    await account.received(message);
    await account.received(message);
    final chat = store.chats(0).single;
    check(chat['name'] == 'friend@example.com' && chat['unread'] == true,
        'Incoming conversation');
    final alert = store.alerts(baseline, false).single;
    check(alert.length == 1 && alert.containsKey('id'),
        'Private alert contains only a cursor');
    check(
        store.alertChat(alert['id'] as int)?['id'] == chat['id'] &&
            store.alerts(baseline, true).single['body'] == 'hello' &&
            store.chats(0).single['unread'] == true,
        'Alerts do not read or duplicate messages');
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
    for (final effect in messageEffects) {
      final envelope =
          await account.buildOutgoing(id, 'Effect fixture', null, effect);
      check((envelope.message as api.Message_Message).field0.effect == effect,
          'Native effect envelope preserves $effect');
    }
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
    check(
        store.alerts(baseline, true).length == 2 &&
            store.alerts(baseline, true).first['body'] == 'Invisible ink' &&
            store.alerts(baseline, true).last['body'] == 'Attachment',
        'Ignore reactions and duplicates, conceal invisible ink, preview files');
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
    final (cardName, cardAddresses) = contactDetails(
        'N:Lane;Avery;;;\r\nTEL;VALUE=uri:tel:(415) 555-0123;ext=45\r\nitem1.EMAIL:mailto:AVERY@example.org');
    check(
        cardName == 'Avery Lane' &&
            cardAddresses.join(',') ==
                'tel:+14155550123,mailto:avery@example.org' &&
            contactDetails('FN:\nORG:Example Co;Research').$1 == 'Example Co',
        'vCard fallback names, phone extensions and address normalization');
    check(
        vcardPhotoLink(
                    'PHOTO;VALUE=uri:https://contacts.icloud.com/picture') !=
                null &&
            vcardPhotoLink(
                    'PHOTO;VALUE=uri:https://icloud.com.example.org/picture') ==
                null &&
            vcardPhotoCrop('PHOTO;X-ABCROP=ABClipRect_1&5&7&127&127:abc') ==
                '5,7,127',
        'Restricted iCloud photo links and square crop');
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
      ..contact = store.callContact(id)
      ..phase = 'ringing';
    final connected = api.FTMessage.joinEvent(
        guid: 'A', participant: BigInt.one, handle: id, ring: false);
    await calls.received(connected);
    final start = calls.status!['connectedAt'];
    check(
        start is int &&
            calls.phase == 'connected' &&
            calls.contact?['id'] == id &&
            !calls.contact!.containsKey('preview'),
        'FaceTime uses the conversation portrait without message previews');
    await calls.received(connected);
    check(calls.status!['connectedAt'] == start,
        'Joining again preserves call time');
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
    check(
        calls.status == null &&
            calls.guests.isEmpty &&
            calls.contact == null &&
            calls.connectedAt == null,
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
    final fresh = Account(tmp.path, store)..handles = account.handles;
    final self = fresh.handles.first;
    store.saveChat(self, [self], self, null, null);
    store.saveMessage('self-check', self, self, 'fixture', true, 42, 'sent');
    store.receipt('self-check', 'mailto:elsewhere@example.com', 'read');
    check(store.messages(self, 0).single['status'] == 'sent',
        'Ignore receipts from other conversations');
    store.receipt('self-check', self, 'delivered');
    check(store.messages(self, 0).single['status'] == 'delivered',
        'A self-addressed receipt confirms delivery');
    const sender = 'mailto:parts@example.com';
    final composite = await api.newMsg(
        sender: sender,
        conversation:
            api.ConversationData(participants: [fresh.handles.first, sender]),
        message: api.Message.message(api.NormalMessage(
            service: const api.MessageType.iMessage(),
            voice: false,
            parts: api.MessageParts(field0: [
              api.IndexedMessagePart(
                  idx: 0,
                  part_: const api.MessagePart.text('Hi 🎉', Account.plain)),
              api.IndexedMessagePart(
                  idx: 2, part_: api.MessagePart.attachment(stamp)),
              api.IndexedMessagePart(
                  idx: 12,
                  part_: const api.MessagePart.text(
                      'again', api.TextFormat.effect(api.TextEffect.ripple))),
            ]))));
    final cId = composite.id;
    await fresh.received(composite);
    for (final icon in ['🛼', '👩🏽‍💻', '🇲🇽', '1️⃣']) {
      final custom = api.Message.react(api.ReactMessage(
          toUuid: cId,
          toPart: 12,
          toText: 'again',
          reaction: api.ReactMessageType.react(
              reaction: Account.tapback(icon), enable: true)));
      fresh.applyAction(sender, sender, custom, 1);
      check(
          (store.messages(sender, 0).single['reactions'] as List)
                  .single['icon'] ==
              icon,
          'Custom Tapback retains emoji and selected part');
    }
    for (final invalid in ['text', '🎉🎉', '1', '🍋\n']) {
      try {
        Account.tapback(invalid);
        throw StateError('Invalid custom Tapback accepted');
      } on WebProblem catch (e) {
        check(e.status == 400, 'Invalid Tapback rejected');
      }
    }
    final piece = store.messages(sender, 0).single;
    check(
        (piece['parts'] as List).length == 3 &&
            store.replyTarget(sender, cId, selected: 12)['part'] == '12:6:5',
        'Explicit nonconsecutive identifiers and UTF-16 positions');
    check(store.replyTarget(sender, cId, selected: 2)['part'] == '2:5:1',
        'Attachment range is one object replacement character');
    final rich = await fresh.buildOutgoing(sender, 'Go 🎉 now', cId, confetti,
        selected: 12,
        spans: checkedSpans('Go 🎉 now', [
          {
            'start': 0,
            'end': 2,
            'styles': ['bold', 'italic']
          },
          {
            'start': 3,
            'end': 5,
            'styles': ['ripple']
          }
        ]));
    final richBody = (rich.message as api.Message_Message).field0;
    check(richBody.replyPart == '12:6:5' && richBody.effect == confetti,
        'Native selected-part reply with bubble and text effects');
    final nativeText = nativeRuns(rich.id, richBody.parts);
    check(
        runText(nativeText) == 'Go 🎉 now' &&
            (nativeText[0]['styles'] as List).join(',') == 'bold,italic' &&
            (nativeText[2]['styles'] as List).single == 'ripple',
        'Rich text survives native serialization');
    await fresh.received(rich);
    final replies = store.thread(sender, cId, 0, 12);
    check(
        replies.length == 2 &&
            replies.last['quote'] == 'again' &&
            store.thread(sender, cId, 0, 2).length == 1,
        'Thread and quoted snippet scoped to selected part');
    fresh.applyEdit(sender, cId, sender, 'new', false, 300, part: 12, runs: [
      {
        'text': 'new',
        'styles': ['nod']
      }
    ]);
    fresh.applyEdit(sender, cId, sender, 'Message unsent', true, 250, part: 2);
    fresh.applyEdit(sender, cId, sender, 'older', false, 299, part: 12);
    await fresh.received(composite);
    check(
        !store.withdrawn(cId) &&
            store.part(cId, 2)?['withdrawn'] == 1 &&
            runText(store.part(cId, 12)!['runs'] as List<Row>) == 'new' &&
            store.db.select(
                'SELECT 1 FROM message_file WHERE message=?', [cId]).isEmpty,
        'Per-part mutations survive duplicate originals, preserving siblings');
    final attributed = api.nscoderEncode(value: [
      api.NSAttributedString(text: '🎉 hi', ranges: [
        (
          2,
          api.NSDictionaryTypedCoder(field0: {
            '__kIMTextEffectAttributeName':
                const api.NSNumber(field0: 9).encode()
          })
        ),
        (
          3,
          api.NSDictionaryTypedCoder(field0: {
            '__kIMTextUnderlineAttributeName':
                const api.NSNumber(field0: 1).encode()
          })
        )
      ]).encode()
    ]);
    fresh.cloud.importMessage(
        'rich-cloud',
        api.CloudMessage(
            type: 0,
            error: 0,
            chatId: 'cloud-id',
            sender: 'friend@example.com',
            time: 9,
            destinationCallerId: 'me@example.com',
            msgProto: api.encodeMessageproto(
                messageproto:
                    api.MessageProto(unk1: 1, attributedBody: attributed)),
            flags: api.MessageFlags.fromBitsTruncate(val: 0),
            guid: 'rich-cloud',
            service: 'iMessage'));
    final restored = store.part('rich-cloud', 0)!['runs'] as List<Row>;
    check(
        restored[0]['text'] == '🎉' &&
            (restored[0]['styles'] as List).single == 'shake' &&
            (restored[1]['styles'] as List).single == 'underline',
        'iCloud attributed ranges and flags');
    for (final e in api.TextEffect.values) {
      final w = await fresh.buildOutgoing(sender, 'text', null, null, spans: [
        {
          'start': 0,
          'end': 4,
          'styles': [e.name]
        }
      ]);
      final b = (w.message as api.Message_Message)
          .field0
          .parts
          .field0
          .single
          .part_ as api.MessagePart_Text;
      check((b.field1 as api.TextFormat_Effect).field0 == e,
          'Native effect ${e.name}');
    }
    store.db.dispose();
    store = History(path);
    check(
        store.part(cId, 2)!['withdrawn'] == 1 &&
            (store.part('rich-cloud', 0)!['runs'] as List).first['text'] ==
                '🎉',
        'Rich transcript remains durable');
    final group = api.CloudChat(
        style: 43,
        isFiltered: 0,
        successfulQuery: 1,
        state: 3,
        chatIdentifier: 'team',
        groupId: 'team',
        originalGroupId: 'team',
        guid: 'team',
        lastAddressedHandle: 'me@example.com',
        serviceName: 'iMessage',
        participants: [
          api.CloudParticipant(uri: 'one@example.com'),
          api.CloudParticipant(uri: 'two@example.com')
        ],
        prop001: const api.CloudProp001(syndicationType: 0),
        lastReadMessageTimestamp: 0,
        groupPhotoGuid: 'asset-1',
        groupPhoto: FixtureGroupPhoto());
    final portraits = Account(tmp.path, store)..handles = [self];
    portraits.cloud.importChat('team-record', group);
    final groupFile = File('${tmp.path}/group.gif');
    await groupFile
        .writeAsBytes((stamp.aType as api.AttachmentType_Inline).field0);
    await portraits.cloud.saveGroupPortrait('team', 'team-record', groupFile);
    portraits.cloud.importChat('team-record', group);
    final hash =
        store.chats(0).firstWhere((c) => c['id'] == 'team')['groupPhoto'];
    check(
        hash != null &&
            store.db.select('SELECT mime FROM portrait WHERE hash=?',
                    [hash]).single['mime'] ==
                'image/gif',
        'Group portrait survives duplicate cloud import');
    group.groupPhoto = null;
    portraits.cloud.importChat('team-record', group);
    check(
        store.chats(0).firstWhere((c) => c['id'] == 'team')['groupPhoto'] ==
            null,
        'Removing a group photo restores the member collage');
    final art = portraits.cloud.setPortrait('team', 'unicorn', null);
    check(
        art == 'unicorn' &&
            store
                    .chats(0)
                    .firstWhere((c) => c['id'] == 'team')['portraitChoice'] ==
                art,
        'Local portrait override is independent of iCloud photos');
    final photoHash =
        portraits.cloud.setPortrait('team', null, [255, 216, 255, 217]);
    check(
        store.db.select('SELECT length(data) AS n FROM portrait WHERE hash=?',
                [photoHash]).single['n'] ==
            4,
        'Uploaded portrait persists in private photo storage');
    portraits.cloud.setPortrait('team', null, null);
    check(
        store.chats(0).firstWhere((c) => c['id'] == 'team')['portraitChoice'] ==
            null,
        'Restore automatic portrait');
    store.saveMessage('match-visible', 'team', self,
        'Large ÉCLAIR with 25% left', true, 9, 'sent');
    store.saveMessage(
        'match-hidden', 'team', self, 'Secret ÉCLAIR', true, 8, 'sent');
    store.setEffect('match-hidden', ink);
    for (final message in ['match-visible', 'match-hidden']) {
      store.db.execute(
          "INSERT INTO cloud_file(record,guid,name,mime,bytes) VALUES(?,?,'lake.png','image/png',1)",
          [message, message]);
      store.db
          .execute('INSERT INTO message_file VALUES(?,?)', [message, message]);
    }
    check(
        store.library('photo', 'lake', 0, 'team').single['record'] ==
                'match-visible' &&
            store.library('photo', 'lake', 0, 'second').isEmpty,
        'Shared photos respect the conversation and hidden messages');
    for (final (name, mime) in [
      ('clip.MOV', null),
      ('invoice.pdf', 'application/pdf'),
      ('voice.mp4', 'audio/mp4')
    ]) {
      store.db.execute(
          'INSERT INTO cloud_file(record,guid,name,mime,bytes) VALUES(?,?,?,?,1)',
          [name, name, name, mime]);
      store.db.execute(
          "INSERT INTO message_file VALUES('match-visible',?)", [name]);
    }
    check(
        store.library('video', '', 0, 'team').single['name'] == 'clip.MOV' &&
            store.library('file', '', 0, 'team').length == 2 &&
            store.library('file', 'invoice', 0, 'team').single['time'] == 9,
        'Shared files and videos support missing MIME metadata, date order and audio-only MP4s');
    final results = store.search('éclair', 0);
    check(
        (results['messages'] as List).single['id'] == 'match-visible' &&
            (results['threads'] as Map)['team']['members'].length == 2,
        'Unicode matches include their conversation and preserve Invisible Ink');
    check(
        (store.search('25%', 0)['messages'] as List).length == 1 &&
            (store.search('one@example', 0)['chats'] as List).single['id'] ==
                'team',
        'Literal search and group member lookup');
    check((store.search('later', 50)['messages'] as List).length == 2,
        'Older matching messages remain reachable');
    const reader = 'mailto:reader@example.com';
    store.saveChat(reader, [reader], self, null, null);
    store.saveMessage(
        'read-first', reader, reader, 'First', false, 100, 'sent');
    store.saveMessage(
        'read-latest', reader, reader, 'Latest', false, 200, 'sent');
    final device = Account(tmp.path, store)..handles = [self];
    Future<void> readEvent(
        String id, String sender, int time, api.Message event) async {
      final msg = await api.newMsg(
          sender: sender,
          conversation: api.ConversationData(participants: [self, reader]),
          message: event);
      msg.id = id;
      msg.sentTimestamp = time;
      await device.received(msg);
    }

    bool unread() => store.chat(reader)['unread'] == 1;
    await readEvent('read-first', self, 201, const api.Message.read());
    check(unread(), 'An older receipt keeps a newer incoming message unread');
    await readEvent('read-latest', self, 202, const api.Message.read());
    check(!unread(), 'Own Apple device clears the conversation unread badge');
    await readEvent('read-latest', reader, 204, const api.Message.markUnread());
    check(!unread(), 'A peer cannot change the inbox read state');
    await readEvent('read-latest', self, 205, const api.Message.markUnread());
    await readEvent('read-latest', self, 203, const api.Message.read());
    check(unread(), 'An explicit device mark survives an older read receipt');
    store.messages(reader, 0);
    await readEvent('read-latest', self, 205, const api.Message.markUnread());
    check(!unread(), 'Rereading locally survives duplicate remote events');
    final shared = api.ShareProfileMessage(
        cloudKitRecordKey: 'public-profile-fixture',
        cloudKitDecryptionRecordKey: Uint8List(32));
    final profileMessage = await api.newMsg(
        sender: reader,
        conversation: api.ConversationData(participants: [reader, self]),
        message: api.Message.shareProfile(shared));
    profileMessage.sentTimestamp = 501;
    await device.received(profileMessage);
    final pending = store.db.select(
        'SELECT pending FROM shared_profile WHERE address=?',
        [reader]).single['pending'] as String;
    check(
        (await api.decodeProfileMessage(s: pending)).cloudKitRecordKey ==
            shared.cloudKitRecordKey,
        'A native share queues a recoverable photo fetch');
    final profile = api.IMessageNicknameRecord(
        name: const api.IMessageNameRecord(
            name: 'Alex Sample', first: 'Alex', last: 'Sample'),
        image: await groupFile.readAsBytes());
    await device.cloud
        .saveSharedProfile(reader, shared.cloudKitRecordKey, profile);
    Row readerChat() =>
        store.chats(0).firstWhere((chat) => chat['id'] == reader);
    final sharedHash = (readerChat()['photos'] as List).single;
    check(
        sharedHash != null &&
            readerChat()['name'] == 'Maybe: Alex Sample' &&
            store.contacts('Alex Sample').single['address'] == reader &&
            store.db.select(
                    'SELECT pending FROM shared_profile WHERE address=?',
                    [reader]).single['pending'] ==
                null,
        'A downloaded real portrait and suggested name are exposed without retaining its key');
    store.db
        .execute('INSERT INTO contact VALUES(?,?)', [reader, 'My saved name']);
    store.db.execute('INSERT INTO contact_portrait VALUES(?,?)',
        [reader, 'address-book-photo']);
    check(
        readerChat()['name'] == 'My saved name' &&
            (readerChat()['photos'] as List).single == 'address-book-photo',
        'Saved contacts and portraits take precedence over a shared profile');
    Future<void> renameEvent(String actor, String title, int time) async {
      final msg = await api.newMsg(
          sender: actor,
          conversation: api.ConversationData(senderGuid: 'team', participants: [
            self,
            'mailto:one@example.com',
            'mailto:two@example.com'
          ]),
          message:
              api.Message.renameMessage(api.RenameMessage(newName: title)));
      msg.id = 'rename-$time';
      msg.sentTimestamp = time;
      await device.received(msg);
    }

    await renameEvent('mailto:one@example.com', 'Book club', 800);
    await renameEvent('mailto:two@example.com', 'Old name', 790);
    await renameEvent('mailto:one@example.com', 'Book club', 800);
    await renameEvent('mailto:stranger@example.com', 'Wrong group', 820);
    check(
        store.chat('team')['group_name'] == 'Book club' &&
            store
                    .messages('team', 0)
                    .where((m) => m['renamedTo'] != null)
                    .length ==
                2,
        'Group renames survive late and duplicate events; nonmembers cannot rename a group');
    await renameEvent(self, '', 830);
    store.saveChat('team', ['mailto:one@example.com', 'mailto:two@example.com'],
        self, 'team', 'Outdated cloud title');
    check(
        store.chat('team')['group_name'] == null &&
            store.chat('team')['name'] == 'one@example.com, two@example.com' &&
            (store.search('Outdated cloud title', 0)['chats'] as List).isEmpty,
        'Clearing the title restores its members even after a stale snapshot');
    api.CloudMessage archived(String chatRef, String guid, {String? groupId}) =>
        api.CloudMessage(
            type: 0,
            error: 0,
            chatId: chatRef,
            guid: guid,
            time: 1,
            sender: 'old@example.org',
            destinationCallerId: 'me@example.com',
            service: 'iMessage',
            msgProto: cloudMessage.msgProto,
            flags: cloudMessage.flags,
            msgProto4: groupId == null
                ? null
                : api.encodeMessageproto4(
                    messageproto4: api.MessageProto4(groupId: groupId)));
    device.cloud.importMessage('old-chat-message',
        archived('iMessage;-;old@example.org', 'old-direct'));
    device.cloud.importMessage('old-group-message',
        archived('old-group-ref', 'old-group', groupId: 'team'));
    device.cloud.importMessage(
        'unknown-group', archived('iMessage;+;unlisted', 'unresolved'));
    check(
        store.chat('mailto:old@example.org')['unread'] == 0 &&
            store.locate('mailto:old@example.org', 'old-direct') == 0 &&
            store.locate('team', 'old-group') >= 0 &&
            store.unmatched('old reply', 0).single['id'] == 'unresolved' &&
            store.unmatched('', 50).isEmpty,
        'Restores missing direct chats and resolves old groups only when an identifier matches');
    store.setContactName(reader, reader, 'New name');
    check(
        readerChat()['name'] == 'New name' &&
            store.contacts('New name').single['address'] == reader,
        'Local contact edits take priority across the inbox');
    store.setContactName(reader, reader, '');
    check(readerChat()['name'] == 'My saved name',
        'Clearing an edit restores the saved name');
    device.cloud.importMessage(
        'unknown-group', archived('iMessage;+;unlisted', 'unresolved'));
    check(store.unmatched('', 0).length == 1, 'Archive imports are idempotent');
    device.cloud.importMessage('unknown-group', archived('team', 'unresolved'));
    check(
        store.unmatched('', 0).isEmpty &&
            store.locate('team', 'unresolved') >= 0,
        'When a conversation becomes known, only its matched copy is visible');
    for (final cursor in [
      'cursor-v5-Messages',
      'cursor-v3-Conversations',
      'cursor-v2-Attachments'
    ]) store.setPreference(cursor, 'checkpoint');
    store.setPreference('last-sync', 'completed import');
    device.cloud.restartImport();
    check(
        store.preference('cursor-v5-Messages') == null &&
            store.preference('cursor-v3-Conversations') == null &&
            store.preference('cursor-v2-Attachments') == null &&
            store.preference('last-sync') == 'completed import' &&
            store.locate('team', 'old-group') >= 0,
        'A full history recheck resets sync positions and preserves the inbox');
    for (var pass = 1; pass <= 2; pass++) {
      device.cloud.skippedByReason.clear();
      await device.cloud.pages<int>('Messages', (cursor) async {
        check(
            (pass == 1 && cursor == null) || (pass == 2 && cursor?.single == 1),
            'Resumes history check at its saved page');
        return (
          Uint8List.fromList([pass]),
          <String, int?>{'record-$pass': pass},
          3
        );
      }, (_, __) => device.cloud.skip('conversation'));
    }
    check(
        jsonDecode(store.preference('history-check-issues')!)['conversation'] ==
            2,
        'A resumed full check retains the issue count from its earlier pages');
    print('Native library and local inbox checks passed.');
  } finally {
    store.db.dispose();
    await tmp.delete(recursive: true);
  }
}
