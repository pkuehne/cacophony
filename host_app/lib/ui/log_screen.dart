import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/log.dart';
import 'theme.dart';

/// Local troubleshooting log. Contains no names or secrets.
class LogScreen extends StatelessWidget {
  const LogScreen({super.key, required this.log});
  final PartyLog log;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Log'),
      actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: ink),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: log.entries.join('\n')));
            if (context.mounted) notify(context, 'Log copied');
          },
          child: const Text('Copy'),
        ),
      ],
    ),
    body: StreamBuilder(
      stream: log.changes,
      builder: (context, _) {
        final entries = log.entries.reversed.toList();
        if (entries.isEmpty) return const Center(child: Text('Nothing logged yet.'));
        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: entries.length,
          itemBuilder: (_, i) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Text(
              '${entries[i]}',
              style: TextStyle(
                fontSize: 13,
                fontFamily: 'monospace',
                color: entries[i].level == LogLevel.error ? stop : ink,
              ),
            ),
          ),
        );
      },
    ),
  );
}
