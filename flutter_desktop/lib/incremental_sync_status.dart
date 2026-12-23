import 'package:flutter/material.dart';
import 'incremental_sync_runtime.dart';
import 'sync_outbox.dart' show syncStateValue;
import 'sync_registry.dart' show syncEntityRegistry;

/// Only known schema names and operation kinds; never show IDs or payloads.
String pendingEventKind(Object? type, Object? op) {
  final name = type is String && syncEntityRegistry.containsKey(type) ? type : 'unknown';
  final operation = op == 'upsert' || op == 'delete' ? op : 'unknown';
  return '$name · $operation';
}

/// Only predefined diagnostic categories, never raw payloads or credentials.
String syncDiagnostic(String? error) {
  if (error == null) return 'unknown';
  final code = RegExp(r'^transport: ([a-z0-9_]{1,64})$').firstMatch(error)?.group(1);
  if (code != null) {
    return const {
      'invalid_configuration', 'authentication_denied', 'rpc_refused',
      'response_too_large', 'invalid_response', 'authority_mismatch',
      'invalid_checkpoint', 'invalid_ingest_status',
      'unsupported_incremental_projection', 'incremental_identity_mismatch',
      'invalid_incremental_projection',
    }.contains(code) ? code : 'transport_rejected';
  }
  if (error == 'conflict: invalid or missing server checkpoint') {
    return 'invalid_server_checkpoint';
  }
  if (error.startsWith('conflict:')) return 'checkpoint_or_payload_conflict';
  if (error.startsWith('gap:')) return 'sequence_gap';
  if (error == 'incremental_runtime_error') return 'incremental_runtime_error';
  if (error.startsWith('Ağ:')) return 'network_error';
  return 'unknown';
}

class IncrementalSyncStatusCard extends StatelessWidget {
  const IncrementalSyncStatusCard({super.key, required this.runtime});
  final IncrementalSyncRuntime runtime;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: runtime,
    builder: (context, _) {
      try {
        final status = runtime.status;
        final active = runtime.active;
        // Numeric local metadata only: no customer data, hashes, or tokens.
        // Read-only; a stopped worker stays stopped.
        final pendingRange = status.stopped ? runtime.db.select(
          'SELECT min(seq) AS first_seq, max(seq) AS last_seq '
          'FROM sync_outbox WHERE acked_at IS NULL',
        ).single : null;
        final projectionBlocked = status.stopped &&
            syncDiagnostic(status.lastError) == 'unsupported_incremental_projection';
        // The oldest pending transaction can contain multiple events. These
        // are candidate kinds, not a claim that its first row caused the stop.
        final pendingKinds = projectionBlocked ? runtime.db.select(
          'SELECT DISTINCT entity_type, op FROM sync_outbox '
          'WHERE acked_at IS NULL AND revision = ('
          'SELECT revision FROM sync_outbox WHERE acked_at IS NULL ORDER BY seq LIMIT 1'
          ') ORDER BY entity_type, op LIMIT 20',
        ).map((r) => pendingEventKind(r['entity_type'], r['op'])).toSet().join(', ') : '';
        final localAck = status.stopped
            ? int.tryParse(syncStateValue(runtime.db, 'last_acked_seq') ?? '')
            : null;
        final last = DateTime.tryParse(status.lastSuccessAt ?? '');
        final retry = DateTime.tryParse(status.nextAttemptAt ?? '');
        final message = !active ? 'İlk senkronizasyon bekleniyor'
            : status.stopped ? 'Eşitleme durduruldu · mutabakat gerekli'
            : runtime.busy ? 'Gönderiliyor'
            : status.lastError != null ? 'Bağlantı sorunu · kayıtlar bekliyor'
            : status.pending > 0 ? 'Gönderim bekleniyor' : 'Bekleyen kayıt yok';
        return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(status.stopped ? Icons.error_outline : Icons.cloud_sync_outlined,
                color: status.stopped ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.primary),
              const SizedBox(width: 10),
              const Expanded(child: Text('Sürekli Senkronizasyon',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17))),
            ]),
            const SizedBox(height: 12),
            Text(message, style: TextStyle(fontWeight: FontWeight.w700,
              color: status.stopped ? Theme.of(context).colorScheme.error : null)),
            const SizedBox(height: 12),
            Wrap(spacing: 24, runSpacing: 8, children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${status.pending}', style: Theme.of(context).textTheme.headlineSmall),
                const Text('Bekleyen değişiklik'),
              ]),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(last == null ? 'Henüz yok' : last.toLocal().toString().split('.').first,
                  style: Theme.of(context).textTheme.titleMedium),
                const Text('Son onay'),
              ]),
            ]),
            if (retry != null && !status.stopped) Text('Sonraki deneme: ${retry.toLocal().toString().split(".").first}'),
            if (runtime.runtimeError != null) Text(runtime.runtimeError!),
            const SizedBox(height: 8),
            if (!status.stopped) OutlinedButton.icon(
              onPressed: active && !runtime.busy ? () { runtime.tick(); } : null,
              icon: const Icon(Icons.cloud_sync_outlined), label: const Text('Şimdi Kontrol Et')),
            if (status.stopped) ...[
              const Divider(),
              if (projectionBlocked) Text(runtime.canReconcile
                  ? 'Trendyol Go işlem kaydı için güvenli yeniden deneme hazır. Önce bulut onayı doğrulanır.'
                  : 'Bir kayıt türü bu sürümde gönderilemiyor. Yerel satış kayıtları korunuyor; teknik inceleme gerekli.'),
              const SizedBox(height: 8),
              SelectableText('Tanı kodu: ${syncDiagnostic(status.lastError)}'),
              SelectableText('Yerel son ACK: ${localAck ?? "—"}'),
              SelectableText('Bekleyen sıra: ${pendingRange?['first_seq'] ?? "—"} – ${pendingRange?['last_seq'] ?? "—"}'),
              if (pendingKinds.isNotEmpty) SelectableText('İlk bekleyen işlemdeki türler: $pendingKinds'),
              const SizedBox(height: 8),
              const Text('Kayıtlar silinmedi. İlk senkronizasyonu yeniden başlatmayın.'),
              if (runtime.canRepair)
                OutlinedButton.icon(
                  key: const ValueKey('sync-repair'),
                  onPressed: runtime.busy ? null : () { runtime.repairNow(); },
                  icon: const Icon(Icons.build_outlined),
                  label: const Text('Şimdi Onar')),
              if (runtime.canReconcile)
                OutlinedButton.icon(
                  onPressed: () { runtime.reconcileAndRetry(); },
                  icon: const Icon(Icons.verified_outlined),
                  label: const Text('Mutabakatı Doğrula ve Yeniden Dene')),

            ],
          ],
        )));
      } catch (_) {
        return const Card(child: Padding(padding: EdgeInsets.all(16),
          child: Text('Sürekli senkronizasyon durumu okunamadı. Yerel kayıtlar korunuyor.')));
      }
    },
  );
}
