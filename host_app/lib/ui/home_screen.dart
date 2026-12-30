import 'package:material_ui/material_ui.dart';

import 'help_screen.dart';
import 'log_screen.dart';
import 'room_screen.dart';
import 'services.dart';
import 'storage_screen.dart';
import 'theme.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.services});
  final AppServices services;

  void _open(BuildContext context, Widget screen) =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: sun,
      body: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      NoiseBars(height: (box.maxHeight * 0.38).clamp(120, 320)),
                      const SizedBox(height: 28),
                      Text('Cacophony', style: text.displaySmall),
                      const SizedBox(height: 10),
                      Text(
                        'Start a room on this phone. Everyone else joins by scanning a code. '
                        'They don’t need the app or the internet, just the same Wi-Fi.',
                        style: text.bodyLarge,
                      ),
                      const SizedBox(height: 28),
                      FilledButton(
                        onPressed: () => showModalBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          useSafeArea: true,
                          builder: (_) => _CreateRoom(services: services),
                        ),
                        child: const Text('Create a room'),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        alignment: WrapAlignment.center,
                        children: [
                          TextButton(
                            onPressed: () => _open(context, const HelpScreen()),
                            child: const Text('Help'),
                          ),
                          TextButton(
                            onPressed: () => _open(context, StorageScreen(services: services)),
                            child: const Text('Saved data'),
                          ),
                          TextButton(
                            onPressed: () => _open(context, LogScreen(log: services.log)),
                            child: const Text('Log'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CreateRoom extends StatefulWidget {
  const _CreateRoom({required this.services});
  final AppServices services;

  @override
  State<_CreateRoom> createState() => _CreateRoomState();
}

class _CreateRoomState extends State<_CreateRoom> {
  final _name = TextEditingController();
  bool _approval = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _create() {
    final session = widget.services.createSession()
      ..start(title: _name.text, requireApproval: _approval);
    Navigator.pushReplacement(
      context,
      MaterialPageRoute<void>(
        builder: (_) => RoomScreen(services: widget.services, session: session),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(24, 0, 24, 24 + MediaQuery.viewInsetsOf(context).bottom),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('New room', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        TextField(
          controller: _name,
          maxLength: 40,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Room name (optional)', counterText: ''),
          onSubmitted: (_) => _create(),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Approve each person'),
          subtitle: const Text('You let people in one by one. You can change this later.'),
          value: _approval,
          onChanged: (v) => setState(() => _approval = v),
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: _create, child: const Text('Open the room')),
      ],
    ),
  );
}
