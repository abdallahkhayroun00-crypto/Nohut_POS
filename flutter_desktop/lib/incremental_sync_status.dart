import 'package:flutter/material.dart';
import 'incremental_sync_runtime.dart';

/// Only predefined diagnostic categories, never raw payloads or credentials.
String syncDiagnostic(String? error) {
  if (error == null) return 'unknown';
  final code = RegExp(r'^transport: ([a-z0-9_]{1,64})$').firstMatch(error)?.group(1);
  if (code != null) return code;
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
        final last = DateTime.tryParse(status.lastSuccessAt ?? '');
        final retry = DateTime.tryParse(status.nextAttemptAt ?? '');
        final message = !active ? 'İlk senkronizasyon bekleniyor'
            : status.stopped ? 'Eşitleme durduruldu · mutabakat gerekli'
            : runtime.busy ? 'Gönderiliyor'
            : status.lastError != null ? 'Bağlantı sorunu · kayıtlar bekliyor'
            : status.pending > 0 ? 'Gönderim bekleniyor' : 'Bekleyen kayıt yok';
        return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Sürekli Senkronizasyon', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(message),
            Text('Bekleyen değişiklik: ${status.pending}'),
            Text('Son onay: ${last == null ? "Henüz yok" : last.toLocal().toString().split(".").first}'),
            if (retry != null && !status.stopped) Text('Sonraki deneme: ${retry.toLocal().toString().split(".").first}'),
            if (runtime.runtimeError != null) Text(runtime.runtimeError!),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: active && !runtime.busy && !status.stopped ? () { runtime.tick(); } : null,
              icon: const Icon(Icons.cloud_sync_outlined), label: const Text('Şimdi Kontrol Et')),
            if (status.stopped) ...[
              SelectableText('Tanı kodu: ${syncDiagnostic(status.lastError)}'),
              const Text('Kayıtlar silinmedi. İlk senkronizasyonu yeniden başlatmayın.'),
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
