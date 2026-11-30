import 'package:flutter/material.dart';

import 'brand.dart';

/// Remote launches must never construct ManagerDesktop, PosStore, LAN
/// server, printer, platform pollers or an authoritative sync agent.
/// Unknown remote-mode options fail closed rather than opening a till.
bool isRemoteWindowsLaunch(List<String> arguments) =>
    arguments.any((arg) => arg == '--remote' || arg.startsWith('--remote='));

/// Isolated entry point. Cloud sign-in is deliberately unavailable until
/// the remote client class and device-bound authentication are reviewed.
class RemoteWindowsApp extends StatelessWidget {
  const RemoteWindowsApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Nohut Falafel · Uzak Bilgisayar',
    theme: NohutBrand.theme(),
    home: Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.cloud_outlined, size: 56),
                const SizedBox(height: 16),
                Text('Uzak Bilgisayar', textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height: 12),
                const Text('İnternet üzerinden mevcut işletmenize bağlanın.',
                    textAlign: TextAlign.center),
                const SizedBox(height: 24),
                const Text('Bulut girişi henüz etkin değil.',
                    key: ValueKey('remote-unavailable'),
                    textAlign: TextAlign.center),
                const SizedBox(height: 8),
                const Text('Bu mod ana kasa oluşturmaz veya yerel verileri değiştirmez.',
                    textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
