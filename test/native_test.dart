import 'dart:io';
import '../host/server.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import '../.runtime/lib/rust/api/api.dart' as api;
import '../.runtime/lib/rust/frb_generated.dart';
import '../server/account.dart';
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
    final normal = (message.message as api.Message_Message).field0;
    message.id = 'new-reply';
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
            messageproto: const api.MessageProto(unk1: 1, text: 'old reply')),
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
    store.db.dispose();
    store = History(path);
    check(store.messages(id, 50).any((r) => r['quote'] == 'hello'),
        'Durable inbox');
    print('Native library and local inbox checks passed.');
  } finally {
    store.db.dispose();
    await tmp.delete(recursive: true);
  }
}
