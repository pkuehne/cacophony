import 'package:material_ui/material_ui.dart';

const ink = Color(0xFF17140F);
const sun = Color(0xFFFFC52E);
const well = Color(0xFFF1F0EC);
const line = Color(0xFFD6D3CA);
const muted = Color(0xFF625C52);
const stop = Color(0xFFB02A15);

ThemeData partyTheme() {
  const scheme = ColorScheme.light(
    primary: ink,
    onPrimary: Colors.white,
    secondary: sun,
    onSecondary: ink,
    surface: Colors.white,
    onSurface: ink,
    onSurfaceVariant: muted,
    error: stop,
    outline: line,
    outlineVariant: line,
  );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  const buttonText = TextStyle(fontSize: 17, fontWeight: FontWeight.w700);
  final base = ThemeData(colorScheme: scheme, scaffoldBackgroundColor: Colors.white);
  return base.copyWith(
    textTheme: base.textTheme
        .copyWith(
          displaySmall: const TextStyle(
            fontSize: 44,
            height: 1.02,
            fontWeight: FontWeight.w800,
            letterSpacing: -1.4,
          ),
          headlineSmall: const TextStyle(
            fontSize: 26,
            height: 1.15,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
          ),
          titleMedium: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          bodyLarge: const TextStyle(fontSize: 17, height: 1.4),
          bodyMedium: const TextStyle(fontSize: 16, height: 1.4),
        )
        .apply(bodyColor: ink, displayColor: ink),
    appBarTheme: const AppBarTheme(
      backgroundColor: sun,
      foregroundColor: ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(color: ink, fontSize: 21, fontWeight: FontWeight.w800, letterSpacing: -0.3),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(64, 54), shape: shape, textStyle: buttonText),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 54),
        shape: shape,
        textStyle: buttonText,
        side: const BorderSide(color: ink, width: 2),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48), textStyle: buttonText),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: line, width: 2),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: line, width: 2),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: ink, width: 2),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: ink),
  );
}

/// The noise-level bars used across the app, web client and icon.
class NoiseBars extends StatelessWidget {
  const NoiseBars({super.key, required this.height});
  final double height;

  static const _levels = [0.34, 0.72, 0.48, 1.0, 0.58, 0.84, 0.26];

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, l) in _levels.indexed) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(
              child: Container(
                height: height * l,
                decoration: const BoxDecoration(
                  color: ink,
                  borderRadius: BorderRadius.vertical(bottom: Radius.circular(99)),
                ),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

void notify(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));
