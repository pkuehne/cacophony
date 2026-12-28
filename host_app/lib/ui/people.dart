import 'package:material_ui/material_ui.dart';

import '../core/names.dart';
import '../core/session.dart';
import 'invite_card.dart';
import 'theme.dart';

void _guard(BuildContext context, void Function() action) {
  try {
    action();
  } on SessionException catch (e) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(e.message),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
      ),
    );
  }
}

/// People asking to join.
class PendingList extends StatelessWidget {
  const PendingList({super.key, required this.session});
  final SessionController session;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Text('Waiting to join', style: Theme.of(context).textTheme.headlineSmall),
          ),
          if (session.pending.length > 1)
            TextButton(
              onPressed: () => _guard(context, () {
                for (final p in session.pending) {
                  session.approve(p.id);
                }
              }),
              child: const Text('Let all in'),
            ),
        ],
      ),
      for (final p in session.pending)
        Padding(
          key: ValueKey(p.id),
          padding: const EdgeInsets.only(top: 8),
          // Wraps when the name, large text or a narrow screen needs the room.
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Text(p.name, style: Theme.of(context).textTheme.titleMedium),
              Wrap(
                spacing: 4,
                children: [
                  TextButton(onPressed: () => session.reject(p.id), child: const Text('Refuse')),
                  FilledButton(
                    onPressed: () => _guard(context, () => session.approve(p.id)),
                    child: const Text('Let in'),
                  ),
                ],
              ),
            ],
          ),
        ),
    ],
  );
}

/// Native administration, shown over whatever is happening in the room. The
/// activity underneath stays mounted and running.
class PeopleSheet extends StatelessWidget {
  const PeopleSheet({super.key, required this.session});
  final SessionController session;

  Future<void> _rename(BuildContext context, Participant p) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(current: p.name),
    );
    if (name != null && context.mounted) _guard(context, () => session.rename(p.id, name));
  }

  Future<void> _remove(BuildContext context, Participant p) async {
    final ok = await confirm(
      context,
      title: 'Remove ${p.name}?',
      body: 'They can ask to join again. To keep them out, lock the room or make a new code.',
      action: 'Remove',
    );
    if (ok) session.remove(p.id);
  }

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: session.changes,
    builder: (context, _) {
      final s = session;
      final text = Theme.of(context).textTheme;
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (context, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
          children: [
            if (s.pending.isNotEmpty) ...[PendingList(session: s), const SizedBox(height: 24)],
            Text('People', style: text.headlineSmall),
            Text(
              '${s.connectedCount} connected, ${s.participants.length} of ${s.maxParticipants} places taken',
              style: const TextStyle(color: muted),
            ),
            if (s.participants.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Nobody has joined yet.'),
              ),
            for (final p in s.participants)
              ListTile(
                key: ValueKey(p.id),
                contentPadding: EdgeInsets.zero,
                title: Text(p.name, style: text.titleMedium),
                subtitle: Text(
                  p.connected ? 'Connected' : 'Disconnected',
                  style: TextStyle(color: p.connected ? muted : stop),
                ),
                trailing: PopupMenuButton<bool>(
                  tooltip: 'Options for ${p.name}',
                  onSelected: (rename) => rename ? _rename(context, p) : _remove(context, p),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: true, child: Text('Rename')),
                    PopupMenuItem(value: false, child: Text('Remove')),
                  ],
                ),
              ),
            const Divider(height: 32),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Lock the room'),
              subtitle: const Text('Nobody new can join. People already here can reconnect.'),
              value: s.locked,
              onChanged: s.setLocked,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Approve each person'),
              value: s.requireApproval,
              onChanged: s.setRequireApproval,
            ),
            Row(
              children: [
                const Expanded(child: Text('Places in the room')),
                IconButton(
                  tooltip: 'Fewer places',
                  onPressed: s.maxParticipants > 1
                      ? () => s.setMaxParticipants(s.maxParticipants - 1)
                      : null,
                  icon: const Icon(Icons.remove),
                ),
                Text('${s.maxParticipants}', style: text.titleMedium),
                IconButton(
                  tooltip: 'More places',
                  onPressed: s.maxParticipants < s.limits.maxParticipants
                      ? () => s.setMaxParticipants(s.maxParticipants + 1)
                      : null,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            const SizedBox(height: 24),
            InviteCard(session: s),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () async {
                final ok = await confirm(
                  context,
                  title: 'Make a new code?',
                  body: 'The current code stops working. People already in the room stay.',
                  action: 'New code',
                );
                if (ok) s.rotateInvite();
              },
              child: const Text('Make a new code'),
            ),
          ],
        ),
      );
    },
  );
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.current});
  final String current;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _text = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Rename ${widget.current}'),
    content: TextField(
      controller: _text,
      autofocus: true,
      maxLength: maxNameLength,
      onSubmitted: (v) => Navigator.pop(context, v),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(context, _text.text), child: const Text('Rename')),
    ],
  );
}
