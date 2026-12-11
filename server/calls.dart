import 'dart:async';
import 'dart:convert';
import 'dart:math';
import '../.runtime/lib/rust/api/api.dart' as api;
import '../host/server.dart';
import 'account.dart';

/// FaceTime routes audio and video through Apple's join page. Keep guest
/// approval on the signed-in inbox, scoped to the link for this specific room.
class Calls {
  final Account account;
  Calls(this.account);
  String? room, link;
  Row? contact;
  int? connectedAt;
  String name = '', phase = 'idle';
  bool busy = false;
  Timer? timeout;
  final guests = <String, api.LetMeInRequest>{};
  final _guestExpiry = <String, Timer>{};
  final random = Random.secure();
  String uuid() {
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = bytes[6] & 15 | 64;
    bytes[8] = bytes[8] & 63 | 128;
    final hex = bytes
        .map((n) => n.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
    return [
      hex.substring(0, 8),
      hex.substring(8, 12),
      hex.substring(12, 16),
      hex.substring(16, 20),
      hex.substring(20)
    ].join('-');
  }

  Row? get status => room == null
      ? null
      : {
          'id': room,
          'name': contact?['name'] ?? name,
          if (contact != null) 'contact': contact,
          if (connectedAt != null) 'connectedAt': connectedAt,
          'phase': phase,
          if (link != null) 'link': link,
          'guests': [
            for (final e in guests.entries)
              {'id': e.key, 'name': e.value.nickname ?? 'FaceTime guest'}
          ]
        };
  void clear() {
    timeout?.cancel();
    room = link = null;
    contact = null;
    connectedAt = null;
    name = '';
    phase = 'idle';
    for (final timer in _guestExpiry.values) {
      timer.cancel();
    }
    _guestExpiry.clear();
    guests.clear();
    account.history.notify();
  }

  Future<String> joinLink(String group) async {
    final raw = await api.getFtLink(
        facetime: account.messaging!.ftClient, usage: 'obweb-$group');
    final url = Uri.parse(raw);
    if (url.origin != 'https://facetime.apple.com' ||
        url.path != '/join' ||
        url.fragment.isEmpty) {
      throw const WebProblem(
          502, 'Apple returned an unavailable FaceTime link.');
    }
    return raw;
  }

  void ringTimeout(String group) {
    timeout?.cancel();
    timeout = Timer(const Duration(seconds: 45), () async {
      if (room != group || phase != 'ringing' && phase != 'incoming') return;
      final outgoing = phase == 'ringing';
      clear();
      if (outgoing) {
        try {
          await api.cancelFacetime(
              facetime: account.messaging!.ftClient, guid: group);
        } catch (_) {}
      }
    });
  }

  Future<Row> action(String chatId, Map body) async {
    final action = field(body, 'action'), ft = account.messaging!.ftClient;
    if (busy) throw const WebProblem(409, 'A call action is in progress.');
    busy = true;
    try {
      if (action == 'start') {
        if (room != null)
          throw const WebProblem(409, 'Finish the current call first.');
        final chat = account.history.chat(chatId);
        final participants =
            List<String>.from(jsonDecode(chat['members'] as String));
        final group = uuid(), own = chat['sender'] as String;
        final available = await api.validateTargetsFacetime(
            state: account.messaging!.client,
            targets: participants,
            sender: own);
        if (!participants.every(available.contains))
          throw const WebProblem(
              422, 'FaceTime is unavailable for these recipients.');
        final url = await joinLink(group);
        if (room != null)
          throw const WebProblem(409, 'Another call is active.');
        contact = account.history.callContact(chatId);
        room = group;
        name = chat['group_name'] as String? ?? chat['name'] as String;
        phase = 'ringing';
        try {
          await api.createFacetime(
              facetime: ft,
              uuid: group,
              handle: own,
              participants: participants);
        } catch (_) {
          clear();
          rethrow;
        }
        if (room == group) {
          link = url;
          if (phase == 'ringing') ringTimeout(group);
        }
      } else {
        final group = field(body, 'id');
        if (room != group) throw const WebProblem(409, 'This call has ended.');
        if (action == 'accept' && phase == 'incoming') {
          final url = await joinLink(group);
          if (room != group)
            throw const WebProblem(409, 'This call has ended.');
          timeout?.cancel();
          link = url;
          phase = 'joining';
        } else if (action == 'end') {
          if (phase == 'incoming') {
            await api.declineFacetime(facetime: ft, guid: group);
          } else {
            await api.cancelFacetime(facetime: ft, guid: group);
          }
          if (room == group) clear();
        } else if (action == 'admit' || action == 'deny') {
          final id = field(body, 'guest'), guest = guests[id];
          if (guest == null || guest.usage != 'obweb-$group')
            throw const WebProblem(404, 'Join request expired.');
          await api.answerFtRequest(
              facetime: ft,
              request: guest,
              approvedGroup: action == 'admit' ? group : null);
          guests.remove(id);
          _guestExpiry.remove(id)?.cancel();
        } else {
          throw const WebProblem(400, 'Unavailable call action.');
        }
      }
      account.history.notify();
      return {'call': status};
    } finally {
      busy = false;
    }
  }

  Future<void> received(api.FTMessage event) async {
    if (event is api.FTMessage_LetMeInRequest) {
      final req = event.field0;
      if (room == null || req.usage != 'obweb-$room' || guests.length >= 12)
        return;
      final key = uuid();
      guests[key] = req;
      _guestExpiry[key] = Timer(const Duration(minutes: 2), () {
        _guestExpiry.remove(key);
        if (guests.remove(key) != null) account.history.notify();
      });
    } else {
      final ringing = switch (event) {
        api.FTMessage_Ring(:final guid) => guid,
        api.FTMessage_AddMembers(:final guid, ring: true) => guid,
        api.FTMessage_JoinEvent(:final guid, ring: true) => guid,
        _ => null
      };
      if (room == null && ringing != null) {
        final sessions =
            await api.ftSessions(facetime: account.messaging!.ftClient);
        final match = sessions.where((x) => x.groupId == ringing).firstOrNull;
        if (room != null || match == null) return;
        final others = match.members
            .where((m) => !account.handles.contains(m.handle))
            .toList();
        if (others.length == 1) {
          contact = account.history.callContact(others.single.handle);
        }
        room = ringing;
        name = others
            .map((m) =>
                m.nickname ??
                m.handle.replaceFirst(RegExp('^(mailto:|tel:)'), ''))
            .join(', ');
        phase = 'incoming';
        ringTimeout(ringing);
      } else if (event is api.FTMessage_JoinEvent && event.guid == room) {
        if (phase != 'incoming') {
          timeout?.cancel();
          connectedAt ??= DateTime.now().millisecondsSinceEpoch;
          phase = 'connected';
        }
      } else if ((event is api.FTMessage_Decline &&
              event.guid == room &&
              phase == 'ringing') ||
          (event is api.FTMessage_RespondedElsewhere &&
              event.guid == room &&
              phase == 'incoming')) {
        clear();
      } else if (event is api.FTMessage_LeaveEvent && event.guid == room) {
        final all = await api.ftSessions(facetime: account.messaging!.ftClient);
        final s = all.where((x) => x.groupId == event.guid).firstOrNull;
        if (room == event.guid &&
            (s == null || !s.participants.values.any((p) => p.active != null)))
          clear();
      } else {
        return;
      }
    }
    account.history.notify();
  }
}
