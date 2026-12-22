/// Genel Bakış (owner 2026-12-22): says so when the POS cannot send to the
/// cloud, how much is waiting, and offers the one safe next step. Shows
/// nothing while all is well.
library;

import 'package:flutter/material.dart';

import 'incremental_sync_runtime.dart';
import 'incremental_sync_status.dart' show syncDiagnostic;
import 'ledger_ui.dart';

/// What is wrong in the owner's words; null = nothing to say. A short network
/// break fixes itself, so it is reported only after five minutes.
({String title, String text})? syncProblem({required bool active, required bool stopped,
    required int pending, String? lastError, String? lastSuccessAt, DateTime? now}) {
  if (!active) return null;
  final waiting = pending > 0 ? '$pending kayıt bekliyor' : 'Bekleyen kayıt yok';
  const safe = 'Siparişler ve ödemeler bu bilgisayarda güvende; telefonlar yeni bilgiyi görmez.';
  if (stopped) return (title: 'Bulut eşitlemesi durdu', text: '$waiting. $safe');
  if (lastError == null) return null;
  final last = DateTime.tryParse(lastSuccessAt ?? '');
  final minutes = last == null ? null : (now ?? DateTime.now()).toUtc().difference(last.toUtc()).inMinutes;
  if (minutes != null && minutes < 5) return null;
  final since = minutes == null ? '' : minutes < 60 ? ' Son gönderim $minutes dakika önce.'
      : minutes < 2880 ? ' Son gönderim ${minutes ~/ 60} saat önce.' : ' Son gönderim ${minutes ~/ 1440} gün önce.';
  return (title: syncDiagnostic(lastError) == 'network_error' ? 'İnternet yok, buluta gönderilemiyor'
      : 'Buluta gönderilemiyor', text: '$waiting.$since $safe Kendiliğinden tekrar denenir.');
}

class SyncAlert extends StatelessWidget {
  const SyncAlert({super.key, this.runtime, this.startupFailed = false, required this.onDetails});
  final IncrementalSyncRuntime? runtime;
  final bool startupFailed;
  final VoidCallback onDetails;

  Widget _box(({String title, String text}) p, {VoidCallback? retry, String retryLabel = 'Şimdi Dene'}) => Padding(
    key: const ValueKey('sync-alert'),
    padding: const EdgeInsets.only(bottom: 14),
    child: Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
      decoration: const BoxDecoration(color: Colors.white,
        border: Border(left: BorderSide(color: Ledger.debit, width: 4), top: BorderSide(color: Ledger.rule),
          right: BorderSide(color: Ledger.rule), bottom: BorderSide(color: Ledger.rule))),
      child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16, runSpacing: 10, children: [
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.title, style: Ledger.title(18).copyWith(color: Ledger.debit)),
              const SizedBox(height: 4),
              Text(p.text, style: Ledger.small),
            ])),
          Wrap(spacing: 8, children: [
            TextButton(key: const ValueKey('sync-alert-details'), onPressed: onDetails, child: const Text('Ayrıntı')),
            if (retry != null) FilledButton(key: const ValueKey('sync-alert-retry'), onPressed: retry, child: Text(retryLabel)),
          ]),
        ])));

  @override
  Widget build(BuildContext context) {
    final r = runtime;
    if (r == null) {
      return !startupFailed ? const SizedBox.shrink() : _box((title: 'Bulut eşitlemesi başlatılamadı',
        text: 'Kayıtlar bu bilgisayarda güvende. Programı kapatıp açın; sürerse Ayrıntı’ya bakın.'));
    }
    return ListenableBuilder(listenable: r, builder: (context, _) {
      try {
        final s = r.status;
        final p = syncProblem(active: r.active, stopped: s.stopped, pending: s.pending,
          lastError: s.lastError, lastSuccessAt: s.lastSuccessAt);
        if (p == null) return const SizedBox.shrink();
        // A stopped queue may only continue through the checked reconcile.
        final retry = r.busy ? null : s.stopped ? (r.canReconcile ? r.reconcileAndRetry : null) : r.tick;
        return _box(r.runtimeError == null ? p : (title: p.title, text: '${p.text} ${r.runtimeError}'),
          retry: retry, retryLabel: s.stopped ? 'Doğrula ve Yeniden Dene' : 'Şimdi Dene');
      } catch (_) {
        return const SizedBox.shrink();
      }
    });
  }
}
