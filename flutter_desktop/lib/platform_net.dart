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
    final records = _statementCsvRows(csv);
    if (records.length < 2 || records.length > 10001) {
      throw const FormatException('CSV başlığı veya satır sayısı geçersiz.');
    }
    final header = records.first.map((v) => v.trim()).toList();
    final compact = header.join(',') == 'date,time,id,gross_cents,net_cents,status,note';
    const nativeRequired = ['Sipariş No', 'Sipariş Durumu',
      'Siparişin Alındığı Zaman', 'Ara Toplam', 'Tahmini Kazanç'];
    if (!compact && (header.toSet().length != header.length ||
        !nativeRequired.every(header.contains))) {
      throw const FormatException('Yemeksepeti orderDetails CSV başlığı geçersiz.');
    }
    final days = <String, List<Json>>{};
    final ids = <String>{};
    final today = istanbulDay(now ?? DateTime.now());
    for (var i = 1; i < records.length; i++) {
      final line = i + 1;
      final row = records[i];
      if (row.length != header.length) throw FormatException('Satır $line: sütun sayısı geçersiz.');
      final parts = compact ? row.map((v) => v.trim()).toList()
          : _nativeStatementParts(header, row, line);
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
      final details = compact ? <String, dynamic>{} : _nativeStatementDetails(header, row);
      (days[day] ??= []).add({'id': id, 'time': time, 'grossCents': gross,
        'netCents': net, 'status': status, 'note': note,
        if (details.isNotEmpty) 'reportDetails': details});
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

/// Decode quoted CSV fields (including embedded commas, quotes and line breaks)
/// without treating unused provider columns as executable content or storing them.
List<List<String>> _statementCsvRows(String raw) {
  final csv = raw.startsWith('\uFEFF') ? raw.substring(1) : raw;
  final records = <List<String>>[];
  var row = <String>[];
  final value = StringBuffer();
  var quoted = false, closedQuote = false, started = false;
  void field() {
    row.add(value.toString());
    value.clear();
    closedQuote = false;
    started = false;
  }
  void record() {
    field();
    if (row.any((v) => v.trim().isNotEmpty)) records.add(row);
    row = <String>[];
  }
  for (var i = 0; i < csv.length; i++) {
    final ch = csv[i];
    if (quoted) {
      if (ch == '"') {
        if (i + 1 < csv.length && csv[i + 1] == '"') {
          value.write('"'); i++;
        } else {
          quoted = false; closedQuote = true;
        }
      } else {
        value.write(ch);
      }
    } else if (ch == ',' || ch == '\r' || ch == '\n') {
      if (ch == ',') {
        field();
      } else {
        if (ch == '\r' && i + 1 < csv.length && csv[i + 1] == '\n') i++;
        record();
      }
    } else if (ch == '"' && !started && !closedQuote) {
      started = true; quoted = true;
    } else {
      if (closedQuote || ch == '"') {
        throw const FormatException('CSV tırnak biçimi geçersiz.');
      }
      started = true;
      value.write(ch);
    }
  }
  if (quoted) throw const FormatException('CSV tırnak kapatılmamış.');
  if (started || closedQuote || row.isNotEmpty) record();
  return records;
}

/// The exported Turkish report uses decimal commas and optional grouping dots.
/// Do not use floating point or the payout column (a different concept).
int? _turkishReportCents(String text) {
  final v = text.trim();
  if (!RegExp(r'^(?:\d{1,9}|\d{1,3}(?:\.\d{3}){1,2})(?:,\d{1,2})?$').hasMatch(v)) return null;
  final parts = v.replaceAll('.', '').split(',');
  return int.parse(parts.first) * 100 +
    (parts.length == 2 ? int.parse(parts[1].padRight(2, '0')) : 0);
}

List<String> _nativeStatementParts(List<String> header, List<String> row, int line) {
  String col(String name) {
    final index = header.indexOf(name);
    return index < 0 ? '' : row[index].trim();
  }
  final stamp = col('Siparişin Alındığı Zaman');
  final match = RegExp(r'^(\d{4}-\d{2}-\d{2})[ T]((?:[01]\d|2[0-3]):[0-5]\d)(?::[0-5]\d)?$').firstMatch(stamp);
  final rawStatus = col('Sipariş Durumu');
  final status = rawStatus == 'Teslim Edildi' ? 'delivered'
      : rawStatus == 'İptal Edildi' ? 'cancelled' : '';
  final gross = _turkishReportCents(col('Ara Toplam'));
  final net = status == 'delivered' ? _turkishReportCents(col('Tahmini Kazanç')) : null;
  if (match == null || status.isEmpty || gross == null ||
      (status == 'delivered' && net == null)) {
    throw FormatException('Satır $line: tarih, tamamlanmış sipariş durumu veya tutar geçersiz.');
  }
  final waiting = _turkishReportCents(col('Sipariş Bekleme Gecikme Bedeli')) ?? 0;
  final cancellation = _turkishReportCents(col('Önlenebilir iptal ücreti')) ?? 0;
  return [match.group(1)!, match.group(2)!, col('Sipariş No'), '$gross',
    net?.toString() ?? '', status,
    status == 'cancelled' && cancellation > 0 ? 'preventable_cancel'
      : waiting > 0 ? 'waiting_fee' : ''];
}


/// Whitelist only order facts needed in the local archive. The product field
/// is preserved verbatim (provider quantities and options, not guessed lines).
/// Optional missing cells remain missing instead of inventing values.
Json _nativeStatementDetails(List<String> header, List<String> row) {
  final details = <String, dynamic>{};
  const columns = <String, String>{
    'products': 'Sipariş ürünleri',
    'deliveryType': 'Teslimat türü',
    'paymentType': 'Ödeme Türü',
    'paymentMethod': 'Ödeme Yöntemi',
    'acceptedAt': 'Kabul Edilme Zamanı',
    'readyAt': 'Hazır Olma Zamanı',
    'courierArrivedAt': 'Kuryenin Restorana Yaklaştığı Zaman',
    'deliveredAt': 'Teslim Edilme Zamanı',
    'cancelledAt': 'İptal Edilme Zamanı',
  };
  for (final entry in columns.entries) {
    final i = header.indexOf(entry.value);
    if (i >= 0 && row[i].trim().isNotEmpty) {
      details[entry.key] = row[i].trim();
    }
  }
  const moneyColumns = <String, String>{
    'commissionCents': 'Komisyon',
    'taxFeeCents': 'Vergi ücreti',
    'discountCents': 'Toplam indirim',
    'waitingFeeCents': 'Sipariş Bekleme Gecikme Bedeli',
    'cancellationFeeCents': 'Önlenebilir iptal ücreti',
  };
  for (final entry in moneyColumns.entries) {
    final i = header.indexOf(entry.value);
    final amount = i < 0 ? null : _turkishReportCents(row[i]);
    if (amount != null) details[entry.key] = amount;
  }
  return details;
}

/// Exclude one imported order from this local declaration, keeping the entire
/// preceding statement in history. Never touch live POS orders or payments.
void excludeImportedYemeksepetiOrder(Json state, {
  required String day, required String id, required String expectedUpdatedAt,
  DateTime? now,
}) {
  final declaration = manualDailyPlatformSale(state, 'Yemeksepeti', day);
  if (declaration == null || declaration['voided'] == true ||
      declaration['updatedAt'] != expectedUpdatedAt ||
      declaration['importedOrders'] is! List) {
    throw const FormatException('Kayıt değişti. Yeniden açın.');
  }
  final existing = asMaps(declaration['importedOrders']);
  if (existing.where((r) => r['id'] == id).length != 1) {
    throw const FormatException('Sipariş bulunamadı.');
  }
  final remaining = existing.where((r) => r['id'] != id).toList();
  final delivered = remaining.where((r) => r['status'] == 'delivered');
  saveManualDailyPlatformSale(state, source: 'Yemeksepeti', day: day,
    grossCents: delivered.fold<int>(0, (sum, r) => sum + (r['grossCents'] as int)),
    orderCount: delivered.length,
    reportedNetCents: delivered.fold<int>(0, (sum, r) => sum + (r['netCents'] as int)),
    importedOrders: remaining, expectedUpdatedAt: expectedUpdatedAt, now: now);
}
