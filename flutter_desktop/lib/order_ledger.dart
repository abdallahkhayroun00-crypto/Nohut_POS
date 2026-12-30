// Tüm Siparişler (owner 2026-12-21): every order of a period in one list,
// one row per order, with channel, brüt, kesinti % and net, counted the same
// way as Genel Bakış (Bu Ay card): Masa / Gel-Al by order day (cancelled
// shown, not counted), delivered platform orders, imported Yemeksepeti /
// Migros reports replacing that platform's day. Local POS data only.
import 'package:nohut_core/report_period.dart';

import 'platform_net.dart';
import 'pos_logic.dart';
import 'trendyol_go_readonly.dart';
import 'trendyol_returns.dart';

const ledgerChannels = [
  'Masa', 'Gel-Al', 'Trendyol Go', 'Yemeksepeti', 'Migros Yemek',
];

class LedgerOrder {
  const LedgerOrder({
    required this.channel,
    required this.number,
    required this.day,
    required this.time,
    required this.grossCents,
    required this.status,
    required this.counted,
    this.feePercent,
    this.feeCents,
    this.netCents,
    this.paidCents,
    this.items = const [],
    this.staff,
    this.table,
    this.reservation,
    this.source = 'POS',
    this.note,
    this.orderCount = 1,
    this.localOrderId,
  });

  final String channel, number, day, time, status, source;
  final int grossCents;
  final bool counted;
  final double? feePercent;
  final int? feeCents, netCents, paidCents;
  final List<String> items;
  final String? staff, table, reservation, note;
  /// Usually 1; a manual whole-day total without its orders keeps its count.
  final int orderCount;
  /// Immutable POS ID, only for local orders (never a daily receipt number).
  final int? localOrderId;

  String get sortKey => '$day $time $channel $number';
}

class LedgerSummary {
  LedgerSummary(this.rows);
  final List<LedgerOrder> rows;
  Iterable<LedgerOrder> get counted => rows.where((r) => r.counted);
  int get orders => counted.fold(0, (n, r) => n + r.orderCount);
  int get grossCents => counted.fold(0, (n, r) => n + r.grossCents);
  bool get feeKnown => counted.every((r) => r.feeCents != null);
  int get feeCents => counted.fold(0, (n, r) => n + (r.feeCents ?? 0));
  int get netCents => counted.fold(0, (n, r) => n + (r.netCents ?? r.grossCents));
  int get cancelled => rows.where((r) => !r.counted).length;
  Map<String, LedgerSummary> byChannel() => {
    for (final c in ledgerChannels)
      c: LedgerSummary(rows.where((r) => r.channel == c).toList()),
  };
}

String _two(int v) => v.toString().padLeft(2, '0');

(String, String)? _wall(Object? stamp) {
  final t = DateTime.tryParse('${stamp ?? ''}');
  if (t == null) return null;
  final w = t.toUtc().add(const Duration(hours: 3));
  return ('${w.year}-${_two(w.month)}-${_two(w.day)}', '${_two(w.hour)}:${_two(w.minute)}');
}

LedgerOrder _withFee(LedgerOrder r, double? rate, {int? net}) {
  if (!r.counted) {
    return LedgerOrder(channel: r.channel, number: r.number, day: r.day, time: r.time,
      grossCents: r.grossCents, status: r.status, counted: false, items: r.items,
      source: r.source, note: r.note, netCents: 0, feeCents: 0, feePercent: rate);
  }
  final fee = net != null ? r.grossCents - net : rate == null ? null : (r.grossCents * rate / 100).round();
  final pct = net != null
      ? (r.grossCents == 0 ? 0.0 : (r.grossCents - net) * 100 / r.grossCents)
      : rate;
  return LedgerOrder(channel: r.channel, number: r.number, day: r.day, time: r.time,
    grossCents: r.grossCents, status: r.status, counted: true, items: r.items,
    source: r.source, note: r.note, orderCount: r.orderCount,
    feePercent: pct, feeCents: fee, netCents: fee == null ? null : r.grossCents - fee);
}

List<String> _localItems(Json o) => [
  for (final l in activeLines(o))
    '${l['qty'] ?? 1}× ${l['name'] ?? ''}'.trim(),
];

/// Every order of [period], newest first.
List<LedgerOrder> orderLedger(Json state, ReportPeriod period) {
  final out = <LedgerOrder>[];
  // Whole-day declarations (imported reports / manual totals) replace the
  // platform's API or POS orders for that day, exactly as in Genel Bakış.
  final declared = <(String, String)>{};
  final seen = <(String, String)>{};
  for (final row in asMaps(state['manualDailyPlatformSales'])) {
    final source = row['source'], day = row['day'];
    if (source is! String || !manualDailySources.contains(source) ||
        day is! String || !validManualSalesDay(day) || !seen.add((source, day)) ||
        row['voided'] == true || !period.includes(day)) {
      continue;
    }
    final gross = row['grossCents'];
    if (gross is! int) continue;
    declared.add((source, day));
    final rate = deliveryDeductionPercent(state, source, day: day);
    final imported = asMaps(row['importedOrders']);
    if (imported.isEmpty) {
      final count = row['orderCount'];
      final reportedNet = row['reportedNetCents'];
      out.add(_withFee(LedgerOrder(channel: source, number: 'Günlük toplam', day: day,
        time: '—', grossCents: gross, status: 'Manuel gün toplamı', counted: true,
        source: 'Manuel', orderCount: count is int ? count : 0), rate,
        net: reportedNet is int ? reportedNet : null));
      continue;
    }
    for (final o in imported) {
      final delivered = o['status'] == 'delivered';
      final g = o['grossCents'];
      if (g is! int) continue;
      final details = o['reportDetails'] is Map ? o['reportDetails'] as Map : const {};
      final products = details['products'];
      final net = o['netCents'];
      out.add(_withFee(LedgerOrder(channel: source, number: '${o['id'] ?? ''}', day: day,
        time: '${o['time'] ?? ''}'.isEmpty ? '—' : '${o['time']}', grossCents: g,
        status: delivered ? 'Teslim edildi' : 'İptal', counted: delivered,
        source: 'Rapor aktarımı',
        note: '${details['deliveryType'] ?? ''}'.trim().isEmpty ? null : '${details['deliveryType']}',
        items: products is String && products.trim().isNotEmpty
            ? [for (final p in products.split(RegExp(r'[,;\n]'))) if (p.trim().isNotEmpty) p.trim()]
            : products is List ? [for (final p in products) '$p'] : const []),
        rate, net: net is int && delivered ? net : null));
    }
  }

  for (final o in asMaps(state['orders'])) {
    if (o['testPackage'] == true || o['demoRemoteStatus'] != null) continue;
    final source = '${o['source'] ?? ''}';
    if (!ledgerChannels.contains(source) || source == 'Trendyol Go') continue;
    final when = _wall(o['createdAt']);
    if (when == null || !period.includes(when.$1)) continue;
    final number = '${o['dailyNumber'] ?? o['id'] ?? ''}'.padLeft(4, '0');
    if (source == 'Masa' || source == 'Gel-Al') {
      final cancelled = o['cancelled'] == true;
      // A cancelled order keeps its original amount on the list (struck through).
      final total = cancelled
          ? activeLines(o).fold<int>(0, (n, l) => n + ((l['price'] as num? ?? 0) * 100).round() * ((l['qty'] as num?)?.toInt() ?? 1))
          : orderTotalCents(o);
      final paid = orderPaidCents(o);
      final due = cancelled ? 0 : orderDueCents(o);
      final reservation = o['reservation'] is Map
          ? '${(o['reservation'] as Map)['code'] ?? (o['reservation'] as Map)['id'] ?? 'Rezervasyon'}'
          : null;
      final customer = o['customer'] is Map ? '${(o['customer'] as Map)['name'] ?? ''}'.trim() : '';
      out.add(LedgerOrder(channel: source, number: number, day: when.$1, time: when.$2,
        grossCents: total, paidCents: paid, counted: !cancelled,
        localOrderId: o['id'] is int ? o['id'] as int : null,
        status: cancelled ? 'İptal' : due <= 0 ? 'Ödendi' : paid > 0 ? 'Kısmen ödendi' : 'Ödenmedi',
        feePercent: 0, feeCents: 0, netCents: cancelled ? 0 : total,
        items: _localItems(o), staff: orderOwnerName(o),
        table: source == 'Masa' && o['table'] != null ? 'Masa ${o['table']}' : null,
        reservation: reservation,
        note: customer.isEmpty ? null : customer));
      continue;
    }
    // POS-entered Yemeksepeti / Migros orders, when no report covers the day.
    if (declared.contains((source, when.$1)) || o['status'] != 'Delivered' && o['cancelled'] != true) continue;
    final cancelled = o['cancelled'] == true;
    out.add(_withFee(LedgerOrder(channel: source, number: number, day: when.$1, time: when.$2,
      grossCents: orderTotalCents(o), status: cancelled ? 'İptal' : 'Teslim edildi',
      counted: !cancelled, items: _localItems(o)),
      deliveryDeductionPercent(state, source, day: when.$1)));
  }

  final returned = tgoReturnedCents(state);
  for (final o in tgoOrders(state)) {
    if (o['testPackage'] == true) continue;
    final when = _wall(o['createdAt']);
    if (when == null || !period.includes(when.$1) ||
        declared.contains(('Trendyol Go', when.$1))) continue;
    final delivered = tgoCountsAsSale(o);
    final cancelled = const {'Cancelled', 'UnSupplied'}.contains(o['status']);
    if (!delivered && !cancelled) continue;
    final total = tgoSaleCents(o, returned), back = returned[tgoOrderKey(o)] ?? 0;
    if (total == null) continue;
    out.add(_withFee(LedgerOrder(channel: 'Trendyol Go', number: '${o['orderNumber'] ?? ''}',
      day: when.$1, time: when.$2, grossCents: total,
      status: delivered ? 'Teslim edildi' : 'İptal', counted: delivered, source: 'Trendyol API',
      note: back > 0 ? '${formatTry(back)} iade düşüldü'
          : '${o['cancelReason'] ?? ''}'.trim().isEmpty ? null : '${o['cancelReason']}',
      items: [
        for (final l in asMaps(o['lines'])) '${l['qty'] ?? 1}× ${l['name'] ?? ''}'.trim(),
      ]), deliveryDeductionPercent(state, 'Trendyol Go', day: when.$1)));
  }

  out.sort((a, b) => b.sortKey.compareTo(a.sortKey));
  return out;
}
