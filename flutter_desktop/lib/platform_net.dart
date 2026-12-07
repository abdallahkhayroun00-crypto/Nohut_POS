import 'dart:convert';

import 'pos_logic.dart';
import 'order_reporting.dart' show istanbulDay;
import 'trendyol_go_readonly.dart';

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
    this.reportedNetCents,
    this.orderCountKnown = true,
  });
  final String source;
  final int orderCount, grossCents;
  final bool manual, orderCountKnown;
  final int? reportedNetCents;
  /// Effective *total invoice deduction*, inclusive of any fee VAT.
  /// Null means unverified; zero is a deliberate zero-fee setting.
  final double? deductionPercent;

  double? get effectiveDeductionPercent => reportedNetCents == null
      ? deductionPercent : grossCents == 0 ? null
      : (grossCents - reportedNetCents!) * 100 / grossCents;

  int? get deductionCents => reportedNetCents != null
      ? grossCents - reportedNetCents! : deductionPercent == null ? null :
      (grossCents * deductionPercent! / 100).round();
  int? get estimatedNetCents => deductionCents == null
      ? null : grossCents - deductionCents!;
}

double? deliveryDeductionPercent(Json state, String source) {
  final settings = state['settings'];
  final rates = settings is Map ? settings['platformDeductionRates'] : null;
  final rate = rates is Map ? rates[source] : null;
  if (rate is! num) return null;
  final pct = rate.toDouble();
  return pct.isFinite && pct >= 0 && pct <= 100 ? pct : null;
}

/// Delivered, non-demo records only. POS order totals are not guaranteed to
/// equal the actual invoice base, so these are projections, not bank receipts.
List<DeliveryNetEstimate> deliveryNetEstimates(
  Json state,
  bool Function(String) inPeriod, {
  String source = 'Tümü',
}) {
  final totals = <String, int>{for (final s in deliverySources) s: 0};
  final counts = <String, int>{for (final s in deliverySources) s: 0};
  for (final o in asMaps(state['orders'])) {
    final s = (o['source'] ?? '').toString();
    if (s == 'Trendyol Go' || !totals.containsKey(s) ||
        o['cancelled'] == true || o['testPackage'] == true ||
        o['demoRemoteStatus'] != null || o['status'] != 'Delivered' ||
        !inPeriod((o['createdAt'] ?? '').toString())) continue;
    final snapshot = o['platformSnapshot'];
    final amount = snapshot is Map && snapshot['orderTotal'] != null
        ? cents(snapshot['orderTotal']) : orderTotalCents(o);
    if (amount < 0) continue;
    totals[s] = totals[s]! + amount;
    counts[s] = counts[s]! + 1;
  }
  for (final o in tgoOrders(state)) {
    if (!tgoCountsAsSale(o) ||
        !inPeriod((o['createdAt'] ?? '').toString())) continue;
    final amount = o['totalCents'];
    if (amount is! int || amount < 0) continue;
    totals['Trendyol Go'] = totals['Trendyol Go']! + amount;
    counts['Trendyol Go'] = counts['Trendyol Go']! + 1;
  }
  return [
    for (final s in deliverySources)
      if (source == 'Tümü' || source == s)
        DeliveryNetEstimate(
          source: s,
          orderCount: counts[s]!,
          grossCents: totals[s]!,
          deductionPercent: deliveryDeductionPercent(state, s),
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
        if (manual == null || manual['voided'] == true) return p;
        final count = manual['orderCount'] as int?;
        return DeliveryNetEstimate(source: p.source,
          orderCount: count ?? 0, grossCents: manual['grossCents'] as int,
          deductionPercent: p.deductionPercent, manual: true,
          reportedNetCents: manual['reportedNetCents'] as int?,
          orderCountKnown: count != null);
      })(),
  ];
}


/// Complete Istanbul-day statements, local overview only; never fabricates
/// POS orders, ledger entries, bank settlements or cloud records.
class YemeksepetiStatement {
  YemeksepetiStatement._(this.days);
  final Map<String, List<Json>> days;
  Iterable<Json> get rows => days.values.expand((day) => day);
  Iterable<Json> get delivered => rows.where((r) => r['status'] == 'delivered');
  int get grossCents => delivered.fold<int>(0, (sum, r) => sum + (r['grossCents'] as int));
  int get netCents => delivered.fold<int>(0, (sum, r) => sum + (r['netCents'] as int));

  static YemeksepetiStatement parse(String csv, {DateTime? now}) {
    final lines = const LineSplitter().convert(csv.trim().replaceFirst('\uFEFF', ''));
    if (lines.length < 2 || lines.length > 10001 ||
        lines.first.trim() != 'date,time,id,gross_cents,net_cents,status,note') {
      throw const FormatException('CSV başlığı veya satır sayısı geçersiz.');
    }
    final days = <String, List<Json>>{};
    final ids = <String>{};
    final today = istanbulDay(now ?? DateTime.now());
    for (var i = 1; i < lines.length; i++) {
      final parts = lines[i].trim().split(',');
      final line = i + 1;
      if (parts.length != 7) throw FormatException('Satır $line: sütun sayısı geçersiz.');
      final day = parts[0], time = parts[1], id = parts[2], status = parts[5], note = parts[6];
      final gross = int.tryParse(parts[3]), net = int.tryParse(parts[4]);
      if (!validManualSalesDay(day) || day.compareTo(today) > 0 ||
          !RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(time) ||
          !RegExp(r'^[a-zA-Z0-9-]{1,80}$').hasMatch(id) || !ids.add(id) ||
          gross == null || gross < 0 || gross > 100000000000 ||
          !['delivered', 'cancelled'].contains(status) ||
          (status == 'delivered' && (net == null || net < 0 || net > gross)) ||
          (status == 'cancelled' && parts[4].isNotEmpty) ||
          !['', 'waiting_fee', 'preventable_cancel'].contains(note)) {
        throw FormatException('Satır $line: geçersiz veya yinelenen sipariş.');
      }
      (days[day] ??= []).add({'id': id, 'time': time, 'grossCents': gross,
        'netCents': net, 'status': status, 'note': note});
    }
    for (final day in days.values) {
      day.sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
    }
    return YemeksepetiStatement._(days);
  }

  String snapshot(Json state) => jsonEncode([
    for (final day in days.keys) manualDailyPlatformSale(state, 'Yemeksepeti', day),
  ]);

  int existingDays(Json state) => days.keys.where((day) {
    final existing = manualDailyPlatformSale(state, 'Yemeksepeti', day);
    return existing != null && existing['voided'] != true &&
        jsonEncode(existing['importedOrders']) != jsonEncode(days[day]);
  }).length;

  /// Atomic update of declarations; identical repeat imports do not add sales.
  void apply(Json state, {required String expectedSnapshot,
      bool replaceExisting = false, DateTime? now}) {
    if (snapshot(state) != expectedSnapshot) {
      throw const FormatException('Kayıtlar değişti. Önizlemeyi yenileyin.');
    }
    if (!replaceExisting && existingDays(state) > 0) {
      throw const FormatException('Mevcut günlük kayıtlar için onay gerekli.');
    }
    final importedIds = rows.map((r) => r['id']).toSet();
    for (final previous in asMaps(state['manualDailyPlatformSales'])) {
      if (previous['source'] != 'Yemeksepeti' || previous['voided'] == true ||
          days.containsKey(previous['day'])) continue;
      if (asMaps(previous['importedOrders']).any((r) => importedIds.contains(r['id']))) {
        throw const FormatException('Bir sipariş başka bir günde zaten kayıtlı.');
      }
    }
    final draft = <String, dynamic>{
      'manualDailyPlatformSales': [...asMaps(state['manualDailyPlatformSales'])],
    };
    for (final entry in days.entries) {
      final current = manualDailyPlatformSale(draft, 'Yemeksepeti', entry.key);
      if (current != null && current['voided'] != true &&
          jsonEncode(current['importedOrders']) == jsonEncode(entry.value)) continue;
      final delivered = entry.value.where((r) => r['status'] == 'delivered');
      final gross = delivered.fold<int>(0, (sum, r) => sum + (r['grossCents'] as int));
      final net = delivered.fold<int>(0, (sum, r) => sum + (r['netCents'] as int));
      saveManualDailyPlatformSale(draft, source: 'Yemeksepeti', day: entry.key,
        grossCents: gross, orderCount: delivered.length, reportedNetCents: net,
        importedOrders: entry.value, expectedUpdatedAt: current?['updatedAt'] as String?,
        now: now);
    }
    state['manualDailyPlatformSales'] = draft['manualDailyPlatformSales'];
  }
}
