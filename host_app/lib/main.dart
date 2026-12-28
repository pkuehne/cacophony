import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core/bundle.dart';
import 'core/log.dart';
import 'core/storage.dart';
import 'ui/home_screen.dart';
import 'ui/services.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(CacophonyApp(services: loadServices()));
}

Future<AppServices> loadServices() async {
  final support = await getApplicationSupportDirectory();
  final bundle = await WebBundle.load((name) async {
    final data = await rootBundle.load('assets/bundle/$name');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  });
  return AppServices(
    bundle: bundle,
    storage: PlatformStorage(Directory(p.join(support.path, 'modules'))),
    log: PartyLog(),
  );
}

class CacophonyApp extends StatelessWidget {
  const CacophonyApp({super.key, required this.services});
  final Future<AppServices> services;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Cacophony',
    debugShowCheckedModeBanner: false,
    theme: partyTheme(),
    home: FutureBuilder(
      future: services,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Scaffold(
            body: Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text('Cacophony could not load its activities. Reinstall the app to fix this.'),
              ),
            ),
          );
        }
        final s = snapshot.data;
        return s == null ? const Scaffold(backgroundColor: sun) : HomeScreen(services: s);
      },
    ),
  );
}
