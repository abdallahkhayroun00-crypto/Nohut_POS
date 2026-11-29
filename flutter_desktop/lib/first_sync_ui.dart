/// Windows-only "İlk Senkronizasyon" panel (Ayarlar › Bulut & Senkronizasyon).
/// One button, a progress bar and plain Turkish status. No login and no
/// approval step (owner decision 2026-11-29): the enrolled agent does the
/// work. Technical administration of sync stays on Windows only (§22.3).
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'brand.dart';
import 'first_sync.dart';
import 'pos_store.dart';
import 'sync_outbox.dart';
import 'sync_worker.dart';

/// Newest backup that finished and verified: its SHA-256 is what the cloud
/// requires at `begin`.
({String sha256, String createdAt})? latestVerifiedBackup(PosStore store) {
  for (final row in store.backupHistory()) {
    final status = '${row['status']}';
    final sha = '${row['sha256'] ?? ''}';
    if ((status == 'ok' || status == 'ok_mirror_failed') &&
        row['verified_at'] != null &&
        RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) {
      return (sha256: sha, createdAt: '${row['created_at']}');
    }
  }
  return null;
}

String firstSyncPhaseText(FirstSyncProgress p) => switch (p.phase) {
      FirstSyncPhase.none => 'Henüz başlamadı',
      FirstSyncPhase.beginning => 'Başlatılıyor…',
      FirstSyncPhase.uploading => 'Veriler yükleniyor (${p.stagedBatches}/${p.totalBatches})',
      FirstSyncPhase.verified => 'Yüklenen veriler doğrulandı',
      FirstSyncPhase.activating => 'Veriler uygulanıyor${p.remaining == null ? '' : ' · kalan ${p.remaining}'}',
      FirstSyncPhase.active => 'Tamamlandı · değişiklikler artık otomatik gönderilir',
      FirstSyncPhase.failed => 'Başarısız · hiçbir veri uygulanmadı',
      FirstSyncPhase.aborted => 'İptal edildi',
    };

String firstSyncErrorText(Object e) => switch (e) {
      FirstSyncException(code: 'database_not_normalized') => 'Veritabanı taşıması tamamlanmadan senkronizasyon başlatılamaz.',
      FirstSyncException(code: 'backup_fingerprint_required') => 'Önce doğrulanmış bir yedek gerekli.',
      FirstSyncException(code: 'authority_mismatch') => 'Bu bilgisayar için kurulan bulut kimliği uyuşmuyor.',
      FirstSyncException(code: 'begin_refused') => 'Bulut bu işlemi kabul etmedi (daha önce tamamlanmış olabilir).',
      SyncNetworkException() => 'İnternet bağlantısı kesildi. Bağlantı gelince “Devam Et” ile kaldığı yerden sürer.',
      _ => 'İşlem tamamlanamadı: $e',
    };

class FirstSyncPanel extends StatefulWidget {
  const FirstSyncPanel({super.key, required this.store, required this.runner});
  final PosStore store;

  /// Null while the cloud agent is not provisioned on this PC.
  final FirstSyncRunner? runner;
  @override
  State<FirstSyncPanel> createState() => _FirstSyncPanelState();
}

class _FirstSyncPanelState extends State<FirstSyncPanel> {
  bool busy = false;
  String? error;
  FirstSyncProgress? live;

  FirstSyncRunner? get runner => widget.runner;
  FirstSyncProgress get progress => live ?? runner?.progress() ?? const FirstSyncProgress(FirstSyncPhase.none);

  Future<void> _go() async {
    final r = runner;
    if (r == null || busy) return;
    final backup = latestVerifiedBackup(widget.store);
    final phase = r.phase;
    final resumable = {FirstSyncPhase.beginning, FirstSyncPhase.uploading, FirstSyncPhase.verified, FirstSyncPhase.activating}.contains(phase);
    if (!resumable && backup == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (resumable) {
        var p = await r.resume();
        if (p.phase == FirstSyncPhase.verified) p = await r.activate();
        live = p;
      } else {
        enableOutbox(widget.store.authDatabase);
        live = await r.run(backupSha256: backup!.sha256);
      }
    } catch (e) {
      error = firstSyncErrorText(e);
      live = r.progress();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _abort() async {
    final r = runner;
    if (r == null || busy) return;
    setState(() => busy = true);
    try {
      live = await r.abort();
      error = null;
    } catch (e) {
      error = firstSyncErrorText(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    // Re-render on the runner's progress callbacks while busy.
  }

  @override
  Widget build(BuildContext context) {
    final r = runner;
    final p = progress;
    final backup = latestVerifiedBackup(widget.store);
    final active = p.phase == FirstSyncPhase.active || (r?.isActive ?? false);
    final resumable = r != null && {FirstSyncPhase.beginning, FirstSyncPhase.uploading, FirstSyncPhase.verified, FirstSyncPhase.activating}.contains(r.phase);
    final canStart = r != null && !busy && !active && (resumable || backup != null);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(active ? Icons.cloud_done_outlined : Icons.cloud_upload_outlined, color: NohutBrand.green),
              const SizedBox(width: 10),
              Expanded(child: Text('İlk Senkronizasyon', style: Theme.of(context).textTheme.titleMedium)),
            ]),
            const SizedBox(height: 8),
            if (r == null)
              const Text('Bulut bağlantısı bu bilgisayarda henüz kurulmadı. Kurulum yapılmadan başlatılamaz.',
                  key: ValueKey('first-sync-not-configured'))
            else ...[
              Text(firstSyncPhaseText(p), key: const ValueKey('first-sync-status')),
              if (busy || (p.totalBatches > 0 && !active)) ...[
                const SizedBox(height: 10),
                LinearProgressIndicator(
                    key: const ValueKey('first-sync-progress'),
                    value: p.totalBatches == 0 ? null : p.stagedBatches / p.totalBatches),
              ],
              if (p.mismatch != null) ...[
                const SizedBox(height: 8),
                Text('Fark: ${p.mismatch}', style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
            ],
            if (error != null) ...[
              const SizedBox(height: 8),
              Text(error!, key: const ValueKey('first-sync-error'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 12),
            Text(
              backup == null
                  ? 'Doğrulanmış yedek yok. Önce Yedekleme sekmesinden şifreli bir yedek alın.'
                  : 'Son doğrulanmış yedek: ${backup.createdAt.split('T').first} · parmak izi ${backup.sha256.substring(0, 8).toUpperCase()}',
              key: const ValueKey('first-sync-backup'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Row(children: [
              FilledButton.icon(
                key: const ValueKey('first-sync-start'),
                onPressed: canStart ? _go : null,
                icon: busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.cloud_sync_outlined),
                label: Text(resumable ? 'Devam Et' : 'İlk Senkronizasyonu Başlat'),
              ),
              const SizedBox(width: 12),
              if (r != null && !active && r.phase != FirstSyncPhase.none && r.phase != FirstSyncPhase.aborted)
                OutlinedButton(key: const ValueKey('first-sync-abort'), onPressed: busy ? null : _abort, child: const Text('İptal Et')),
            ]),
          ]),
        ),
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(4, 8, 4, 0),
        child: Text(
          'Bu işlem yalnızca bu bilgisayarda çalışır. Müşteri telefon numaraları buluta gönderilmez. '
          'Yükleme sırasında kasa kullanılabilir; bitince yeni işlemler otomatik gönderilir.',
          style: TextStyle(fontSize: 12),
        ),
      ),
    ]);
  }
}
