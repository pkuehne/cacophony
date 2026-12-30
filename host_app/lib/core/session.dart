import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:meta/meta.dart';

import 'activity.dart';
import 'bundle.dart';
import 'host_server.dart';
import 'ids.dart';
import 'json_socket.dart';
import 'lan_server.dart';
import 'log.dart';
import 'names.dart';
import 'network.dart';
import 'protocol.dart';
import 'storage.dart';

enum RoomPhase { stopped, starting, lobby, active, ended }

class Participant {
  Participant(this.id, this.name, this.credential, this.joinKey);
  final String id;
  String name;
  final String credential;

  /// Random value from the joining tab. Lets it repeat a join whose answer was
  /// lost; it is as secret as the credential and only lives as long.
  final String? joinKey;
  JsonSocket? socket;
  bool get connected => socket != null;

  Map<String, Object?> toRoster() => {'id': id, 'name': name, 'connected': connected};
}

class PendingJoin {
  PendingJoin(this.id, this.name, this.joinKey, this.socket);
  final String id;
  final String name;
  final String? joinKey;
  final JsonSocket socket;
}

/// Thrown by administrative operations with a message fit for the host.
class SessionException implements Exception {
  SessionException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Authoritative owner of one room: membership, credentials, roles, activity
/// lifecycle and message routing.
///
/// Administrative methods are plain Dart calls made by the native UI. No
/// network message can reach them.
class SessionController {
  SessionController({
    required this.bundle,
    required this.storage,
    required this.log,
    this.limits = const Limits(),
    this.findAddresses = findLanAddresses,
    this.preferredPort = 8787,
    this.networkPoll = const Duration(seconds: 3),
    this.devFrameAncestors = const [],
  });

  final WebBundle bundle;
  final PlatformStorage storage;
  final PartyLog log;
  final Limits limits;
  final Future<List<LanAddress>> Function() findAddresses;
  final int preferredPort;
  final Duration networkPoll;

  /// Origins allowed to frame served pages. Only the development harness sets it.
  final List<String> devFrameAncestors;

  final _changes = StreamController<void>.broadcast();
  Stream<void> get changes => _changes.stream;

  final String sessionId = randomToken();
  String title = '';
  RoomPhase phase = RoomPhase.stopped;
  bool requireApproval = false;
  bool locked = false;
  late int maxParticipants = limits.maxParticipants;
  String _invite = randomToken();

  final _participants = <String, Participant>{};
  final _pending = <String, PendingJoin>{};
  final _revoked = <String>{};
  final _disabledModules = <String>{};

  Activity? _activity;
  Activity? get activity => _activity;

  LanServer? _lan;
  HostServer? _host;
  LanAddress? address;
  List<LanAddress> availableAddresses = const [];

  /// Actionable description of the current network problem, if any.
  String? networkProblem;

  /// Set when the join address changed after people had joined.
  bool endpointChanged = false;
  Timer? _networkTimer;
  Timer? _healthTimer;
  bool _checkingNetwork = false;

  List<Participant> get participants => List.unmodifiable(_participants.values);
  List<PendingJoin> get pending => List.unmodifiable(_pending.values);
  int get connectedCount => _participants.values.where((p) => p.connected).length;

  String? get lanOrigin => _lan?.origin;

  /// The invitation. The secret sits in the fragment, so browsers never put it
  /// in a request line.
  String? get joinUrl => _lan == null ? null : '${_lan!.origin}/#i=$_invite';

  Uri? get hostViewUrl {
    final a = _activity, h = _host;
    if (a == null || h == null) return null;
    return Uri.parse('${h.origin}/h/${a.hostToken}/${a.module.manifest.hostEntry}');
  }

  String? get hostOrigin => _host?.origin;

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  // ───────────────────────────── Room lifecycle ─────────────────────────────

  Future<void> start({String title = '', bool requireApproval = false}) async {
    if (phase != RoomPhase.stopped) throw SessionException('This room was already started.');
    phase = RoomPhase.starting;
    this.title = title.trim();
    this.requireApproval = requireApproval;
    _changed();
    _host = await HostServer.bind(this);
    await checkNetwork();
    phase = RoomPhase.lobby;
    _networkTimer = Timer.periodic(networkPoll, (_) => checkNetwork());
    final shortest = limits.idleTimeout < limits.hostUnresponsiveAfter
        ? limits.idleTimeout
        : limits.hostUnresponsiveAfter;
    _healthTimer = Timer.periodic(shortest ~/ 3, (_) => _checkHealth());
    log.info('session.started', {'lan': address?.toString()});
    _changed();
  }

  Future<void> end() async {
    if (phase == RoomPhase.ended) return;
    phase = RoomPhase.ended;
    _networkTimer?.cancel();
    _healthTimer?.cancel();
    _stopActivity();
    _invite = randomToken();
    final goodbyes = <Future<void>>[
      for (final p in _pending.values.toList()) _deny(p.socket, 'ended'),
    ];
    _pending.clear();
    for (final p in _participants.values.toList()) {
      final s = p.socket;
      p.socket = null;
      if (s != null) goodbyes.add(_deny(s, 'ended'));
    }
    _participants.clear();
    _changed();
    // Let the goodbyes leave the device, but never wait long for a dead phone.
    await Future.wait(goodbyes).timeout(const Duration(milliseconds: 500), onTimeout: () => []);
    await _lan?.close();
    await _host?.close();
    _lan = null;
    _host = null;
    log.info('session.ended');
    _changed();
    await _changes.close();
  }

  // ──────────────────────────────── Network ─────────────────────────────────

  /// Re-evaluates interfaces and (re)binds the LAN listener when needed.
  Future<void> checkNetwork() async {
    if (_checkingNetwork || phase == RoomPhase.ended) return;
    _checkingNetwork = true;
    try {
      List<LanAddress> found;
      try {
        found = await findAddresses();
      } catch (e) {
        log.warn('network.scan_failed', {'error': e.runtimeType});
        found = const [];
      }
      final listChanged = found.join() != availableAddresses.join();
      availableAddresses = found;
      if (address != null && found.contains(address) && _lan != null) {
        if (listChanged) _changed();
        return;
      }
      if (_lan != null) await _unbind();
      if (found.isEmpty) {
        const message =
            'No Wi-Fi or hotspot connection. Connect this device to Wi-Fi, or turn on its '
            'hotspot, and the join code will appear.';
        if (networkProblem != message) {
          networkProblem = message;
          log.warn('network.unavailable');
          _changed();
        }
        return;
      }
      await _bind(found.first);
    } finally {
      _checkingNetwork = false;
    }
  }

  Future<void> useAddress(LanAddress a) async {
    if (a == address || _checkingNetwork) return;
    _checkingNetwork = true;
    try {
      await _unbind();
      await _bind(a);
    } finally {
      _checkingNetwork = false;
    }
  }

  /// After the app returns to the foreground the OS may have silently closed
  /// our listeners. Probes them and rebinds the ones that no longer answer.
  Future<void> recoverAfterInterruption() async {
    if (phase == RoomPhase.ended) return;
    final host = _host;
    if (host != null && !await host.isAlive()) {
      log.warn('host.rebind');
      await host.close();
      _host = await HostServer.bind(this, port: host.port);
    }
    final lan = _lan;
    if (lan != null && !await lan.isAlive()) {
      log.warn('lan.rebind');
      await _unbind(keepAddress: true);
    }
    await checkNetwork();
    _changed();
  }

  /// Simulates the OS closing sockets while the app was suspended.
  @visibleForTesting
  Future<void> debugCloseListeners() async {
    await _lan?.close();
    await _host?.close();
  }

  String? _lastOrigin;

  Future<void> _bind(LanAddress a) async {
    if (phase == RoomPhase.ended) return;
    try {
      _lan = await LanServer.bind(this, a.ip, preferredPort);
    } catch (e) {
      networkProblem = 'Could not start hosting on ${a.ip}. Reconnect to Wi-Fi and try again.';
      log.error('lan.bind_failed', {'error': e});
      _changed();
      return;
    }
    address = a;
    networkProblem = null;
    if (_lastOrigin != null && _lastOrigin != _lan!.origin && _participants.isNotEmpty) {
      endpointChanged = true;
    }
    _lastOrigin = _lan!.origin;
    log.info('lan.listening', {'address': a, 'port': _lan!.port});
    _changed();
  }

  Future<void> _unbind({bool keepAddress = false}) async {
    final lan = _lan;
    _lan = null;
    if (!keepAddress) address = null;
    log.warn('lan.stopped');
    for (final p in _participants.values) {
      p.socket?.kill();
    }
    for (final p in _pending.values.toList()) {
      p.socket.kill();
    }
    await lan?.close();
    _changed();
  }

  void dismissEndpointChanged() {
    endpointChanged = false;
    _changed();
  }

  void _checkHealth() {
    for (final p in _participants.values) {
      final s = p.socket;
      if (s != null && s.lastSeen.elapsed > limits.idleTimeout) s.kill();
    }
    for (final p in _pending.values.toList()) {
      if (p.socket.lastSeen.elapsed > limits.idleTimeout) p.socket.kill();
    }
    final a = _activity, h = a?.hostSocket;
    if (a != null && h != null) {
      if (h.lastSeen.elapsed > limits.hostUnresponsiveAfter) {
        log.error('host_module.unresponsive', {'module': a.module.manifest.id});
        h.kill();
      } else {
        h.send(envelope('host.ping', const {}));
      }
    }
  }

  // ──────────────────────────── Host administration ─────────────────────────

  void approve(String pendingId) {
    final p = _pending[pendingId];
    if (p == null) return;
    if (_participants.length >= maxParticipants) {
      throw SessionException('The room is full. Raise the limit or remove someone first.');
    }
    _pending.remove(pendingId);
    _admit(p.socket, p.name, p.joinKey);
  }

  void reject(String pendingId) {
    final p = _pending.remove(pendingId);
    if (p == null) return;
    log.info('join.rejected');
    _deny(p.socket, 'rejected');
    _changed();
  }

  void rename(String participantId, String newName) {
    final p = _participants[participantId];
    if (p == null) return;
    final name = cleanName(newName);
    if (name == null) {
      throw SessionException('Names need 1 to $maxNameLength characters.');
    }
    if (isReservedName(name) || _nameTaken(name, except: participantId)) {
      throw SessionException('Someone is already called $name.');
    }
    p.name = name;
    p.socket?.send(_env('session.renamed', {'name': name}));
    _rosterEvent('rename', p);
    _changed();
  }

  void remove(String participantId) {
    final p = _participants.remove(participantId);
    if (p == null) return;
    _revoked.add(p.credential);
    final s = p.socket;
    p.socket = null;
    if (s != null) _deny(s, 'removed');
    _rosterEvent('remove', p);
    _activity?.forget(p.id);
    log.info('participant.removed', {'id': p.id});
    _changed();
  }

  void setLocked(bool value) {
    locked = value;
    _changed();
  }

  void setRequireApproval(bool value) {
    requireApproval = value;
    _changed();
  }

  void setMaxParticipants(int value) {
    maxParticipants = value.clamp(1, limits.maxParticipants);
    _changed();
  }

  void rotateInvite() {
    _invite = randomToken();
    log.info('invite.rotated');
    _changed();
  }

  bool isModuleEnabled(String id) => !_disabledModules.contains(id);

  void setModuleEnabled(String id, bool enabled) {
    enabled ? _disabledModules.remove(id) : _disabledModules.add(id);
    _changed();
  }

  // ─────────────────────────── Joining & participants ───────────────────────

  bool _nameTaken(String name, {String? except}) {
    final k = nameKey(name);
    return _participants.values.any((p) => p.id != except && nameKey(p.name) == k) ||
        _pending.values.any((p) => nameKey(p.name) == k);
  }

  Map<String, Object?> _env(String type, Map<String, Object?> payload, {String? instanceId}) =>
      envelope(type, payload, sessionId: sessionId, instanceId: instanceId);

  Future<void> _deny(JsonSocket s, String code) {
    s.send(_env('session.denied', {'code': code}));
    return s.close();
  }

  /// Entry point for a freshly upgraded LAN socket.
  void acceptParticipantSocket(JsonSocket socket) {
    Participant? me;
    PendingJoin? waiting;
    final authTimer = Timer(limits.authTimeout, () {
      if (me == null && waiting == null) socket.kill();
    });

    socket.listen(
      (msg) {
        if (phase == RoomPhase.ended) return;
        // Admission may have happened natively since the last message.
        if (waiting != null) {
          for (final p in _participants.values) {
            if (identical(p.socket, socket)) {
              me = p;
              waiting = null;
            }
          }
        }
        if (msg.type == 'client.ping') {
          socket.send(envelope('server.pong', const {}));
          return;
        }
        final current = me;
        if (current == null) {
          if (waiting != null) return;
          switch (msg.type) {
            case 'client.join':
              final result = _join(socket, msg.payload);
              me = result.$1;
              waiting = result.$2;
            case 'client.resume':
              me = _resume(socket, msg.payload);
            default:
              socket.sendError('unauthorized', 'Join the room first.');
          }
          return;
        }
        // Replaced or removed sockets have no authority, even before they close.
        if (!identical(current.socket, socket)) return;
        switch (msg.type) {
          case 'module.action':
            _participantAction(current, msg);
          case 'client.leave':
            remove(current.id);
          default:
            socket.sendError('unknown_type', 'Unknown message type.');
        }
      },
      () {
        authTimer.cancel();
        final w = _pending.values.where((p) => identical(p.socket, socket)).firstOrNull;
        if (w != null) _pending.remove(w.id);
        final p = _participants.values.where((p) => identical(p.socket, socket)).firstOrNull;
        if (p != null) {
          p.socket = null;
          _rosterEvent('disconnect', p);
        }
        _changed();
      },
    );
  }

  (Participant?, PendingJoin?) _join(JsonSocket socket, Map<String, Object?> payload) {
    final invite = payload['invite'];
    if (invite is! String || !secretEquals(invite, _invite)) {
      _deny(socket, 'bad_invite');
      return (null, null);
    }
    final rawKey = shortString(payload['joinKey']);
    final joinKey = rawKey != null && rawKey.length >= 20 ? rawKey : null;
    if (joinKey != null) {
      for (final p in _participants.values) {
        if (p.joinKey != null && secretEquals(p.joinKey!, joinKey)) {
          return (_reattach(p, socket, credential: p.credential), null);
        }
      }
      for (final p in _pending.values.toList()) {
        if (p.joinKey == joinKey) p.socket.kill();
      }
    }
    if (locked) {
      _deny(socket, 'locked');
      return (null, null);
    }
    // Name problems leave the socket open so the person can correct them.
    final name = cleanName(payload['name']);
    if (name == null) {
      socket.sendError('invalid_name', 'Enter a name of 1 to $maxNameLength characters.');
      return (null, null);
    }
    if (isReservedName(name) || _nameTaken(name)) {
      socket.sendError('name_taken', 'Someone here is already called $name. Try another name.');
      return (null, null);
    }
    if (_participants.length >= maxParticipants || _pending.length >= limits.maxPending) {
      _deny(socket, 'full');
      return (null, null);
    }
    if (requireApproval) {
      final p = PendingJoin(randomToken(9), name, joinKey, socket);
      _pending[p.id] = p;
      socket.send(_env('session.pending', {'name': name}));
      log.info('join.pending');
      _changed();
      return (null, p);
    }
    return (_admit(socket, name, joinKey), null);
  }

  Participant _admit(JsonSocket socket, String name, String? joinKey) {
    final p = Participant(randomToken(9), name, randomToken(32), joinKey)..socket = socket;
    _participants[p.id] = p;
    log.info('participant.admitted', {'id': p.id});
    _welcome(p, credential: p.credential);
    final a = _activity;
    if (a != null && a.phase != ActivityPhase.preparing) _tryLateJoin(a, p);
    _syncParticipant(p);
    _changed();
    return p;
  }

  Participant? _resume(JsonSocket socket, Map<String, Object?> payload) {
    final credential = payload['credential'];
    if (credential is! String) {
      _deny(socket, 'bad_credential');
      return null;
    }
    final p = _participants.values
        .where((p) => secretEquals(p.credential, credential))
        .firstOrNull;
    if (p == null) {
      _deny(socket, _revoked.contains(credential) ? 'removed' : 'bad_credential');
      return null;
    }
    return _reattach(p, socket);
  }

  Participant _reattach(Participant p, JsonSocket socket, {String? credential}) {
    final old = p.socket;
    p.socket = socket;
    if (old != null) _deny(old, 'replaced');
    _welcome(p, credential: credential);
    _syncParticipant(p);
    _rosterEvent('reconnect', p);
    log.info('participant.resumed', {'id': p.id});
    _changed();
    return p;
  }

  void _welcome(Participant p, {String? credential}) => p.socket?.send(
    _env('session.admitted', {
      'participantId': p.id,
      'name': p.name,
      'title': title,
      'credential': ?credential,
    }),
  );

  /// Tells [p] where it belongs right now, with only the state it may see.
  void _syncParticipant(Participant p) {
    final s = p.socket;
    if (s == null) return;
    final a = _activity;
    if (a == null || a.phase == ActivityPhase.preparing) {
      s.send(_env('session.lobby', const {}));
      return;
    }
    if (!a.eligible.contains(p.id)) {
      s.send(_env('session.lobby', {'waitingFor': a.module.manifest.name}));
      return;
    }
    final m = a.module.manifest;
    s.send(
      _env('activity.start', {
        'module': m.toPublicJson(),
        'url': '/m/${a.assetTokenFor(p.id)}/${m.participantEntry}',
        'phase': a.phase.name,
        'shared': a.shared?.toJson(),
        'private': a.private[p.id]?.toJson(),
      }, instanceId: a.instanceId),
    );
  }

  // ───────────────────────────── Activity control ───────────────────────────

  /// Creates a new instance of [moduleId] and prepares its host view. Any
  /// current activity ends first.
  void launch(String moduleId) {
    if (phase != RoomPhase.lobby && phase != RoomPhase.active) {
      throw SessionException('Start a room first.');
    }
    final m = bundle.module(moduleId);
    if (m == null || !isModuleEnabled(moduleId)) {
      throw SessionException('That activity is not available.');
    }
    _stopActivity();
    _activity = Activity(m);
    phase = RoomPhase.active;
    log.info('activity.preparing', {'module': moduleId});
    _changed();
  }

  /// Why the activity cannot start yet, or null when it can.
  String? get startBlocker {
    final a = _activity;
    if (a == null) return 'Choose an activity first.';
    if (a.phase != ActivityPhase.preparing) return 'Already started.';
    if (a.hostSocket == null) return 'Loading the activity…';
    if (!a.ready) return a.notReadyReason ?? 'Finish setting up the activity.';
    final m = a.module.manifest;
    final have = connectedCount + (m.supportsHostParticipation ? 1 : 0);
    if (have < m.minParticipants) {
      final need = m.minParticipants - have;
      return 'Waiting for $need more ${need == 1 ? 'person' : 'people'} to join.';
    }
    return null;
  }

  void startActivity() {
    final blocker = startBlocker;
    if (blocker != null) throw SessionException(blocker);
    final a = _activity!;
    a.phase = ActivityPhase.running;
    final ordered = [
      ..._participants.values.where((p) => p.connected),
      ..._participants.values.where((p) => !p.connected),
    ];
    a.eligible.addAll(ordered.take(a.module.manifest.maxParticipants).map((p) => p.id));
    _toHost(a, 'host.lifecycle', {'phase': 'running', 'roster': _roster(a)});
    _participants.values.forEach(_syncParticipant);
    log.info('activity.running', {
      'module': a.module.manifest.id,
      'participants': a.eligible.length,
    });
    _changed();
  }

  void setPaused(bool paused) {
    final a = _activity;
    if (a == null || a.phase == ActivityPhase.preparing) return;
    a.pausedByHost = paused;
    _applyPause(a);
  }

  void _applyPause(Activity a) {
    if (a.phase != ActivityPhase.running && a.phase != ActivityPhase.paused) return;
    final next = a.pausedByHost || a.failure != null
        ? ActivityPhase.paused
        : ActivityPhase.running;
    if (a.phase != next) {
      a.phase = next;
      _toHost(a, 'host.lifecycle', {'phase': next.name});
      _toEligible(a, _env('activity.phase', {'phase': next.name}, instanceId: a.instanceId));
      log.info('activity.${next.name}');
    }
    _changed();
  }

  /// Relaunches the current module from scratch. State is not restored.
  void restartActivity() {
    final a = _activity;
    if (a != null) launch(a.module.manifest.id);
  }

  /// Ends the activity. Works even when the module's own UI is unresponsive.
  void endActivity() {
    _stopActivity();
    if (phase == RoomPhase.active) phase = RoomPhase.lobby;
    _changed();
  }

  void _stopActivity() {
    final a = _activity;
    if (a == null) return;
    final wasLive = a.phase != ActivityPhase.preparing;
    a.phase = ActivityPhase.ended;
    _activity = null;
    final h = a.hostSocket;
    a.hostSocket = null;
    h?.send(_hostEnv(a, 'host.lifecycle', {'phase': 'ended'}));
    h?.close();
    a.assetTokens.clear();
    if (wasLive) {
      for (final p in _participants.values) {
        p.socket?.send(_env('activity.end', const {}, instanceId: a.instanceId));
      }
    }
    log.info('activity.ended', {'module': a.module.manifest.id});
  }

  void _tryLateJoin(Activity a, Participant p) {
    final m = a.module.manifest;
    if (!m.supportsLateJoin || a.eligible.length >= m.maxParticipants) return;
    a.eligible.add(p.id);
    _rosterEvent('join', p);
  }

  // ───────────────────────── Participant ⇄ host module ──────────────────────

  List<Map<String, Object?>> _roster(Activity a) => [
    for (final p in _participants.values)
      if (a.phase == ActivityPhase.preparing || a.eligible.contains(p.id)) p.toRoster(),
  ];

  void _rosterEvent(String event, Participant p) {
    final a = _activity;
    if (a == null || !a.eligible.contains(p.id)) return;
    _toHost(a, 'host.participant', {'event': event, 'participant': p.toRoster()});
  }

  Map<String, Object?> _hostEnv(Activity a, String type, Map<String, Object?> payload) =>
      _env(type, payload, instanceId: a.instanceId);

  void _toHost(Activity a, String type, Map<String, Object?> payload) =>
      a.hostSocket?.send(_hostEnv(a, type, payload));

  void _toEligible(Activity a, Map<String, Object?> message) {
    final text = jsonEncode(message);
    for (final id in a.eligible) {
      _participants[id]?.socket?.sendEncoded(text);
    }
  }

  void _participantAction(Participant p, Inbound msg) {
    final requestId = shortString(msg.payload['requestId']);
    final type = shortString(msg.payload['type']);
    if (requestId == null || type == null) {
      p.socket?.sendError('bad_message', 'Actions need a type and a requestId.');
      return;
    }
    void nack(String code) => p.socket?.send(
      _env('module.ack', {
        'requestId': requestId,
        'ok': false,
        'error': code,
      }, instanceId: msg.instanceId),
    );
    final a = _activity;
    if (msg.sessionId != sessionId || a == null || msg.instanceId != a.instanceId) {
      return nack('stale_activity');
    }
    if (!a.eligible.contains(p.id)) return nack('not_eligible');

    final seen = a.requests[p.id] ??= LinkedHashMap();
    if (seen.containsKey(requestId)) {
      // A retry after a reconnect. Repeat the answer; never the action.
      final ack = seen[requestId];
      if (ack != null) p.socket?.send(_env('module.ack', ack, instanceId: a.instanceId));
      return;
    }
    if (a.phase != ActivityPhase.running || a.hostSocket == null) return nack('paused');

    seen[requestId] = null;
    while (seen.length > limits.dedupeWindow) {
      seen.remove(seen.keys.first);
    }
    final actionId = randomToken(9);
    a.inFlight[actionId] = (participantId: p.id, requestId: requestId);
    _toHost(a, 'host.action', {
      'actionId': actionId,
      'participant': {'id': p.id, 'name': p.name},
      'type': type,
      'payload': msg.payload['payload'],
    });
  }

  /// Entry point for a loopback socket already matched to [a] by its token.
  void acceptHostSocket(Activity a, JsonSocket socket) {
    var greeted = false;
    socket.listen(
      (msg) {
        if (!identical(_activity, a)) return;
        if (!greeted) {
          final pageId = shortString(msg.payload['pageId']);
          if (msg.type != 'host.hello' || pageId == null) {
            socket.close();
            return;
          }
          if (a.pageId != null && a.pageId != pageId && a.phase != ActivityPhase.preparing) {
            // The page was reloaded mid-activity: its state is gone.
            socket.send(_hostEnv(a, 'host.refused', {'code': 'state_lost'}));
            socket.close();
            _hostFailed(a, 'The activity reloaded and lost its progress.');
            return;
          }
          greeted = true;
          final resumed = a.pageId == pageId;
          a.pageId = pageId;
          final old = a.hostSocket;
          a.hostSocket = socket;
          old?.kill();
          a.failure = null;
          if (!resumed) a.ready = false;
          _applyPause(a);
          final m = a.module.manifest;
          _toHost(a, 'host.init', {
            'module': m.toPublicJson(),
            'roomTitle': title,
            'phase': a.phase.name,
            'roster': _roster(a),
            'hostParticipation': m.supportsHostParticipation,
            'maxParticipants': m.maxParticipants,
            'storage': {
              'persistent': m.persistentStorage,
              'schemaVersion': m.storageSchemaVersion,
            },
          });
          log.info('host_module.connected', {'resumed': resumed});
          _changed();
          return;
        }
        _hostMessage(a, socket, msg);
      },
      () {
        if (!identical(a.hostSocket, socket)) return;
        a.hostSocket = null;
        _hostFailed(a, 'The activity stopped responding.');
      },
    );
  }

  /// Called by the native UI when the WebView reports a crash or load failure.
  void reportHostViewFailure(String reason) {
    final a = _activity;
    if (a == null) return;
    a.hostSocket?.kill();
    _hostFailed(a, reason);
  }

  void _hostFailed(Activity a, String reason) {
    if (!identical(_activity, a)) return;
    a.failure = reason;
    a.ready = false;
    log.error('host_module.failed', {'module': a.module.manifest.id, 'reason': reason});
    // The outcome of in-flight actions is unknown; say so rather than hang.
    for (final id in a.inFlight.keys.toList()) {
      _ackAction(a, id, ok: false, error: 'unavailable');
    }
    _applyPause(a);
    _changed();
  }

  void _ackAction(Activity a, String actionId, {required bool ok, Object? result, String? error}) {
    final target = a.inFlight.remove(actionId);
    if (target == null) return;
    final ack = {
      'requestId': target.requestId,
      'ok': ok,
      'result': ?result,
      'error': ?error,
    };
    a.requests[target.participantId]?[target.requestId] = ack;
    _participants[target.participantId]?.socket?.send(
      _env('module.ack', ack, instanceId: a.instanceId),
    );
  }

  void _hostMessage(Activity a, JsonSocket socket, Inbound msg) {
    final p = msg.payload;

    Participant? target() {
      final id = p['participantId'];
      return id is String && a.eligible.contains(id) ? _participants[id] : null;
    }

    switch (msg.type) {
      case 'host.pong':
        break;
      case 'host.ready':
        a.ready = p['ready'] == true;
        a.notReadyReason = shortString(p['reason'], 120);
        _changed();
      case 'host.complete':
        a.completed = p['complete'] != false;
        _changed();
      case 'host.ack':
        final id = p['actionId'];
        if (id is String) {
          _ackAction(
            a,
            id,
            ok: p['ok'] == true,
            result: p['result'],
            error: shortString(p['error'], 200),
          );
        }
      case 'host.sendTo':
        final type = shortString(p['type']);
        if (type != null) {
          target()?.socket?.send(
            _env('module.message', {
              'type': type,
              'payload': p['payload'],
            }, instanceId: a.instanceId),
          );
        }
      case 'host.broadcast':
        final type = shortString(p['type']);
        if (type != null) {
          _toEligible(
            a,
            _env('module.message', {
              'type': type,
              'payload': p['payload'],
            }, instanceId: a.instanceId),
          );
        }
      case 'host.publishShared':
        if (!_snapshotFits(socket, p['state'])) return;
        final s = a.shared = a.nextSnapshot(p['state']);
        if (a.phase == ActivityPhase.preparing) return;
        _toEligible(
          a,
          _env('module.state', {'scope': 'shared', ...s.toJson()}, instanceId: a.instanceId),
        );
      case 'host.publishPrivate':
        final t = target();
        if (t == null || !_snapshotFits(socket, p['state'])) return;
        final s = a.private[t.id] = a.nextSnapshot(p['state']);
        t.socket?.send(
          _env('module.state', {'scope': 'private', ...s.toJson()}, instanceId: a.instanceId),
        );
      case 'host.expose':
        final id = p['assetId'];
        if (id is String) {
          p['exposed'] == false ? a.exposedAssets.remove(id) : a.exposedAssets.add(id);
        }
      case 'host.storage':
        unawaited(_hostStorage(a, socket, p));
      default:
        socket.sendError('unknown_type', 'Unknown message type ${msg.type}.');
    }
  }

  bool _snapshotFits(JsonSocket socket, Object? state) {
    if (jsonEncode(state).length <= limits.maxSnapshotBytes) return true;
    socket.sendError('too_large', 'A state snapshot is larger than the platform allows.');
    return false;
  }

  /// Storage of the module that owns [a]. The namespace comes from the
  /// connection; a module cannot name another one.
  ModuleStorage storageFor(Activity a) {
    final m = a.module.manifest;
    if (!m.persistentStorage) {
      throw StorageException('not_declared', 'The manifest does not declare persistent storage.');
    }
    return storage.forModule(m.id, schemaVersion: m.storageSchemaVersion);
  }

  Future<void> _hostStorage(Activity a, JsonSocket socket, Map<String, Object?> p) async {
    final callId = shortString(p['callId']);
    if (callId == null) return;
    Map<String, Object?> reply;
    try {
      final s = storageFor(a);
      final prefix = p['prefix'];
      final Object? value = switch (p['op']) {
        'list' => await s.list(prefix is String ? prefix : ''),
        'get' => await s.get(p['key']),
        'put' => await s.put(p['key'], p['value']).then((_) => true),
        'delete' => await s.delete(p['key']),
        'deleteAsset' => await s.deleteAsset(p['key']),
        'usage' => await s.usage().then(
          (u) => {'bytes': u.bytes, 'maxBytes': storage.quota.maxTotalBytes},
        ),
        _ => throw StorageException('bad_op', 'Unknown storage operation.'),
      };
      reply = {'callId': callId, 'ok': true, 'value': value};
    } on StorageException catch (e) {
      log.warn('storage.failed', {'code': e.code});
      reply = {'callId': callId, 'ok': false, 'code': e.code, 'message': e.message};
    }
    socket.send(_hostEnv(a, 'host.storageResult', reply));
  }
}
