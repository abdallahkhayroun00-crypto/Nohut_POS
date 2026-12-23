import 'dart:io';

import 'package:flutter/material.dart';

import 'ledger_ui.dart';
import 'nohut_ui.dart';
import 'notice.dart';

typedef RegRun = Future<ProcessResult> Function(List<String> arguments);

/// "Open the POS when Windows opens": the Run entry of the signed-in Windows
/// user. The registry is the only truth, so nothing is stored in the POS.
class WindowsAutostart {
  WindowsAutostart({RegRun? run, String? executable})
    : _run = run ?? _reg, executable = executable ?? Platform.resolvedExecutable;

  static const _key = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  // Where Task Manager keeps "disabled" for the same entry.
  static const _approved =
    r'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run';
  static const _name = 'NohutFalafelPOS';
  static const argument = '--autostart';

  final RegRun _run;
  final String executable;

  static Future<ProcessResult> _reg(List<String> arguments) => Process.run(
    '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\reg.exe', arguments);

  Future<bool> enabled() async {
    final entry = await _run(['query', _key, '/v', _name]);
    if (entry.exitCode != 0 ||
        !'${entry.stdout}'.toLowerCase().contains('"${executable.toLowerCase()}"')) return false;
    final approved = await _run(['query', _approved, '/v', _name]);
    // First byte odd = switched off in Task Manager.
    final byte = RegExp(r'REG_BINARY\s+([0-9A-Fa-f]{2})').firstMatch('${approved.stdout}')?.group(1);
    return approved.exitCode != 0 || byte == null || int.parse(byte, radix: 16).isEven;
  }

  /// Returns what Windows really has afterwards.
  Future<bool> set(bool on) async {
    if (on) {
      await _run(['add', _key, '/v', _name, '/t', 'REG_SZ', '/d', '"$executable" $argument', '/f']);
      await _run(['delete', _approved, '/v', _name, '/f']);
    } else {
      await _run(['delete', _key, '/v', _name, '/f']);
    }
    return enabled();
  }
}

/// The switch in Ayarlar › Durum.
class WindowsAutostartSetting extends StatefulWidget {
  const WindowsAutostartSetting({super.key, required this.autostart});
  final WindowsAutostart autostart;
  @override
  State<WindowsAutostartSetting> createState() => _WindowsAutostartSettingState();
}

class _WindowsAutostartSettingState extends State<WindowsAutostartSetting> {
  bool? on;
  bool busy = false, failed = false;

  @override
  void initState() {
    super.initState();
    _do(() => widget.autostart.enabled());
  }

  Future<void> _do(Future<bool> Function() work, {bool? want}) async {
    busy = true;
    bool? now;
    try { now = await work(); } catch (_) { /* reg.exe is blocked */ }
    if (!mounted) return;
    setState(() {
      busy = false;
      failed = now == null || (want != null && now != want);
      on = now ?? on;
    });
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    LedgerLine(label: 'Windows açılınca POS’u aç', rule: false,
      note: 'Bilgisayar açılıp oturum başlayınca Nohut POS kendiliğinden açılır.',
      trailing: Switch.adaptive(key: const ValueKey('windows-autostart'), value: on ?? false,
        onChanged: on == null || busy ? null : (v) => setState(() { _do(() => widget.autostart.set(v), want: v); }))),
    if (failed) const NohutNote('Windows bu ayarı değiştirmeye izin vermedi.', tone: NoticeTone.danger),
  ]);
}
