import 'dart:collection';

import 'bundle.dart';
import 'ids.dart';
import 'json_socket.dart';

enum ActivityPhase { preparing, running, paused, ended }

class Snapshot {
  Snapshot(this.revision, this.state);
  final int revision;
  final Object? state;
  Map<String, Object?> toJson() => {'revision': revision, 'state': state};
}

/// One launch of a module. Everything here is discarded when it ends.
class Activity {
  Activity(this.module);

  final InstalledModule module;
  final String instanceId = randomToken();

  /// Capability in the loopback URL. Only the host WebView learns it.
  final String hostToken = randomToken(24);

  ActivityPhase phase = ActivityPhase.preparing;

  /// Module has signalled that its configuration is complete.
  bool ready = false;
  String? notReadyReason;

  /// Module has signalled that it is finished. The host still decides.
  bool completed = false;

  /// Paused by the host, as opposed to by a failure.
  bool pausedByHost = false;

  /// Set when the module runtime is unreachable.
  String? failure;

  JsonSocket? hostSocket;

  /// Identifies the loaded page. A different page has lost the module's state.
  String? pageId;

  /// Participants taking part. Others wait in the lobby.
  final eligible = <String>{};

  /// Capability in each participant's asset URL → participant id.
  final assetTokens = <String, String>{};

  int _revision = 0;
  Snapshot? shared;
  final private = <String, Snapshot>{};
  final exposedAssets = <String>{};

  /// participant id → request id → acknowledgement (null while in flight).
  final requests = <String, LinkedHashMap<String, Map<String, Object?>?>>{};

  /// Dispatched actions awaiting the module: action id → (participant, request).
  final inFlight = <String, ({String participantId, String requestId})>{};

  Snapshot nextSnapshot(Object? state) => Snapshot(++_revision, state);

  String assetTokenFor(String participantId) {
    for (final e in assetTokens.entries) {
      if (e.value == participantId) return e.key;
    }
    final t = randomToken(24);
    assetTokens[t] = participantId;
    return t;
  }

  void forget(String participantId) {
    eligible.remove(participantId);
    assetTokens.removeWhere((_, id) => id == participantId);
    private.remove(participantId);
    requests.remove(participantId);
    inFlight.removeWhere((_, v) => v.participantId == participantId);
  }
}
