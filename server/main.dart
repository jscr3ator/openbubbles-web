import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';
import 'dart:math';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:sqlite3/open.dart' as sqlite;
import '../.runtime/lib/rust/frb_generated.dart';
import '../host/server.dart';
import 'account.dart';
import 'history.dart';

Future<void> main(List<String> args) async {
  // Linux runtime packages ship the versioned SONAME without development links.
  sqlite.open.overrideFor(sqlite.OperatingSystem.linux,
      () => DynamicLibrary.open('libsqlite3.so.0'));
  final state =
      Directory(Platform.environment['OBWEB_STATE'] ?? '.obweb').absolute;
  await state.create(recursive: true);
  final permissions = await Process.run('chmod', ['700', state.path]);
  if (permissions.exitCode != 0)
    throw StateError('Cannot secure the private server directory.');
  final lock =
      File('${state.path}/server.lock').openSync(mode: FileMode.append);
  lock.lockSync(FileLock.exclusive);
  final keyFile = File('${state.path}/access-key');
  if (!keyFile.existsSync()) {
    final random = Random.secure();
    keyFile.writeAsStringSync(
        base64Url
            .encode(List.generate(32, (_) => random.nextInt(256)))
            .replaceAll('=', ''),
        flush: true);
  }
  await RustLib.init(
      externalLibrary: ExternalLibrary.open(
          File('.runtime/librust_lib_bluebubbles.so').absolute.path));
  final history = History('${state.path}/inbox.sqlite');
  final account = Account(state.path, history);
  if (File('${state.path}/hw_info.plist').existsSync() ||
      File('${state.path}/id.plist').existsSync()) {
    account.stage = 'restore';
    unawaited(account.setup({'stage': 'restore'}).catchError((Object _) {
      account.stage = 'restore';
      account.notice =
          'Could not reconnect to Apple. Retry when the server is online.';
      return account.status;
    }));
  }
  // Start incremental imports only after the owner has completed the first sync.
  Timer.periodic(const Duration(minutes: 15), (_) {
    if (account.stage == 'ready')
      unawaited(account.cloud.fetchSharedProfiles());
    if (account.stage == 'ready' &&
        account.cloud.phase != 'approval' &&
        history.preference('last-sync') != null) {
      unawaited(account.cloud.action({}));
    }
  });
  final server = await serveInbox(
    container: args.contains('--container'),
    port: int.parse(Platform.environment['OBWEB_PORT'] ?? '8741'),
    key: keyFile.readAsStringSync().trim(),
    database: history.db,
    loadAsset: (name) => File('web/$name').readAsBytes(),
    accountStatus: () => account.status,
    setup: account.setup,
    sync: account.cloud.action,
    changes: history.changes,
    alerts: history.alerts,
    alertChat: history.alertChat,
    callAction: account.calls.action,
    callStatus: () => account.calls.status,
    setPinned: history.setPinned,
    movePin: history.movePin,
    contacts: history.contacts,
    setContactName: history.setContactName,
    unmatched: history.unmatched,
    search: history.search,
    thread: history.thread,
    library: history.library,
    messageAction: account.action,
    renameGroup: account.renameGroup,
    attachment: account.cloud.download,
    portrait: (hash) => history.db.select(
        'SELECT mime,data,crop FROM portrait WHERE hash=?', [hash]).firstOrNull,
    setPortrait: account.cloud.setPortrait,
    newChat: account.newChat,
    newConversation: account.newConversation,
    signal: account.signal,
    setReadReceipts: (on) =>
        history.setPreference('read-receipts', on.toString()),
    checkAccess: () {
      if (account.stage != 'ready')
        throw const WebProblem(409, 'Complete Apple Account setup first.');
    },
    chats: (offset) async => history.chats(offset),
    messages: (id, offset) async => history.messages(id, offset),
    locate: history.locate,
    sendFile: account.sendFile,
    enqueue: (id, text, parent, effect, spans, part) =>
        account.send(id, text, parent, effect, spans: spans, selected: part),
  );
  stdout
      .writeln('OpenBubbles Web listening on http://127.0.0.1:${server.port}');
  stdout.writeln('Private access key file: ${keyFile.path}');
  if (args.contains('--show-key') && stdout.hasTerminal) {
    stdout.writeln(
        'Keep this key private. Anyone with it can access your messages.');
    stdout.writeln(keyFile.readAsStringSync().trim());
  }
  // Hold the file lock throughout this registration's lifetime.
  await ProcessSignal.sigterm.watch().first;
  await server.close(force: true);
  lock.closeSync();
  exit(0);
}
