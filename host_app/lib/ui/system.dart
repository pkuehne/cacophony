import 'dart:io';

import 'package:flutter/services.dart';

enum LanAccess {
  allowed,

  /// Refused, but the person can be asked again.
  refused,

  /// Refused for good: only the phone's settings can change it.
  blocked,
}

/// What the app needs from the phone itself. See MainActivity.kt.
class PhoneSystem {
  const PhoneSystem();
  static const _channel = MethodChannel('cacophony/system');

  /// Android 17 and later silently drop every connection from guests until the
  /// person allows access to nearby devices. Nothing in the app fails.
  Future<LanAccess> lanAccess() => _access('lanAccess');

  Future<LanAccess> requestLanAccess() => _access('requestLanAccess');

  Future<LanAccess> _access(String method) async {
    if (!Platform.isAndroid) return LanAccess.allowed;
    return LanAccess.values.byName((await _channel.invokeMethod<String>(method))!);
  }

  Future<void> openSettings() => _channel.invokeMethod<void>('openSettings');

  Future<void> pageLoaded() async {
    if (Platform.isAndroid) await _channel.invokeMethod<void>('pageLoaded');
  }
}
