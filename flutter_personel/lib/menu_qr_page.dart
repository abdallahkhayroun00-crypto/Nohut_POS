/// The public QR menu, full screen, to show to a guest (owner 2026-12-22).
library;

import 'package:qr_flutter/qr_flutter.dart';

import 'tr.dart';
import 'desk.dart' show fullWindow, isDesk;
import 'profile_pages.dart' show copyText;
import 'style.dart';

const publicMenuUrl = 'https://nohutfalafel.github.io/qr-menu/';

Future<void> openMenuQr(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(settings: fullWindow, builder: (_) => const MenuQrPage()));

class MenuQrPage extends StatelessWidget {
  const MenuQrPage({super.key});
  // Always dark on white: phones read that best, in the dark theme too.
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: NohutStyle.green,
    appBar: AppBar(title: const Text('QR Menü'), backgroundColor: NohutStyle.green, foregroundColor: Colors.white, elevation: 0),
    body: SafeArea(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: ConstrainedBox(
      // Whole code in sight on a low computer window too.
      constraints: BoxConstraints(maxWidth: isDesk(context) ? (MediaQuery.sizeOf(context).height - 300).clamp(240, 420).toDouble() : 420),
      child: Container(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(28)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ClipOval(child: Image.asset('assets/nohut-logo.webp', width: 84, height: 84, fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const SizedBox(height: 84))),
          const SizedBox(height: 10),
          const Text('Menümüz', style: TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 28, color: NohutStyle.green)),
          const Text('Kameranızla okutun · Scan for the menu', textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: Color(0xff5B6B62))),
          const SizedBox(height: 14),
          AspectRatio(aspectRatio: 1, child: QrImageView(key: const ValueKey('menu-qr'), data: publicMenuUrl,
              backgroundColor: Colors.white, padding: const EdgeInsets.all(10),
              eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Color(0xff10251B)),
              dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Color(0xff10251B)))),
          const SizedBox(height: 8),
          TextButton.icon(key: const ValueKey('menu-qr-copy'),
              style: TextButton.styleFrom(foregroundColor: NohutStyle.green),
              onPressed: () => copyText(context, publicMenuUrl, 'Menü linki'),
              icon: const Icon(Icons.link), label: const Text('Linki kopyala')),
        ])))))));
}
