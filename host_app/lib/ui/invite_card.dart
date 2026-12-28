import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/session.dart';
import 'help_screen.dart';
import 'theme.dart';

/// QR code, copyable address, and whatever is currently stopping people joining.
class InviteCard extends StatelessWidget {
  const InviteCard({super.key, required this.session});
  final SessionController session;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final text = Theme.of(context).textTheme;
    final url = s.joinUrl;
    if (url == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            s.networkProblem == null ? 'Opening the room…' : 'No network yet',
            style: text.headlineSmall,
          ),
          const SizedBox(height: 8),
          Text(s.networkProblem ?? ''),
        ],
      );
    }
    final hotspot = s.address?.isHotspot ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(s.locked ? 'The room is locked' : 'Scan to join', style: text.headlineSmall),
        const SizedBox(height: 4),
        Text(
          s.locked
              ? 'Unlock it from the people list to let someone new in.'
              : hotspot
              ? 'People need to connect to this phone’s hotspot first.'
              : 'People need to be on the same Wi-Fi as this phone.',
        ),
        const SizedBox(height: 16),
        Opacity(
          opacity: s.locked ? 0.25 : 1,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: AspectRatio(
                aspectRatio: 1,
                child: QrImageView(
                  data: url,
                  padding: EdgeInsets.zero,
                  semanticsLabel: 'QR code to join the room',
                  eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: ink),
                  dataModuleStyle: const QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: ink,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: url));
                if (context.mounted) notify(context, 'Link copied');
              },
              icon: const Icon(Icons.copy, size: 20),
              label: const Text('Copy link'),
            ),
            TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const HelpScreen()),
              ),
              child: const Text('Can’t join?'),
            ),
          ],
        ),
        if (s.availableAddresses.length > 1)
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            children: [
              for (final a in s.availableAddresses)
                ChoiceChip(
                  label: Text(a.isHotspot ? 'Hotspot ${a.ip}' : a.ip),
                  selected: a == s.address,
                  onSelected: (_) => s.useAddress(a),
                ),
            ],
          ),
      ],
    );
  }
}
