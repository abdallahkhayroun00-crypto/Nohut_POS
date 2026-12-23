// "Şu Anki Siparişler": which bills are current. Synthetic orders only.
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/live_orders_panel.dart';

void main() {
  test('a Gel-Al taken before midnight is still current after it, an old one is not', () {
    Map<String, dynamic> order(int id, String at, {bool closed = false}) =>
      {'id': id, 'source': 'Gel-Al', 'createdAt': at, 'closed': closed};
    // 24 December, 00:10 in Istanbul.
    final now = DateTime.utc(2026, 12, 23, 21, 10);
    final state = <String, dynamic>{'orders': [
      order(1, '2026-12-23T20:58:00Z'), order(2, '2026-12-23T12:00:00Z'),
      order(3, '2026-12-23T21:05:00Z'), order(4, '2026-12-23T20:59:00Z', closed: true)]};
    expect([for (final o in currentOrders(state, '2026-12-24', now: now)) o['id']], [1, 3]);
  });
}
