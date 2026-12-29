import 'package:material_ui/material_ui.dart';

class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  static const _topics = [
    (
      'Someone’s phone can’t open the page',
      'Check they’re on the same Wi-Fi as this phone, not on mobile data. Turning mobile data off '
          'for a moment often helps, because some phones avoid Wi-Fi that has no internet.',
    ),
    (
      'Everyone is on the same Wi-Fi and it still doesn’t work',
      'Guest, hotel and office networks often stop phones from talking to each other. Turn on this '
          'phone’s hotspot in its settings, ask everyone to connect to that, then come back here. '
          'The code updates by itself.',
    ),
    (
      'Android asks about nearby devices',
      'Choose Allow. Otherwise Android stops everyone from reaching this phone, and their browsers '
          'say the connection timed out. To change it later, open this phone’s settings for '
          'Cacophony, then Permissions, then Nearby devices.',
    ),
    (
      'Keep this app open',
      'The room runs on this phone. If you switch apps or lock the screen, people are disconnected. '
          'They reconnect by themselves when you return.',
    ),
    (
      'Someone’s name is already taken',
      'Names stay reserved for people who lost their connection. Open the people list and remove '
          'the old entry.',
    ),
    (
      'How private is it?',
      'Nothing leaves your local network and there are no accounts. The connection isn’t encrypted, '
          'though, so someone technical on the same Wi-Fi could read it. Don’t use it for anything '
          'sensitive.',
    ),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Help')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
      children: [
        for (final (title, body) in _topics) ...[
          Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          const SizedBox(height: 4),
          Text(body),
          const SizedBox(height: 24),
        ],
      ],
    ),
  );
}
