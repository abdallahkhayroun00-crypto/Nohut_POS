import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/daily_report.dart';
import 'package:nohut_falafel_desktop/platform_net.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';

// Synthetic data only (audit 2026-12-19).
void main() {
  test('a partially cancelled platform order counts its remaining amount', () {
    final at = DateTime.utc(2026, 11, 20, 10).toIso8601String();
    final state = <String, dynamic>{
      'settings': <String, dynamic>{},
      'employees': <dynamic>[],
      'orders': [
        {
          'id': 1, 'source': 'Yemeksepeti', 'status': 'Delivered', 'createdAt': at,
          'platformSnapshot': {'orderTotal': 300}, 'platformCancelledAmount': 100,
          'batches': [{'id': 1, 'createdAt': at, 'lines': [
            {'name': 'Falafel Menü', 'price': 300, 'qty': 1},
          ]}],
          'payments': <dynamic>[],
        },
      ],
    };
    final ys = deliveryNetEstimates(state, (_) => true)
        .firstWhere((e) => e.source == 'Yemeksepeti');
    expect(ys.grossCents, 20000);
    expect(orderTotalCents(state['orders'][0] as Json), 20000);
    final r = buildDailyReport(state, '2026-11-20', now: DateTime.utc(2026, 11, 21, 3));
    expect((r['sales'] as Map)['onlineGrossCents'], 20000);
    expect((r['hourlyCents'] as List<int>).reduce((a, b) => a + b), 20000);
  });
}
