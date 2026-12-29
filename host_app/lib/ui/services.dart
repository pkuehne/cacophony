import 'package:flutter/widgets.dart';

import '../core/bundle.dart';
import '../core/log.dart';
import '../core/session.dart';
import '../core/storage.dart';
import 'host_view.dart';
import 'system.dart';

typedef HostViewBuilder = Widget Function(SessionController session, Uri url);

/// Everything the UI needs. Tests replace the pieces that need a real device.
class AppServices {
  AppServices({
    required this.bundle,
    required this.storage,
    required this.log,
    this.sessionFactory = _defaultSession,
    this.buildHostView = HostView.new,
    this.system = const PhoneSystem(),
  });

  final WebBundle bundle;
  final PlatformStorage storage;
  final PartyLog log;
  final HostViewBuilder buildHostView;
  final PhoneSystem system;
  final SessionController Function(AppServices) sessionFactory;

  SessionController createSession() => sessionFactory(this);

  static SessionController _defaultSession(AppServices s) =>
      SessionController(bundle: s.bundle, storage: s.storage, log: s.log);
}
