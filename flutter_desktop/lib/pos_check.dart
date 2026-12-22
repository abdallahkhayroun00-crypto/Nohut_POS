/// "Her Şeyi Dene" (owner 2026-12-22): one button that tries the printer, the
/// sounds, the internet, Trendyol, the cloud, the backup and the phones, and
/// says in one line each what works and what to do.
library;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'notice.dart';

/// [ok] null = not set up here, nothing is wrong.
typedef CheckResult = ({bool? ok, String text});

class PosCheck {
  const PosCheck(this.id, this.label, this.icon, this.run, {this.open});
  final String id, label;
  final IconData icon;
  final Future<CheckResult> Function() run;
  /// Where this is repaired.
  final VoidCallback? open;
}

Future<void> showPosCheck(BuildContext context, List<PosCheck> checks) => showDialog<void>(
  context: context, builder: (_) => PosCheckDialog(checks: checks));

class PosCheckDialog extends StatefulWidget {
  const PosCheckDialog({super.key, required this.checks, this.limit = const Duration(seconds: 40)});
  final List<PosCheck> checks;
  final Duration limit;
  @override
  State<PosCheckDialog> createState() => _PosCheckDialogState();
}

class _PosCheckDialogState extends State<PosCheckDialog> {
  final _results = <String, CheckResult>{};
  String? _now;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    setState(_results.clear);
    for (final c in widget.checks) {
      if (!mounted) return;
      setState(() => _now = c.id);
      CheckResult r;
      try {
        // Own Future type: a check may be inferred narrower than the result.
        Future<CheckResult> run() async => await c.run();
        r = await run().timeout(widget.limit, onTimeout: () => (ok: false, text: 'Zamanında cevap gelmedi'));
      } on FormatException catch (e) {
        r = (ok: false, text: e.message);
      } catch (_) {
        r = (ok: false, text: 'Denenemedi');
      }
      if (!mounted) return;
      setState(() => _results[c.id] = r);
    }
    if (mounted) setState(() => _now = null);
  }

  @override
  Widget build(BuildContext context) {
    final running = _results.length < widget.checks.length;
    final wrong = _results.values.where((r) => r.ok == false).length;
    final tone = running ? NoticeTone.info : wrong == 0 ? NoticeTone.success : NoticeTone.warning;
    return AlertDialog(
      title: NoticeTitle(running ? 'Deneniyor…' : wrong == 0 ? 'Her şey çalışıyor' : '$wrong konu ilgi istiyor',
        tone: tone, kicker: 'HER ŞEYİ DENE', icon: Icons.fact_check_outlined),
      content: SizedBox(width: 560, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, c) in widget.checks.indexed) _line(c, _results[c.id], i < widget.checks.length - 1),
        ]))),
      actions: [
        TextButton(key: const ValueKey('pos-check-again'), onPressed: running ? null : _run,
          child: const Text('Tekrar Dene')),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Kapat')),
      ],
    );
  }

  Widget _line(PosCheck c, CheckResult? r, bool rule) => LedgerLine(
    key: ValueKey('pos-check-${c.id}'), label: c.label, rule: rule,
    note: r?.text ?? (_now == c.id ? 'Deneniyor…' : 'Sırada'),
    leading: r == null
        ? (_now == c.id ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4))
            : Icon(c.icon, size: 20, color: Ledger.muted))
        : Icon(r.ok == null ? Icons.remove_circle_outline : r.ok! ? Icons.check_circle : Icons.error,
            size: 20, color: r.ok == null ? Ledger.muted : r.ok! ? NohutBrand.success : NohutBrand.danger),
    trailing: r?.ok == false && c.open != null
        ? TextButton(onPressed: () { Navigator.pop(context); c.open!(); }, child: const Text('Aç')) : null);
}
