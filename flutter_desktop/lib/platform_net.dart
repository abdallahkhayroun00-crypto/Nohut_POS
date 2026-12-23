import 'pos_logic.dart';
import 'order_reporting.dart' show istanbulDay;
import 'trendyol_go_readonly.dart';
import 'trendyol_returns.dart';

/// Estimates only. A platform's fee invoice and its eventual bank settlement
/// must be reconciled separately (different dates, refunds, promotions, tax).
const deliverySources = <String>[
  'Trendyol Go', 'Migros Yemek', 'Yemeksepeti',
];

class DeliveryNetEstimate {
  const DeliveryNetEstimate({
    required this.source,
    required this.orderCount,
    required this.grossCents,
    required this.deductionPercent,
    this.manual = false,
    this.periodFee, this.mixed = false,
    this.reportedNetCents,
    this.orderCountKnown = true,
  });
  final String source;
  final int orderCount, grossCents;
  final bool manual, orderCountKnown;
  /// Effective *total invoice deduction*, inclusive of any fee VAT.
  /// Null means unverified; zero is a deliberate zero-fee setting.
  final double? deductionPercent;

  final int? periodFee;
  final bool mixed;
  /// Net the platform itself reported in an imported statement (exact).
  final int? reportedNetCents;
  double? get effectiveDeductionPercent => reportedNetCents == null
      ? deductionPercent : grossCents == 0 ? null
      : (grossCents - reportedNetCents!) * 100 / grossCents;
  int? get deductionCents => reportedNetCents != null
      ? grossCents - reportedNetCents!
      : mixed ? periodFee : deductionPercent == null ? null :
      (grossCents * deductionPercent! / 100).round();
  int? get estimatedNetCents => deductionCents == null
      ? null : grossCents - deductionCents!;
}

// Numeric legacy entries remain the baseline. Dated entries are append-only.
Map<String, double> feeSchedule(Json state, String source) {
  final settings = state['settings'];
  final rates = settings is Map ? settings['platformDeductionRates'] : null;
  final result = <String,double>{};
  if (rates is Map) {
    for (final key in rates.keys.whereType<String>()) {
      if (key != source && !key.startsWith('$source@')) continue;
      final day = key == source ? '' : key.substring(source.length + 1);
      if (key != source && !validManualSalesDay(day)) continue;
      final value = rates[key];
      if (value is num && value >= 0 && value <= 100) result[day] = value.toDouble();
    }
  }
  return result;
}

double? feeAt(Map<String,double> schedule, String day) {
  var start = '';
  for (final date in schedule.keys) {
    if (date.compareTo(start) > 0 && date.compareTo(day) <= 0) start = date;
  }
  return schedule[start];
}

double? deliveryDeductionPercent(Json state, String source, {String? day}) =>
    feeAt(feeSchedule(state, source), day ?? istanbulDay(DateTime.now()));

double? monthlyFee(Json state, String source, String month) {
  final rates = feeSchedule(state, source);
  final first = feeAt(rates, '$month-01');
  if (rates.entries.any((e) => e.key.startsWith('$month-') && e.value != first)) return null;
  return first;
}

void addFee(Json db, String source, String day, double rate) {
  if (!deliverySources.contains(source) || !validManualSalesDay(day) ||
      !rate.isFinite || rate < 0 || rate > 100) {
    throw const FormatException('Geçerli tarih ve oran girin.');
  }
  final settings = db.putIfAbsent('settings', () => <String,dynamic>{}) as Map;
  final rates = settings.putIfAbsent('platformDeductionRates', () => <String,dynamic>{}) as Map;
  if (rates.containsKey('$source@$day')) {
    throw const FormatException('Bu tarihte zaten bir oran var.');
  }
  rates['$source@$day'] = rate;
}

/// Delivered, non-demo records only. POS order totals are not guaranteed to
/// equal the actual invoice base, so these are projections, not bank receipts.
List<DeliveryNetEstimate> deliveryNetEstimates(
  Json state,
  bool Function(String) inPeriod, {
  String source = 'Tümü',
  bool withDailyDeclarations = false,
}) {
  // Whole-day declarations (manual daily totals and imported platform
  // reports) replace that platform's API/POS orders for the day. Only for
  // whole-day periods (Raporlar); an hourly slice must not use them.
  final declared = <(String, String), Json>{};
  if (withDailyDeclarations) {
    for (final row in asMaps(state['manualDailyPlatformSales'])) {
      final s = row['source'], day = row['day'];
      if (s is! String || day is! String || row['voided'] == true ||
          !manualDailySources.contains(s) || !validManualSalesDay(day) ||
          row['grossCents'] is! int || declared.containsKey((s, day)) ||
          !inPeriod('${day}T09:00:00.000Z')) continue;
      declared[(s, day)] = row;
    }
  }
  final exact = <String, int>{for (final s in deliverySources) s: 0};
  final uncounted = <String>{}, withDeclaration = <String>{}, exactSources = <String>{};
  final totals = <String, int>{for (final s in deliverySources) s: 0};
  final counts = <String, int>{for (final s in deliverySources) s: 0};
  final schedules = {for (final s in deliverySources) s: feeSchedule(state,s)};
  final bases = {for (final s in deliverySources) s: <double?,int>{}};
  bool replaced(String s, Json order) {
    if (declared.isEmpty) return false;
    final date = DateTime.tryParse('${order['createdAt']}');
    return date != null && declared.containsKey((s, istanbulDay(date)));
  }
  void record(String s, int amount, Json order) {
    if (replaced(s, order)) return;
    final date = DateTime.tryParse('${order['createdAt']}');
    final rates = schedules[s]!;
    final rate = date == null ? rates[''] : feeAt(rates, istanbulDay(date));
    final groups = bases[s]!;
    groups[rate] = (groups[rate] ?? 0) + amount;
    totals[s] = totals[s]! + amount;
    counts[s] = counts[s]! + 1;
  }
  for (final o in asMaps(state['orders'])) {
    final s = (o['source'] ?? '').toString();
    if (s == 'Trendyol Go' || !totals.containsKey(s) ||
        o['cancelled'] == true || o['testPackage'] == true ||
        o['demoRemoteStatus'] != null || o['status'] != 'Delivered' ||
        !inPeriod((o['createdAt'] ?? '').toString())) continue;
    final snapshot = o['platformSnapshot'];
    // A partial restaurant cancel lowers the platform order (audit 2026-12-19).
    final amount = snapshot is Map && snapshot['orderTotal'] != null
        ? (cents(snapshot['orderTotal']) - cents(o['platformCancelledAmount'])).clamp(0, 1 << 52).toInt()
        : orderTotalCents(o);
    if (amount < 0) continue;
    record(s, amount, o);
  }
  final returned = tgoReturnedCents(state);
  for (final o in tgoOrders(state)) {
    if (!tgoCountsAsSale(o) ||
        !inPeriod((o['createdAt'] ?? '').toString())) continue;
    final amount = tgoSaleCents(o, returned);
    if (amount == null || amount < 0) continue;
    record('Trendyol Go', amount, o);
  }
  for (final entry in declared.entries) {
    final (s, day) = entry.key;
    if (!totals.containsKey(s)) continue;
    final row = entry.value;
    final gross = row['grossCents'] as int, count = row['orderCount'];
    final net = row['reportedNetCents'];
    totals[s] = totals[s]! + gross;
    if (count is int) {
      counts[s] = counts[s]! + count;
    } else {
      uncounted.add(s);
    }
    withDeclaration.add(s);
    if (net is int) {
      exact[s] = exact[s]! + gross - net;
      exactSources.add(s);
    } else {
      final rate = feeAt(schedules[s]!, day);
      bases[s]![rate] = (bases[s]![rate] ?? 0) + gross;
    }
  }
  return [
    for (final s in deliverySources)
      if (source == 'Tümü' || source == s)
        DeliveryNetEstimate(
          source: s,
          orderCount: counts[s]!,
          grossCents: totals[s]!,
          deductionPercent: bases[s]!.isEmpty ? deliveryDeductionPercent(state, s)
              : bases[s]!.length == 1 ? bases[s]!.keys.first : null,
          mixed: bases[s]!.length > 1 || exactSources.contains(s),
          periodFee: bases[s]!.containsKey(null) ? null : exact[s]! +
              bases[s]!.entries.fold<int>(0, (sum,e) => sum + (e.value * e.key! / 100).round()),
          manual: withDeclaration.contains(s),
          orderCountKnown: !uncounted.contains(s),
        ),
  ];
}


/// Local Windows daily gross declarations. A declaration replaces the
/// platform's gross for the entire Istanbul day; it is never an extra sale.
/// This is deliberately not projected to cloud until a typed contract exists.
const manualDailySources = ['Trendyol Go', 'Migros Yemek', 'Yemeksepeti'];

bool validManualSalesDay(String day) {
  final parsed = DateTime.tryParse(day);
  return RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day) &&
      parsed != null && parsed.toIso8601String().startsWith(day + 'T');
}

Json? manualDailyPlatformSale(Json state, String source, String day) =>
  asMaps(state['manualDailyPlatformSales']).where((r) =>
    r['source'] == source && r['day'] == day).firstOrNull;

bool hasManualDailySales(Json state, String day) =>
  asMaps(state['manualDailyPlatformSales']).any((r) =>
    r['day'] == day && r['voided'] != true);

/// Preserve previous values in history, including when the declaration is
/// withdrawn. A stale editor cannot overwrite a more recent declaration.
void saveManualDailyPlatformSale(Json state, {
  required String source, required String day, required int grossCents,
  int? orderCount, String? expectedUpdatedAt, bool withdraw = false,
  DateTime? now,
  int? reportedNetCents, List<Json>? importedOrders,
}) {
  final clock = (now ?? DateTime.now()).toUtc();
  if (!manualDailySources.contains(source) || !validManualSalesDay(day) ||
      day.compareTo(istanbulDay(clock)) > 0 || grossCents < 0 ||
      grossCents > 100000000000 ||
      (reportedNetCents != null && (reportedNetCents < 0 || reportedNetCents > grossCents)) || (orderCount != null &&
      (orderCount < 0 || orderCount > 1000000 || (grossCents > 0 && orderCount == 0)))) {
    throw const FormatException('Tarih, platform, tutar veya sipariş adedi geçersiz.');
  }
  final current = manualDailyPlatformSale(state, source, day);
  if (current?['updatedAt'] != expectedUpdatedAt) {
    throw const FormatException('Kayıt değişti. Pencereyi yeniden açın.');
  }
  if (withdraw && (current == null || current['voided'] == true)) {
    throw const FormatException('Aktif manuel kayıt bulunamadı.');
  }
  final stamp = clock.toIso8601String();
  final rows = state.putIfAbsent('manualDailyPlatformSales', () => <dynamic>[]) as List;
  final entry = <String, dynamic>{
    'source': source, 'day': day, 'grossCents': grossCents,
    'orderCount': orderCount,
    if (reportedNetCents != null) 'reportedNetCents': reportedNetCents,
    if (importedOrders != null) 'importedOrders': importedOrders,
    'createdAt': current?['createdAt'] ?? stamp,
    'updatedAt': stamp, 'voided': withdraw,
    'history': [
      ...asMaps(current?['history']),
      if (current != null) {
        'changedAt': stamp, 'grossCents': current['grossCents'],
        'orderCount': current['orderCount'],
        if (current.containsKey('reportedNetCents')) 'reportedNetCents': current['reportedNetCents'],
        if (current.containsKey('importedOrders')) 'importedOrders': current['importedOrders'],
        'voided': current['voided'] == true,
      },
    ],
  };
  if (current == null) {
    rows.add(entry);
  } else {
    final index = rows.indexWhere((r) => r is Map &&
      r['source'] == source && r['day'] == day);
    rows[index] = entry;
  }
}

/// Apply only to a complete day, not an hourly slice. Never use an API count
/// for a manual gross unless the operator independently supplied that count.
List<DeliveryNetEstimate> dashboardDeliveryEstimates(Json state, String day) {
  final automatic = deliveryNetEstimates(state, (stamp) {
    final date = DateTime.tryParse(stamp);
    return date != null && istanbulDay(date) == day;
  });
  return [
    for (final p in automatic)
      (() {
        final manual = manualDailyPlatformSale(state, p.source, day);
        final rate = deliveryDeductionPercent(state, p.source, day: day);
        if (manual == null || manual['voided'] == true) {
          return DeliveryNetEstimate(source: p.source, orderCount: p.orderCount,
            grossCents: p.grossCents, deductionPercent: rate);
        }
        final count = manual['orderCount'] as int?;
        return DeliveryNetEstimate(source: p.source,
          orderCount: count ?? 0, grossCents: manual['grossCents'] as int,
          deductionPercent: rate, manual: true,
          reportedNetCents: manual['reportedNetCents'] as int?,
          orderCountKnown: count != null);
      })(),
  ];
}


