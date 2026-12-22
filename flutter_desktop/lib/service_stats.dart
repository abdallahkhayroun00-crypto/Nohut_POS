import 'order_reporting.dart';
import 'pos_logic.dart';

/// Service times and busiest tables (owner 2026-12-22), Masa and Gel-Al only:
/// order taken → "Teslim Edildi", order taken → Masa closed, orders per Masa.
class ServiceStats {
  const ServiceStats({this.deliveryMinutes, this.deliveryOrders = 0, this.stayMinutes,
    this.stayOrders = 0, this.tables = const []});
  final int? deliveryMinutes, stayMinutes;
  final int deliveryOrders, stayOrders;
  /// Busiest first.
  final List<({String table, int orders, int cents})> tables;
}

/// A slip handed over hours later was forgotten, and one with the same minute
/// twice was typed in afterwards: neither is a real service time.
const maxDeliveryMinutes = 180, maxStayMinutes = 480;

ServiceStats serviceStats(Json state, String from, String to) {
  final delivery = <double>[], stay = <double>[];
  final tables = <int, (int, int)>{};
  double? span(Object? a, Object? b, int max) {
    final start = DateTime.tryParse('$a'), end = DateTime.tryParse('$b');
    if (start == null || end == null) return null;
    final m = end.difference(start).inSeconds / 60;
    return m >= 1 && m <= max ? m : null;
  }
  for (final o in asMaps(state['orders'])) {
    if (!const ['Masa', 'Gel-Al'].contains(o['source']) || o['cancelled'] == true ||
        o['testPackage'] == true || o['demoRemoteStatus'] != null) {
      continue;
    }
    final at = DateTime.tryParse('${o['createdAt']}');
    if (at == null) continue;
    final day = istanbulDay(at);
    if (day.compareTo(from) < 0 || day.compareTo(to) > 0) continue;
    final d = span(o['createdAt'], o['deliveredAt'], maxDeliveryMinutes);
    if (d != null) delivery.add(d);
    if (o['source'] != 'Masa') continue;
    final s = span(o['createdAt'], o['closedAt'], maxStayMinutes);
    if (s != null) stay.add(s);
    if (o['table'] is int) {
      final (n, c) = tables[o['table']] ?? (0, 0);
      tables[o['table'] as int] = (n + 1, c + orderTotalCents(o));
    }
  }
  int? avg(List<double> v) => v.isEmpty ? null : (v.reduce((a, b) => a + b) / v.length).round();
  final rows = [for (final e in tables.entries) (table: 'Masa ${e.key}', orders: e.value.$1, cents: e.value.$2)]
    ..sort((a, b) => b.orders != a.orders ? b.orders.compareTo(a.orders)
        : b.cents != a.cents ? b.cents.compareTo(a.cents) : a.table.compareTo(b.table));
  return ServiceStats(deliveryMinutes: avg(delivery), deliveryOrders: delivery.length,
    stayMinutes: avg(stay), stayOrders: stay.length, tables: rows);
}

String minutesText(int? m) => m == null ? '—' : m < 60 ? '$m dk' : '${m ~/ 60} sa ${m % 60} dk';
