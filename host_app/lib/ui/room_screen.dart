import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/activity.dart';
import '../core/bundle.dart';
import '../core/session.dart';
import 'invite_card.dart';
import 'log_screen.dart';
import 'people.dart';
import 'services.dart';
import 'system.dart';
import 'theme.dart';

class RoomScreen extends StatefulWidget {
  const RoomScreen({super.key, required this.services, required this.session});
  final AppServices services;
  final SessionController session;

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen> {
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<void> _changes;
  DateTime? _hiddenAt;
  bool _wasInterrupted = false;
  LanAccess _lanAccess = LanAccess.allowed;

  SessionController get s => widget.session;

  @override
  void initState() {
    super.initState();
    _changes = s.changes.listen((_) {
      if (mounted) setState(() {});
    });
    _keepAwake(true);
    unawaited(_checkLanAccess(ask: true));
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _hiddenAt = DateTime.now();
        s.log.warn('app.backgrounded');
      },
      onShow: () {
        unawaited(_checkLanAccess());
        final away = _hiddenAt;
        _hiddenAt = null;
        if (away == null) return;
        if (DateTime.now().difference(away) > const Duration(seconds: 8)) {
          setState(() => _wasInterrupted = true);
        }
        _keepAwake(true);
        unawaited(s.recoverAfterInterruption());
      },
    );
  }

  Future<void> _checkLanAccess({bool ask = false}) async {
    final system = widget.services.system;
    var access = await system.lanAccess();
    if (ask && access != LanAccess.allowed) access = await system.requestLanAccess();
    if (!mounted || access == _lanAccess) return;
    s.log.warn('network.permission', {'access': access.name});
    setState(() => _lanAccess = access);
  }

  Future<void> _allowLanAccess() => _lanAccess == LanAccess.blocked
      ? widget.services.system.openSettings()
      : _checkLanAccess(ask: true);

  Future<void> _keepAwake(bool on) async {
    try {
      await WakelockPlus.toggle(enable: on);
    } catch (_) {
      s.log.warn('wakelock.unavailable');
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_changes.cancel());
    unawaited(_keepAwake(false));
    unawaited(s.end());
    super.dispose();
  }

  void _try(void Function() action) {
    try {
      action();
    } on SessionException catch (e) {
      notify(context, e.message);
    }
  }

  Future<void> _endRoom() async {
    final ok = await confirm(
      context,
      title: 'End this room?',
      body: 'Everyone is disconnected and the code stops working.',
      action: 'End room',
    );
    if (ok && mounted) Navigator.pop(context);
  }

  Future<void> _endActivity() async {
    final a = s.activity;
    if (a == null) return;
    final ok =
        a.phase == ActivityPhase.preparing ||
        a.completed ||
        a.failure != null ||
        await confirm(
          context,
          title: 'End ${a.module.manifest.name}?',
          body: 'Everyone goes back to the lobby. Progress in this activity is lost.',
          action: 'End activity',
        );
    if (ok) s.endActivity();
  }

  void _showPeople() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => PeopleSheet(session: s),
  );

  @override
  Widget build(BuildContext context) {
    final a = s.activity;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) a == null ? _endRoom() : _endActivity();
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(
            a?.module.manifest.name ?? (s.title.isEmpty ? 'Your room' : s.title),
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            Badge(
              isLabelVisible: s.pending.isNotEmpty,
              label: Text('${s.pending.length}'),
              backgroundColor: stop,
              offset: const Offset(-4, 4),
              child: TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: ink),
                onPressed: _showPeople,
                icon: const Icon(Icons.group),
                label: Text('${s.connectedCount}', semanticsLabel: '${s.connectedCount} connected'),
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Room menu',
              onSelected: (v) => switch (v) {
                'log' => Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => LogScreen(log: s.log)),
                ),
                _ => _endRoom(),
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'log', child: Text('Log')),
                PopupMenuItem(value: 'end', child: Text('End room')),
              ],
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              ..._notices(a),
              Expanded(child: a == null ? _lobby() : _activityView(a)),
              if (a != null) _activityBar(a),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _notices(Activity? a) => [
    if (s.networkProblem != null && a != null) _Notice(text: s.networkProblem!),
    if (_lanAccess != LanAccess.allowed && a != null)
      _Notice(
        text: 'This phone is stopping people from connecting.',
        action: 'Allow',
        onAction: _allowLanAccess,
      ),
    if (s.endpointChanged)
      _Notice(
        text:
            'The network changed, so there is a new code. People who can’t reconnect need to scan '
            'it. Remove their old entry first if their name is taken.',
        action: 'OK',
        onAction: s.dismissEndpointChanged,
      ),
    if (_wasInterrupted)
      _Notice(
        text: 'Hosting stops while you’re in another app or the screen is locked. '
            'People reconnect by themselves now that you’re back.',
        action: 'OK',
        onAction: () => setState(() => _wasInterrupted = false),
      ),
    if (a != null && s.pending.isNotEmpty)
      _Notice(
        text: s.pending.length == 1
            ? '${s.pending.first.name} wants to join.'
            : '${s.pending.length} people want to join.',
        action: 'Review',
        onAction: _showPeople,
      ),
  ];

  // ───────────────────────────── Lobby ─────────────────────────────

  Widget _lobby() {
    final text = Theme.of(context).textTheme;
    final activities = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text('Activities', style: text.headlineSmall)),
            TextButton(onPressed: _chooseModules, child: const Text('Choose')),
          ],
        ),
        for (final m in widget.services.bundle.modules)
          if (s.isModuleEnabled(m.manifest.id)) _moduleTile(m),
        for (final bad in widget.services.bundle.invalid)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '${bad.label} can’t be used: ${bad.reason}',
              style: const TextStyle(color: stop),
            ),
          ),
      ],
    );
    final people = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // First, because on a small phone the code fills the screen.
        if (s.pending.isNotEmpty) ...[PendingList(session: s), const SizedBox(height: 24)],
        if (_lanAccess == LanAccess.allowed)
          InviteCard(session: s)
        else ...[
          Text('People can’t join yet', style: text.headlineSmall),
          const SizedBox(height: 8),
          Text(
            _lanAccess == LanAccess.blocked
                ? 'This phone is stopping them from connecting. In its settings for Cacophony, '
                      'open Permissions, then Nearby devices, and choose Allow.'
                : 'This phone needs your permission before other devices can connect to it. '
                      'Cacophony uses it only to let people into your room.',
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _allowLanAccess,
            child: Text(_lanAccess == LanAccess.blocked ? 'Open settings' : 'Allow'),
          ),
        ],
      ],
    );
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 760
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final side in [people, activities])
                  Expanded(
                    child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: side),
                  ),
              ],
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
              children: [people, const SizedBox(height: 28), activities],
            ),
    );
  }

  Widget _moduleTile(InstalledModule m) {
    final f = m.manifest;
    final limits = f.minParticipants == f.maxParticipants
        ? '${f.minParticipants} people'
        : '${f.minParticipants} to ${f.maxParticipants} people';
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        color: well,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _try(() => s.launch(f.id)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(child: Text(f.icon, style: const TextStyle(fontSize: 32))),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(f.name, style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(f.description),
                      const SizedBox(height: 6),
                      Text(
                        f.supportsLateJoin ? limits : '$limits. No late arrivals',
                        style: const TextStyle(color: muted, fontSize: 14),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _chooseModules() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        children: [
          Text('Activities for this room', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          for (final m in widget.services.bundle.modules)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(m.manifest.name),
              value: s.isModuleEnabled(m.manifest.id),
              onChanged: (v) => refresh(() => s.setModuleEnabled(m.manifest.id, v)),
            ),
        ],
      ),
    ),
  );

  // ──────────────────────────── Activity ───────────────────────────

  Widget _activityView(Activity a) => Stack(
    children: [
      // Keyed by launch: survives everything except a new launch.
      Positioned.fill(
        key: ValueKey(a.instanceId),
        child: widget.services.buildHostView(s, s.hostViewUrl!),
      ),
      if (a.failure != null)
        Positioned.fill(
          child: ColoredBox(
            color: Colors.white,
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      a.failure!,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Everyone is still in the room. Start it again from the beginning, '
                      'or go back to the lobby.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    FilledButton(onPressed: s.restartActivity, child: const Text('Start again')),
                  ],
                ),
              ),
            ),
          ),
        ),
    ],
  );

  Widget _activityBar(Activity a) {
    final preparing = a.phase == ActivityPhase.preparing;
    final blocker = preparing ? s.startBlocker : null;
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: line, width: 2)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (blocker != null && a.failure == null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(blocker, style: const TextStyle(color: muted)),
              ),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _endActivity,
                    child: Text(preparing || a.failure != null || a.completed ? 'Back to lobby' : 'End'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: preparing
                      ? FilledButton(
                          onPressed: blocker == null ? () => _try(s.startActivity) : null,
                          child: const Text('Start'),
                        )
                      : FilledButton(
                          onPressed: a.failure != null ? null : () => s.setPaused(!a.pausedByHost),
                          child: Text(a.pausedByHost ? 'Resume' : 'Pause'),
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.action, this.onAction});
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: ColoredBox(
      color: ink,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 8, 6),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(text, style: const TextStyle(color: Colors.white)),
              ),
            ),
            if (action != null)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: sun),
                onPressed: onAction,
                child: Text(action!),
              ),
          ],
        ),
      ),
    ),
  );
}
