import 'package:material_ui/material_ui.dart';

import '../core/storage.dart';
import 'services.dart';
import 'theme.dart';

class StorageScreen extends StatefulWidget {
  const StorageScreen({super.key, required this.services});
  final AppServices services;

  @override
  State<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends State<StorageScreen> {
  late Future<Map<String, StorageUsage>> _usage = widget.services.storage.usage();

  static String _size(int bytes) => bytes < 1024
      ? '$bytes bytes'
      : bytes < 1024 * 1024
      ? '${(bytes / 1024).toStringAsFixed(1)} KB'
      : '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

  Future<void> _clear(String id, String name) async {
    final ok = await confirm(
      context,
      title: 'Delete everything $name saved?',
      body: 'This can’t be undone. Other activities keep their data.',
      action: 'Delete',
    );
    if (!ok) return;
    try {
      await widget.services.storage.forModule(id).clear();
    } on StorageException catch (e) {
      if (mounted) notify(context, e.message);
    }
    if (mounted) {
      setState(() {
        _usage = widget.services.storage.usage();
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Saved data')),
    body: FutureBuilder(
      future: _usage,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Saved data could not be read.'));
        }
        final usage = snapshot.data;
        if (usage == null) return const SizedBox();
        final max = widget.services.storage.quota.maxTotalBytes;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              usage.isEmpty
                  ? 'Nothing saved yet. Activities can keep things here, such as questions you want to reuse.'
                  : 'Everything here stays on this phone. Each activity can use up to ${_size(max)}.',
            ),
            const SizedBox(height: 12),
            for (final e in usage.entries)
              () {
                final name = widget.services.bundle.module(e.key)?.manifest.name ?? e.key;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(name, style: Theme.of(context).textTheme.titleMedium),
                  subtitle: Text('${_size(e.value.bytes)} used'),
                  trailing: TextButton(
                    onPressed: () => _clear(e.key, name),
                    child: const Text('Delete'),
                  ),
                );
              }(),
          ],
        );
      },
    ),
  );
}
