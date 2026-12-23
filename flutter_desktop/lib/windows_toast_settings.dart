import 'package:flutter/material.dart';

import 'ledger_ui.dart';
import 'nohut_ui.dart';
import 'notice.dart';
import 'windows_toasts.dart';

/// Ayarlar › Bildirimler: on/off, what Windows itself says, and a test.
class WindowsToastSettings extends StatefulWidget {
  const WindowsToastSettings({super.key, required this.toasts, required this.on, required this.change});
  final WindowsToasts toasts;
  final bool on;
  final ValueChanged<bool> change;
  @override
  State<WindowsToastSettings> createState() => _WindowsToastSettingsState();
}

class _WindowsToastSettingsState extends State<WindowsToastSettings> {
  String? status;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final s = await widget.toasts.status();
    if (mounted) setState(() => status = s);
  }

  Future<void> _test() async {
    final problem = await widget.toasts.show(title: 'Nohut Falafel · Deneme',
      body: 'Windows bildirimleri çalışıyor.\nYeni sipariş, rezervasyon, yorum ve uyarılar böyle görünür.',
      tag: 'test', silent: false);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(problem == null
      ? noticeBar('Deneme bildirimi Windows’a verildi. Görünmediyse “Rahatsız Etmeyin” açık olabilir.', tone: NoticeTone.info)
      : noticeBar('Windows bildirimi gösteremedi: $problem', tone: NoticeTone.danger));
    await _check();
  }

  @override
  Widget build(BuildContext context) {
    final blocked = switch (status) {
      'app' => 'Windows ayarlarında Nohut Falafel POS bildirimleri kapalı.',
      'user' => 'Windows’ta bütün bildirimler kapalı.',
      'policy' => 'Bu bilgisayarın yöneticisi bildirimleri kapatmış.',
      'unsupported' => 'Bu kurulum Windows bildirimlerini desteklemiyor.',
      _ => null,
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LedgerLine(label: 'Windows bildirimleri', note: 'Sipariş, rezervasyon, yorum, yazıcı, yedek, eşitleme ve yeni cihaz. Tıklayınca ilgili sayfa açılır.',
        rule: false, trailing: Switch.adaptive(key: const ValueKey('windows-toasts'), value: widget.on, onChanged: widget.change)),
      if (widget.on && blocked != null) ...[const SizedBox(height: 8), NohutNote(blocked)],
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        OutlinedButton.icon(key: const ValueKey('windows-toasts-test'), onPressed: widget.on ? _test : null,
          icon: const Icon(Icons.notifications_active_outlined, size: 18), label: const Text('Deneme Bildirimi')),
        TextButton.icon(onPressed: status == 'unsupported' ? null : widget.toasts.openWindowsSettings,
          icon: const Icon(Icons.open_in_new, size: 16), label: const Text('Windows Ayarını Aç')),
      ]),
    ]);
  }
}
