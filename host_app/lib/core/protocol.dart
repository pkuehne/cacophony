/// Wire protocol constants. See docs/PROTOCOL.md.
library;

import 'ids.dart';

const protocolVersion = 1;
const sdkVersion = 1;

/// Tunable limits. Defaults suit a 30-person room.
class Limits {
  const Limits({
    this.maxParticipants = 30,
    this.maxPending = 20,
    this.maxSockets = 80,
    this.maxClientMessageBytes = 32 * 1024,
    this.maxHostMessageBytes = 1024 * 1024,
    this.maxSnapshotBytes = 256 * 1024,
    this.maxQueuedBytes = 2 * 1024 * 1024,
    this.maxQueuedMessages = 512,
    this.messagesPerSecond = 30,
    this.messageBurst = 60,
    this.authTimeout = const Duration(seconds: 10),
    this.idleTimeout = const Duration(seconds: 20),
    this.hostUnresponsiveAfter = const Duration(seconds: 15),
    this.dedupeWindow = 256,
  });

  final int maxParticipants;
  final int maxPending;
  final int maxSockets;
  final int maxClientMessageBytes;
  final int maxHostMessageBytes;
  final int maxSnapshotBytes;
  final int maxQueuedBytes;
  final int maxQueuedMessages;
  final int messagesPerSecond;
  final int messageBurst;
  final Duration authTimeout;
  final Duration idleTimeout;
  final Duration hostUnresponsiveAfter;
  final int dedupeWindow;
}

Map<String, Object?> envelope(
  String type,
  Map<String, Object?> payload, {
  String? sessionId,
  String? instanceId,
}) => {
  'protocolVersion': protocolVersion,
  'sessionId': ?sessionId,
  'activityInstanceId': ?instanceId,
  'type': type,
  'messageId': randomToken(9),
  'payload': payload,
};

/// A structurally valid inbound envelope.
class Inbound {
  Inbound._(this.type, this.payload, this.sessionId, this.instanceId);
  final String type;
  final Map<String, Object?> payload;
  final String? sessionId;
  final String? instanceId;

  static final _typePattern = RegExp(r'^[a-z]+\.[A-Za-z]+(\.[A-Za-z]+)?$');

  /// Returns null when [data] does not match the envelope schema.
  static Inbound? parse(Object? data) {
    if (data is! Map<String, Object?>) return null;
    if (data['protocolVersion'] != protocolVersion) return null;
    final type = data['type'];
    final payload = data['payload'] ?? const <String, Object?>{};
    final sid = data['sessionId'];
    final iid = data['activityInstanceId'];
    if (type is! String || type.length > 48 || !_typePattern.hasMatch(type)) return null;
    if (payload is! Map<String, Object?>) return null;
    if (sid is! String? || iid is! String?) return null;
    return Inbound._(type, payload, sid, iid);
  }
}

/// A short, non-empty string or null. Used for ids and type names in payloads.
String? shortString(Object? v, [int max = 64]) =>
    v is String && v.isNotEmpty && v.length <= max ? v : null;
