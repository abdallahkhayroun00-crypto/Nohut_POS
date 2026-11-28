import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/operations.dart';
import 'package:nohut_falafel_desktop/overview_metrics.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/service_metrics.dart';
import 'package:nohut_falafel_desktop/order_reporting.dart';

Json line(int id, String name, int price, int qty) =>
    {'productId': id, 'name': name, 'price': price, 'qty': qty};

void main() {
  test('performance total (Performans) equals Nakit + Kart + açık bakiye on the same day, with refunds and partial payments', () {
    final s = <String, dynamic>{...emptyPosState()};
    Json mk(List<Json> l, {int table = 1}) => newLocalOrder(state: s, source: 'Masa', table: table, productLines: l);
    final a = mk([line(0, 'Dürüm', 160, 2)], table: 1);
    final b = mk([line(1, 'Tabak', 230, 1), line(4, 'Çay', 20, 2)], table: 2);
    final c = mk([line(0, 'Dürüm', 160, 3)], table: 3);
    final d = mk([line(3, 'Ayran', 35, 2)], table: 4);
    final e = mk([line(2, 'Humus', 110, 1)], table: 5);
    recordPayment(a, orderDueCents(a), 'Nakit', receivedCents: orderDueCents(a));
    recordMixedPayment(b, orderDueCents(b), 100);
    recordPayment(c, 200, 'Kart');            // partial
    refundPayment(a, 0, 50, 'test');          // partial refund
    recordPayment(d, orderDueCents(d), 'Kart');
    final day = istanbulDay(DateTime.now());
    final perf = staffOrderSummaries(s, day).fold<int>(0, (n, r) => n + r.totalCents);
    final col = dayCollections(s, day);
    final due = [a, b, c, d, e].fold<int>(0, (n, o) => n + orderDueCents(o));
    expect(col.cashCents + col.cardCents + due, perf, reason: 'net collected + open balance = sales');
    expect(col.refundCents, 50);
  });
}
