import 'operations.dart';
import 'order_reporting.dart';
import 'platform_net.dart';
import 'pos_logic.dart';
import 'trendyol_go_readonly.dart';

/// Sales for one Istanbul business day, counted the same way as the
/// dashboard chart: Masa and Gel-Al only when paid (collections at payment
/// time), and delivered non-test platform orders. Unpaid orders never count
/// as sales. Order counts and basket averages retain the original order-day
/// basis.
class DaySales {
  const DaySales({
    required this.revenueCents,
    required this.orders,
    required this.channelCents,
    required this.channelOrders,
    this.deliveryEstimates = const [],
    this.gelAlBookedCents,
    this.gelAlRefundCents = 0,
    this.masaBookedCents,
    this.masaRefundCents = 0,
  });
  final int revenueCents, orders;
  final int? gelAlBookedCents, masaBookedCents;
  final int gelAlRefundCents, masaRefundCents;
  int get localRefundCents => gelAlRefundCents + masaRefundCents;
  final Map<String, int> channelCents, channelOrders;
  final List<DeliveryNetEstimate> deliveryEstimates;
  bool get hasManualDaily => deliveryEstimates.any((p) => p.manual);
  bool get orderCountComplete => deliveryEstimates.every((p) => p.orderCountKnown);
  int get localRevenueCents => (channelCents['Masa'] ?? 0) + (channelCents['Gel-Al'] ?? 0);
  int get localOrders => (channelOrders['Masa'] ?? 0) + (channelOrders['Gel-Al'] ?? 0);
  int get localBookedCents => (masaBookedCents ?? channelCents['Masa'] ?? 0) +
      (gelAlBookedCents ?? channelCents['Gel-Al'] ?? 0);
  int get localAverageCents => localOrders == 0 ? 0 : (localBookedCents / localOrders).round();
  int get onlineGrossCents => revenueCents - localRevenueCents;
  List<String> get unknownDeductionSources => [
    for(final p in deliveryEstimates)
      if(p.grossCents > 0 && p.deductionCents == null) p.source,
  ];
  int? get onlineDeductionCents {
    // Never assume a missing platform rate is zero.
    if(onlineGrossCents == 0) return 0;
    if(unknownDeductionSources.isNotEmpty ||
      deliveryEstimates.fold<int>(0,(sum,p)=>sum+p.grossCents)!=onlineGrossCents) return null;
    return deliveryEstimates.fold<int>(0,(sum,p)=>sum+(p.deductionCents ?? 0));
  }
  int? get estimatedOnlineNetCents {
    final deduction=onlineDeductionCents;
    return deduction==null?null:onlineGrossCents-deduction;
  }
  int? get estimatedNetRevenueCents {
    final online=estimatedOnlineNetCents;
    return online==null?null:localRevenueCents+online-localRefundCents;
  }
  int? get estimatedNetAverageCents {
    final online=estimatedOnlineNetCents;
    final net=online == null ? null : localBookedCents + online;
    return net==null || !orderCountComplete ? null : orders==0?0:(net/orders).round();
  }
  int get averageCents => orders == 0 ? 0 : ((localBookedCents + onlineGrossCents) / orders).round();
}

const overviewChannels = [
  'Masa', 'Gel-Al', 'Trendyol Go', 'Yemeksepeti', 'Migros Yemek',
];

DateTime _istanbulWall(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 3));

/// Minutes since Istanbul midnight for [instant].
int istanbulMinuteOfDay(DateTime instant) {
  final wall = _istanbulWall(instant);
  return wall.hour * 60 + wall.minute;
}

/// Real Masa and Gel-Al till entries only; use payment/refund timestamps
/// rather than order creation. Keep cancelled-order refunds for financial
/// integrity.
Iterable<LedgerEntry> localReceiptEntries(Json state) {
  final ids = {
    for (final order in asMaps(state['orders']))
      if ((order['source'] == 'Gel-Al' || order['source'] == 'Masa') &&
          order['testPackage'] != true && order['demoRemoteStatus'] == null)
        order['id'],
  };
  return ledger(state).where((e) =>
      (e.source == 'Gel-Al' || e.source == 'Masa') &&
      ids.contains(e.orderId) && (e.method == 'Nakit' || e.method == 'Kart') &&
      (e.kind == 'Tahsilat' || e.kind == 'İade'));
}

/// Gel-Al subset of [localReceiptEntries].
Iterable<LedgerEntry> gelAlReceiptEntries(Json state) =>
    localReceiptEntries(state).where((e) => e.source == 'Gel-Al');

/// [untilMinute] limits the day to orders created before that Istanbul
/// wall-clock minute, so "today so far" can be compared with the same hours
/// of an earlier day.
DaySales daySales(Json state, String day, {int? untilMinute}) {
  final cents = {for (final c in overviewChannels) c: 0};
  final counts = {for (final c in overviewChannels) c: 0};
  final booked = {'Masa': 0, 'Gel-Al': 0};
  final refunds = {'Masa': 0, 'Gel-Al': 0};
  bool include(Object? stamp) {
    final instant = DateTime.tryParse('$stamp');
    if (instant == null || istanbulDay(instant) != day) return false;
    return untilMinute == null || istanbulMinuteOfDay(instant) < untilMinute;
  }
  for (final o in asMaps(state['orders'])) {
    if (o['cancelled'] == true || o['testPackage'] == true ||
        o['demoRemoteStatus'] != null) {
      continue;
    }
    final source = '${o['source'] ?? ''}';
    if (source != 'Masa' && source != 'Gel-Al') continue;
    if (!include(o['createdAt'])) continue;
    final amount = orderTotalCents(o);
    if (amount < 0) continue;
    booked[source] = booked[source]! + amount;
    counts[source] = counts[source]! + 1;
  }
  // Masa and Gel-Al count only once paid: money is booked at payment time.
  for (final entry in localReceiptEntries(state)) {
    if (!include(entry.stamp)) continue;
    if (entry.kind == 'Tahsilat' && entry.amount > 0) {
      cents[entry.source] = cents[entry.source]! + entry.amount;
    } else if (entry.kind == 'İade' && entry.amount < 0) {
      refunds[entry.source] = refunds[entry.source]! - entry.amount;
    }
  }
  // Use the exact same delivered-order invoice base and configured rates
  // as Finans. Monthly manual amounts cannot be allocated to a day.
  var estimates = untilMinute == null
      ? dashboardDeliveryEstimates(state, day)
      : deliveryNetEstimates(state, include);
  // A past day with an imported partner report: its orders carry their own
  // times, so "until the same minute" can still be compared (owner
  // 2026-12-21: Dün / Geçen hafta % was missing after YS/Migros imports).
  if (untilMinute != null) {
    final timed = timedDeclarations(state, day);
    if (timed.isNotEmpty) {
      estimates = [
        for (final p in estimates)
          if (!timed.containsKey(p.source)) p,
        for (final e in timed.entries)
          (() {
            final hits = e.value.where((r) => r.$1 < untilMinute);
            return DeliveryNetEstimate(source: e.key, orderCount: hits.length,
              grossCents: hits.fold(0, (a, r) => a + r.$2),
              deductionPercent: deliveryDeductionPercent(state, e.key, day: day));
          })(),
      ];
    }
  }
  for(final p in estimates){
    cents[p.source]=p.grossCents;
    counts[p.source]=p.orderCount;
  }
  return DaySales(
    revenueCents: cents.values.fold(0, (a, b) => a + b),
    orders: counts.values.fold(0, (a, b) => a + b),
    channelCents: cents,
    channelOrders: counts,
    deliveryEstimates: List.unmodifiable(estimates),
    gelAlBookedCents: booked['Gel-Al'],
    gelAlRefundCents: refunds['Gel-Al']!,
    masaBookedCents: booked['Masa'],
    masaRefundCents: refunds['Masa']!,
  );
}

/// Imported partner reports of [day] whose every delivered order has a valid
/// HH:MM time and adds up to the declared count and total: source → list of
/// (minute of day, gross). Manual totals without times are left out.
Map<String, List<(int, int)>> timedDeclarations(Json state, String day) {
  final out = <String, List<(int, int)>>{};
  for (final row in asMaps(state['manualDailyPlatformSales'])) {
    final source = row['source'];
    if (row['day'] != day || row['voided'] == true || source is! String ||
        !manualDailySources.contains(source) || out.containsKey(source)) continue;
    final rows = <(int, int)>[];
    var ok = true;
    for (final o in asMaps(row['importedOrders'])) {
      if (o['status'] != 'delivered') continue;
      final m = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$').firstMatch('${o['time'] ?? ''}');
      final g = o['grossCents'];
      if (m == null || g is! int || g < 0) { ok = false; break; }
      rows.add((int.parse(m[1]!) * 60 + int.parse(m[2]!), g));
    }
    if (!ok || rows.isEmpty || row['orderCount'] != rows.length ||
        rows.fold<int>(0, (a, r) => a + r.$2) != row['grossCents']) {
      continue;
    }
    out[source] = rows;
  }
  return out;
}

/// True when [day]'s declarations can be sliced by time (none, or all timed).
bool declarationsComparable(Json state, String day) {
  final timed = timedDeclarations(state, day);
  return asMaps(state['manualDailyPlatformSales']).every((r) =>
    r['day'] != day || r['voided'] == true || timed.containsKey(r['source']));
}

/// Sales from the 1st of [day]'s month up to and including [day], counted
/// exactly like [daySales] (paid local orders, delivered platform orders).
/// Starts again from zero on the 1st of each month.
({int revenueCents, int orders, int? netCents}) monthToDateSales(
    Json state, String day) {
  final parsed = DateTime.parse(day);
  var cents = 0, orders = 0;
  int? net = 0;
  for (var d = 1; d <= parsed.day; d++) {
    final key = DateTime.utc(parsed.year, parsed.month, d)
        .toIso8601String().substring(0, 10);
    final s = daySales(state, key);
    cents += s.revenueCents;
    orders += s.orders;
    final n = s.estimatedNetRevenueCents;
    net = net == null || n == null ? null : net + n;
  }
  return (revenueCents: cents, orders: orders, netCents: net);
}

/// Money still owed on local orders opened on [day] (cancelled, test and
/// demo orders excluded).
({int cents, int orders}) dayUnpaid(Json state, String day) {
  var cents = 0, orders = 0;
  for (final o in asMaps(state['orders'])) {
    if (!['Masa', 'Gel-Al'].contains(o['source']) || o['cancelled'] == true ||
        o['testPackage'] == true || o['demoRemoteStatus'] != null ||
        !onIstanbulDay(o['createdAt'], day)) {
      continue;
    }
    final due = orderDueCents(o);
    if (due <= 0) continue;
    cents += due;
    orders++;
  }
  return (cents: cents, orders: orders);
}

/// Percentage change, or null when there is nothing to compare against.
double? percentChange(int current, int previous) =>
    previous <= 0 ? null : (current - previous) / previous * 100;

String shiftDay(String day, int days) {
  final parsed = DateTime.parse(day);
  final shifted = DateTime.utc(parsed.year, parsed.month, parsed.day + days);
  return shifted.toIso8601String().substring(0, 10);
}

/// Cash and card collected on [day] for local orders, net of refunds.
({int cashCents, int cardCents, int refundCents}) dayCollections(
  Json state,
  String day, {
  int? untilMinute,
}) {
  var cash = 0, card = 0, refunds = 0;
  for (final e in ledger(state)) {
    if (e.source != 'Masa' && e.source != 'Gel-Al') continue;
    final instant = DateTime.tryParse(e.stamp);
    if (instant == null || istanbulDay(instant) != day) continue;
    if (untilMinute != null && istanbulMinuteOfDay(instant) >= untilMinute) continue;
    if (e.amount < 0) refunds += -e.amount;
    if (e.method == 'Nakit') cash += e.amount;
    if (e.method == 'Kart') card += e.amount;
  }
  return (cashCents: cash, cardCents: card, refundCents: refunds);
}

/// Why Performans (sales opened on [day]) and Nakit + Kart (money received on
/// [day]) can differ. By construction
/// `sales - unpaid - paidLater + otherReceipts == cash + card`.
class DayReconciliation {
  const DayReconciliation({required this.salesCents, required this.unpaidCents,
    required this.paidLaterCents, required this.otherReceiptsCents,
    required this.collectedCents, required this.refundCents});
  final int salesCents, unpaidCents, paidLaterCents, otherReceiptsCents,
      collectedCents, refundCents;
  /// Normally 0. Non-zero means money and sales disagree for a reason that is
  /// not one of the named lines (for example an order edited after payment).
  int get residualCents =>
      collectedCents - (salesCents - unpaidCents - paidLaterCents + otherReceiptsCents);
}

DayReconciliation dayReconciliation(Json state, String day) {
  final ids = <int>{};
  var sales = 0, unpaid = 0;
  for (final o in asMaps(state['orders'])) {
    if (!['Masa', 'Gel-Al'].contains(o['source']) || o['cancelled'] == true ||
        o['demoRemoteStatus'] != null || !onIstanbulDay(o['createdAt'], day)) {
      continue;
    }
    ids.add(o['id'] as int);
    sales += orderTotalCents(o);
    unpaid += orderDueCents(o);
  }
  var other = 0, later = 0, refunds = 0;
  for (final e in ledger(state)) {
    if (e.source != 'Masa' && e.source != 'Gel-Al') continue;
    if (e.method != 'Nakit' && e.method != 'Kart') continue;
    final instant = DateTime.tryParse(e.stamp);
    if (instant == null) continue;
    final onDay = istanbulDay(instant) == day;
    if (ids.contains(e.orderId)) {
      if (!onDay && istanbulDay(instant).compareTo(day) > 0) later += e.amount;
    } else if (onDay) {
      other += e.amount;
    }
    if (onDay && e.amount < 0) refunds += -e.amount;
  }
  final c = dayCollections(state, day);
  return DayReconciliation(salesCents: sales, unpaidCents: unpaid,
    paidLaterCents: later, otherReceiptsCents: other,
    collectedCents: c.cashCents + c.cardCents, refundCents: refunds);
}

class ProductSales {
  const ProductSales(this.name, this.quantity, this.cents);
  final String name;
  final int quantity, cents;
}

/// Best-selling local products on [day], by quantity then amount.
List<ProductSales> topProducts(Json state, String day, {int limit = 5}) {
  final qty = <String, int>{}, amount = <String, int>{};
  for (final s in sales(state)) {
    if (s.source != 'Masa' && s.source != 'Gel-Al') continue;
    final instant = DateTime.tryParse(s.stamp);
    if (instant == null || istanbulDay(instant) != day) continue;
    qty[s.product] = (qty[s.product] ?? 0) + s.quantity;
    amount[s.product] = (amount[s.product] ?? 0) + s.amount;
  }
  final rows = [
    for (final name in qty.keys) ProductSales(name, qty[name]!, amount[name]!),
  ]..sort((a, b) => b.quantity != a.quantity
      ? b.quantity.compareTo(a.quantity)
      : b.cents.compareTo(a.cents));
  return rows.take(limit).toList();
}

/// What needs attention right now.
class LiveOperations {
  const LiveOperations({
    required this.openTables,
    required this.openTableCents,
    required this.openPickups,
    required this.unpaidCents,
    required this.onlineNew,
    required this.onlinePreparing,
    required this.onlineReady,
    required this.cancelledToday,
  });
  final int openTables, openTableCents, openPickups, unpaidCents;
  final int onlineNew, onlinePreparing, onlineReady;
  final int cancelledToday;
}

LiveOperations liveOperations(Json state, String day) {
  var tables = 0, tableCents = 0, pickups = 0, unpaid = 0, cancelled = 0;
  for (final o in asMaps(state['orders'])) {
    final source = o['source'];
    if (source != 'Masa' && source != 'Gel-Al') continue;
    if (o['cancelled'] == true) {
      final instant = DateTime.tryParse('${o['createdAt']}');
      if (instant != null && istanbulDay(instant) == day) cancelled++;
      continue;
    }
    if (o['closed'] == true) continue;
    final due = orderDueCents(o);
    unpaid += due;
    if (source == 'Masa') {
      tables++;
      tableCents += orderTotalCents(o);
    } else {
      pickups++;
    }
  }
  var fresh = 0, picking = 0, ready = 0;
  for (final o in tgoOrders(state)) {
    if (o['testPackage'] == true) continue;
    switch (o['status']) {
      case 'Created': fresh++;
      case 'Picking': picking++;
      case 'Invoiced': ready++;
    }
  }
  return LiveOperations(
    openTables: tables,
    openTableCents: tableCents,
    openPickups: pickups,
    unpaidCents: unpaid,
    onlineNew: fresh,
    onlinePreparing: picking,
    onlineReady: ready,
    cancelledToday: cancelled,
  );
}

/// Busiest Istanbul hour on [day] by arriving orders, or null when empty.
({int hour, int orders})? peakHour(Json state, String day) {
  final counts = hourlyOrderCounts(
    [...asMaps(state['orders']).where((o) => o['source'] != 'Trendyol Go'),
     ...tgoOrders(state).where((o) => o['testPackage'] != true &&
        !const ['Cancelled', 'UnSupplied'].contains(o['status']))],
    from: day, to: day,
  );
  var best = -1;
  for (var h = 0; h < 24; h++) {
    if (counts[h] > 0 && (best < 0 || counts[h] > counts[best])) best = h;
  }
  return best < 0 ? null : (hour: best, orders: counts[best]);
}

const _months = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran',
  'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
const _weekdays = ['Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma',
  'Cumartesi', 'Pazar'];

/// "2026-11-26" → "26 Kasım 2026, Perşembe".
String turkishLongDate(String day) {
  final d = DateTime.tryParse(day);
  if (d == null) return day;
  return '${d.day} ${_months[d.month - 1]} ${d.year}, ${_weekdays[d.weekday - 1]}';
}
