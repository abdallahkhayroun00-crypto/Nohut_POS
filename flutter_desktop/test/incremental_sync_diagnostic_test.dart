import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/incremental_sync_status.dart';

void main() {
  test('pending transaction diagnostic exposes only known types and operations', () {
    expect(pendingEventKind('tgoOperationAudit', 'upsert'), 'tgoOperationAudit · upsert');
    expect(pendingEventKind('orders', 'delete'), 'orders · delete');
    expect(pendingEventKind('private-customer-value', 'private-op'), 'unknown · unknown');
  });
  test('only known transport codes are exposed', () {
    expect(syncDiagnostic('transport: rpc_refused'), 'rpc_refused');
    expect(syncDiagnostic('transport: invalid_incremental_projection'),
        'invalid_incremental_projection');
    expect(syncDiagnostic('transport: secret_like_value'), 'transport_rejected');
    expect(syncDiagnostic('transport: raw payload with private data'), 'unknown');
  });
  test('conflicts, gaps and unexpected errors do not expose payloads', () {
    expect(syncDiagnostic('conflict: invalid or missing server checkpoint'),
        'invalid_server_checkpoint');
    expect(syncDiagnostic('conflict: private data'), 'checkpoint_or_payload_conflict');
    expect(syncDiagnostic('gap: private data'), 'sequence_gap');
    expect(syncDiagnostic('Ağ: private data'), 'network_error');
    expect(syncDiagnostic('incremental_runtime_error'), 'incremental_runtime_error');
    expect(syncDiagnostic(null), 'unknown');
  });
}
