import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/orders_ledger_page.dart';

void main() {
  test('paid local row is deletable only with a verified revision and epoch', () {
    final row = {'id': 'uuid', 'channel': 'gel_al', 'grossCents': 59500,
      'paidCents': 59500, 'number': 8, 'day': '2026-12-30',
      'localOrderId': 1200, 'deleteRevision': 123,
      'deleteEpoch': '12345678-1234-1234-1234-123456789abc'};
    expect(LedgerRow(row).canDelete, true);
    expect(LedgerRow({...row, 'deleteRevision': 0}).canDelete, false);
    expect(LedgerRow({...row, 'deleteEpoch': null}).canDelete, false);
    expect(LedgerRow({...row, 'channel': 'trendyol'}).canDelete, false);
  });
}
