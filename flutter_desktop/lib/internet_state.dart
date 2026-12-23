/// Is there internet, and what waits because of it (owner 2026-12-22). A
/// short connection to well-known hosts, nothing is sent.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'brand.dart';
import 'incremental_sync_runtime.dart';
import 'notice.dart';

class InternetState extends ChangeNotifier {
  InternetState({Future<bool> Function()? probe, this.every = const Duration(seconds: 30)})
      : _probe = probe ?? reachInternet;
  final Future<bool> Function() _probe;
  final Duration every;
  /// null until the first answer.
  bool? online;
  DateTime? changedAt;
  Timer? _timer;
  bool _closed = false;
  Future<bool>? _running;

  void start() {
    _timer ??= Timer.periodic(every, (_) => unawaited(check()));
    unawaited(check());
  }

  Future<bool> check() => _running ??= _check().whenComplete(() => _running = null);

  Future<bool> _check() async {
    bool ok;
    try { ok = await _probe(); } catch (_) { ok = false; }
    // One lost packet is not an outage.
    if (!ok && online == true && !_closed) {
      await Future<void>.delayed(const Duration(seconds: 2));
      try { ok = await _probe(); } catch (_) { ok = false; }
    }
    if (!_closed && ok != online) {
      online = ok;
      changedAt = DateTime.now();
      notifyListeners();
    }
    return ok;
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    super.dispose();
  }
}

Future<bool> reachInternet() async {
  for (final host in const ['api.tgoapis.com', 'www.google.com', 'one.one.one.one']) {
    try {
      (await Socket.connect(host, 443, timeout: const Duration(seconds: 4))).destroy();
      return true;
    } catch (_) {
      // Next host.
    }
  }
  return false;
}

/// "İnternet var" / "İnternet yok · 4 kayıt bekliyor" in the top bar.
class InternetChip extends StatelessWidget {
  const InternetChip({super.key, required this.internet, this.runtime, required this.onDetails});
  final InternetState internet;
  final IncrementalSyncRuntime? runtime;
  final VoidCallback onDetails;

  int get _pending {
    try { return runtime?.active == true ? runtime!.status.pending : 0; } catch (_) { return 0; }
  }

  Future<void> _show(BuildContext context) async {
    final waiting = _pending, off = internet.online == false, at = internet.changedAt;
    String two(int n) => '$n'.padLeft(2, '0');
    final details = await askNotice(context, off ? 'İnternet yok' : 'İnternet var', [
      if (at != null) '${off ? 'Kesildi' : 'Bağlandı'}: ${two(at.hour)}:${two(at.minute)}',
      'Buluta gidecek: ${waiting == 0 ? 'Bekleyen yok' : '$waiting kayıt'}',
      if (off) 'Masa, Gel-Al, ödeme ve fişler internetsiz de çalışır. Trendyol siparişleri ve telefonlar internet gelince güncellenir.'
      else 'Yeni kayıtlar kendiliğinden gönderilir.',
    ].join('\n'), tone: off ? NoticeTone.danger : NoticeTone.success, confirm: 'Bulut Ayrıntısı', cancel: 'Kapat');
    if (details) onDetails();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([internet, ?runtime]), builder: (context, _) {
      final online = internet.online;
      if (online == null) return const SizedBox.shrink();
      final waiting = _pending;
      final (ink, wash, icon, text) = !online
          ? (NohutBrand.danger, NohutBrand.dangerSoft, Icons.cloud_off_outlined,
              waiting == 0 ? 'İnternet yok' : 'İnternet yok · $waiting kayıt bekliyor')
          : (NohutBrand.success, NohutBrand.successSoft, Icons.language,
              waiting == 0 ? 'İnternet var' : '$waiting kayıt gönderiliyor');
      return Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: ActionChip(
        key: const ValueKey('internet-chip'), visualDensity: VisualDensity.compact,
        avatar: Icon(icon, size: 16, color: ink), label: Text(text),
        labelStyle: TextStyle(fontFamily: NohutBrand.bodyFont, fontSize: 12, fontWeight: FontWeight.w800, color: ink),
        backgroundColor: wash, side: BorderSide(color: ink.withValues(alpha: .35)),
        tooltip: online ? 'Bağlantı durumu' : 'İnternet kesildi',
        onPressed: () => _show(context)));
    });
}
