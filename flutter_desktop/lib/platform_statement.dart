import 'dart:convert';

import 'order_reporting.dart' show istanbulDay;
import 'platform_net.dart';
import 'pos_logic.dart';

/// Platforms whose partner panel exports an order report the POS can import.
/// Trendyol Go is read live from its API and is not imported from files.
const statementSources = ['Yemeksepeti', 'Migros Yemek'];

/// Complete Istanbul-day order reports exported from a delivery platform's
/// partner panel (CSV). The POS keeps them as the platform's daily
/// declaration (`manualDailyPlatformSales`) plus the original order rows, so
/// Genel Bakış, the sales chart and Raporlar use the real gross and, when the
/// report has it, the platform's own net. Never creates POS orders, ledger
/// entries, prints, bank settlements or cloud records.
class PlatformStatement {
  PlatformStatement._(this.source, this.days, this.hasNet,
      {this.ownCourierOrders = 0, this.ownCourierRates = const {}});
  final String source;
  final Map<String, List<Json>> days;

  /// The report carried the platform's own net (e.g. Tahmini Kazanç).
  /// Without it, net stays the configured-rate estimate.
  final bool hasNet;

  /// Yemeksepeti "Restoran Teslimatlı" orders (our own courier). The report's
  /// Tahmini Kazanç only deducts the platform's side (about 15 %), not our
  /// courier, so their net uses the Finans Yemeksepeti rate of that day.
  final int ownCourierOrders;
  final Set<double> ownCourierRates;

  /// Own-courier orders kept at the report's net because Finans has no
  /// Yemeksepeti rate for their day.
  int ownCourierWithoutRate = 0;

  /// The file holds orders of the running day (owner 2026-12-23): its orders
  /// that are not finished yet are left out, and the day is imported again
  /// later. [todayTaken] are own-courier orders the panel keeps on "Alındı".
  String? today;
  int todayOpen = 0, todayTaken = 0;

  Iterable<Json> get rows => days.values.expand((day) => day);
  Iterable<Json> get delivered => rows.where((r) => r['status'] == 'delivered');
  int get grossCents =>
      delivered.fold<int>(0, (sum, r) => sum + (r['grossCents'] as int));
  int? get netCents => hasNet
      ? delivered.fold<int>(0, (sum, r) => sum + (r['netCents'] as int))
      : null;
  List<String> get sortedDays => days.keys.toList()..sort();

  static PlatformStatement parse(String csv,
      {required String source, DateTime? now,
      double? Function(String day)? ownCourierDeduction}) {
    if (!statementSources.contains(source)) {
      throw const FormatException('Bu platform için dosya aktarımı yok.');
    }
    final records = statementCsvRows(csv);
    if (records.length < 2) {
      throw const FormatException('Dosyada sipariş satırı yok.');
    }
    if (records.length > 10001) {
      throw const FormatException('Dosya en fazla 10.000 sipariş içerebilir.');
    }
    final header = records.first.map((v) => v.trim()).toList();
    final folded = header.map(_fold).toList();
    final compact =
        header.join(',') == 'date,time,id,gross_cents,net_cents,status,note';
    int col(List<String> names) {
      for (final name in names) {
        final i = folded.indexOf(name);
        if (i >= 0) return i;
      }
      return -1;
    }

    final idCol = compact ? 2 : col(_idColumns);
    final timeCol = compact ? 1 : col(_timeColumns);
    final clockCol = compact ? -1 : col(_clockColumns);
    final statusCol = compact ? 5 : col(_statusColumns);
    final grossCol = compact ? 3 : col(_grossColumns);
    final netCol = compact ? 4 : col(_netColumns);
    final missing = [
      if (idCol < 0) 'Sipariş No',
      if (timeCol < 0) 'Sipariş Tarihi',
      if (statusCol < 0) 'Sipariş Durumu',
      if (grossCol < 0) 'Tutar (Ara Toplam)',
    ];
    if (missing.isNotEmpty) {
      throw FormatException(
          '$source raporunda gerekli sütun bulunamadı: ${missing.join(', ')}. '
          'Partner panelinden sipariş raporunu CSV olarak indirin.');
    }
    final hasNet = netCol >= 0;
    final deliveryCol = compact ? -1 : col(const ['teslimatturu', 'teslimattipi', 'deliverytype']);
    var ownCourier = 0, ownCourierMissing = 0, open = 0, taken = 0, sawToday = false;
    final ownRates = <double>{};
    final days = <String, List<Json>>{};
    final ids = <String>{};
    final today = istanbulDay(now ?? DateTime.now());
    for (var i = 1; i < records.length; i++) {
      final line = i + 1;
      final row = records[i];
      if (row.length != header.length) {
        throw FormatException('Satır $line: sütun sayısı başlıkla uyuşmuyor.');
      }
      String cell(int index) => index < 0 ? '' : row[index].trim();
      final id = cell(idCol);
      if (!RegExp(r'^[\p{L}\p{N}_#./-]{1,80}$', unicode: true).hasMatch(id)) {
        throw FormatException('Satır $line: sipariş no geçersiz.');
      }
      if (!ids.add(id)) {
        throw FormatException('Satır $line: $id dosyada iki kez var.');
      }
      final when = compact
          ? (cell(0), cell(1))
          : _istanbulStamp(cell(timeCol), clockCol < 0 ? '' : cell(clockCol));
      if (when == null || !validManualSalesDay(when.$1) ||
          !RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(when.$2)) {
        throw FormatException('Satır $line: tarih/saat okunamadı (${cell(timeCol)}).');
      }
      if (when.$1.compareTo(today) > 0) {
        throw FormatException('Satır $line: ileri tarihli sipariş.');
      }
      var status = compact ? cell(statusCol) : _status(cell(statusCol));
      // Yemeksepeti "Restoran Teslimatlı" orders stay "Alındı" in the panel
      // even after the restaurant delivered them. On a closed (past) day they
      // are completed sales. Today only our own courier's orders count, the
      // panel never closes those; the others are still on their way.
      final isToday = when.$1 == today;
      sawToday |= isToday;
      if (!compact && status.isEmpty) {
        final received = _fold(cell(statusCol)) == 'alindi';
        if (received && (!isToday || _fold(cell(deliveryCol)) == 'restoranteslimatli')) {
          status = 'delivered';
          if (isToday) taken++;
        } else if (isToday && cell(statusCol).isNotEmpty) {
          open++;
          continue;
        }
      }
      if (status != 'delivered' && status != 'cancelled') {
        throw FormatException(
            'Satır $line: "${cell(statusCol)}" tamamlanmış bir durum değil. '
            'Raporu gün kapandıktan sonra indirin.');
      }
      final gross = compact ? int.tryParse(cell(grossCol)) : reportCents(cell(grossCol));
      if (gross == null || gross > 100000000000) {
        throw FormatException('Satır $line: tutar okunamadı (${cell(grossCol)}).');
      }
      int? net;
      if (hasNet && status == 'delivered') {
        net = compact ? int.tryParse(cell(netCol)) : reportCents(cell(netCol));
        if (net == null) {
          throw FormatException('Satır $line: net tutar okunamadı (${cell(netCol)}).');
        }
        if (net > gross) {
          throw FormatException('Satır $line: net tutar brütten büyük olamaz.');
        }
        if (source == 'Yemeksepeti' && _fold(cell(deliveryCol)) == 'restoranteslimatli') {
          ownCourier++;
          final rate = ownCourierDeduction?.call(when.$1);
          if (rate != null && rate >= 0 && rate <= 100) {
            ownRates.add(rate);
            net = gross - (gross * rate / 100).round();
          } else {
            ownCourierMissing++;
          }
        }
      }
      if (compact && status == 'cancelled' && cell(netCol).isNotEmpty) {
        throw FormatException('Satır $line: iptal siparişin neti olamaz.');
      }
      final note = compact ? cell(6) : _note(header, row, status);
      if (!['', 'waiting_fee', 'preventable_cancel'].contains(note)) {
        throw FormatException('Satır $line: not geçersiz.');
      }
      final details = compact ? <String, dynamic>{} : _details(folded, row);
      (days[when.$1] ??= []).add({
        'id': id, 'time': when.$2, 'grossCents': gross,
        'netCents': net, 'status': status, 'note': note,
        if (details.isNotEmpty) 'reportDetails': details,
      });
    }
    if (days.isEmpty) {
      throw FormatException('Bugünün $open siparişi henüz tamamlanmadı. Teslim edildikten sonra yeniden aktarın.');
    }
    for (final day in days.values) {
      day.sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
    }
    return PlatformStatement._(source, days, hasNet,
        ownCourierOrders: ownCourier, ownCourierRates: ownRates)
      ..ownCourierWithoutRate = ownCourierMissing
      ..today = sawToday ? today : null
      ..todayOpen = open
      ..todayTaken = taken;
  }

  /// Migros Yemek partner panel "Geçmiş Siparişler" list copied as text
  /// (the panel has no CSV export). Each block is:
  ///   Sipariş No: / `id` / dd.mm.yyyy, HH:MM / Zincir… / Restoran… /
  ///   `products` / Tutar:`amount` TL / Kurye: …
  /// The list shows only completed orders, so every block is delivered. The
  /// panel shows no net, so net stays the Finans rate estimate.
  static PlatformStatement parseMigrosText(String text, {DateTime? now}) {
    final today = istanbulDay(now ?? DateTime.now());
    final blocks = text.replaceAll('\r', '').split(RegExp(r'Sipariş\s*No\s*:'));
    final days = <String, List<Json>>{};
    final ids = <String>{};
    var n = 0;
    for (final block in blocks.skip(1)) {
      n++;
      final lines = block.split('\n').map((l) => l.trim())
          .where((l) => l.isNotEmpty).toList();
      if (lines.length < 2) {
        throw FormatException('$n. sipariş okunamadı.');
      }
      final id = lines[0];
      if (!RegExp(r'^\d{4,20}$').hasMatch(id)) {
        throw FormatException('$n. sipariş: sipariş no geçersiz ($id).');
      }
      if (!ids.add(id)) {
        throw FormatException('$id metinde iki kez var.');
      }
      final m = RegExp(r'^(\d{2})\.(\d{2})\.(\d{4}),?\s+(\d{2}):(\d{2})$')
          .firstMatch(lines[1]);
      final day = m == null ? '' : '${m[3]}-${m[2]}-${m[1]}';
      final time = m == null ? '' : '${m[4]}:${m[5]}';
      if (m == null || !validManualSalesDay(day) ||
          !RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(time)) {
        throw FormatException('$id: tarih/saat okunamadı (${lines[1]}).');
      }
      if (day.compareTo(today) > 0) {
        throw FormatException('$id: ileri tarihli sipariş.');
      }
      final amountAt = lines.indexWhere((l) => RegExp(r'^Tutar\s*:').hasMatch(l));
      final gross = amountAt < 0 ? null
          : reportCents(lines[amountAt].replaceFirst(RegExp(r'^Tutar\s*:'), ''));
      if (gross == null || gross > 100000000000) {
        throw FormatException('$id: tutar okunamadı.');
      }
      final restaurantAt = lines.indexWhere((l) => l.startsWith('Restoran:'));
      final products = restaurantAt >= 0 && restaurantAt + 1 < amountAt
          ? lines.sublist(restaurantAt + 1, amountAt).join(', ') : '';
      (days[day] ??= []).add({
        'id': id, 'time': time, 'grossCents': gross, 'netCents': null,
        'status': 'delivered', 'note': '',
        if (products.isNotEmpty) 'reportDetails': {'products': products},
      });
    }
    if (days.isEmpty) {
      throw const FormatException('Metinde "Sipariş No:" ile başlayan sipariş yok.');
    }
    for (final day in days.values) {
      day.sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
    }
    return PlatformStatement._('Migros Yemek', days, false)
      ..today = days.containsKey(today) ? today : null;
  }

  String snapshot(Json state) => jsonEncode([
        for (final day in sortedDays) manualDailyPlatformSale(state, source, day),
      ]);

  bool _same(Json? existing, String day) =>
      existing != null && existing['voided'] != true &&
      jsonEncode(existing['importedOrders']) == jsonEncode(days[day]);

  /// Days that already have a different active declaration (manual entry or
  /// an earlier import). Replacing them needs explicit confirmation.
  int existingDays(Json state) => days.keys.where((day) {
        final existing = manualDailyPlatformSale(state, source, day);
        return existing != null && existing['voided'] != true &&
            !_same(existing, day) && !_grows(existing, day);
      }).length;

  /// A day imported while it was still running, now with all its earlier
  /// orders and more: the usual second import, nothing to ask.
  bool _grows(Json existing, String day) {
    if (!importedDuringDay(existing) || existing['importedOrders'] is! List) return false;
    final ids = {for (final r in days[day]!) r['id']};
    final had = {for (final r in asMaps(existing['importedOrders'])) r['id']};
    // An order the owner took out by hand must not come back unasked.
    final removed = {for (final h in asMaps(existing['history']))
      for (final r in asMaps(h['importedOrders'])) r['id']}.difference(had);
    return ids.containsAll(had) && removed.isEmpty;
  }

  /// Days that are already imported exactly like this (repeat import).
  int unchangedDays(Json state) => days.keys
      .where((day) => _same(manualDailyPlatformSale(state, source, day), day))
      .length;

  /// Atomic: either every day is written or nothing is. Identical repeat
  /// imports change nothing, so orders are never counted twice.
  void apply(Json state,
      {required String expectedSnapshot,
      bool replaceExisting = false,
      DateTime? now}) {
    if (snapshot(state) != expectedSnapshot) {
      throw const FormatException('Kayıtlar değişti. Dosyayı yeniden seçin.');
    }
    if (!replaceExisting && existingDays(state) > 0) {
      throw const FormatException('Mevcut günlük kayıtlar için onay gerekli.');
    }
    final importedIds = rows.map((r) => r['id']).toSet();
    for (final previous in asMaps(state['manualDailyPlatformSales'])) {
      if (previous['source'] != source || previous['voided'] == true ||
          days.containsKey(previous['day'])) continue;
      final clash = asMaps(previous['importedOrders'])
          .where((r) => importedIds.contains(r['id']));
      if (clash.isNotEmpty) {
        throw FormatException(
            '${clash.first['id']} siparişi ${previous['day']} gününde zaten kayıtlı.');
      }
    }
    final draft = <String, dynamic>{
      'manualDailyPlatformSales': [...asMaps(state['manualDailyPlatformSales'])],
    };
    for (final day in sortedDays) {
      final orders = days[day]!;
      final current = manualDailyPlatformSale(draft, source, day);
      if (_same(current, day)) continue;
      _saveDay(draft, source, day, orders, hasNet: hasNet,
          expectedUpdatedAt: current?['updatedAt'] as String?, now: now);
    }
    state['manualDailyPlatformSales'] = draft['manualDailyPlatformSales'];
  }
}

/// The report of [declaration]'s day was taken before that day was over.
bool importedDuringDay(Json declaration) {
  final at = DateTime.tryParse('${declaration['updatedAt']}');
  return declaration['voided'] != true && declaration['importedOrders'] is List &&
      at != null && istanbulDay(at) == declaration['day'];
}

/// Past days whose last import happened during the day, newest first.
List<String> unfinishedImportDays(Json state, String source, String businessDay) => [
  for (final d in asMaps(state['manualDailyPlatformSales']))
    if (d['source'] == source && '${d['day']}'.compareTo(businessDay) < 0 && importedDuringDay(d)) '${d['day']}',
]..sort((a, b) => b.compareTo(a));

void _saveDay(Json state, String source, String day, List<Json> orders,
    {required bool hasNet, String? expectedUpdatedAt, DateTime? now}) {
  final delivered = orders.where((r) => r['status'] == 'delivered');
  saveManualDailyPlatformSale(state,
      source: source, day: day,
      grossCents: delivered.fold<int>(0, (sum, r) => sum + (r['grossCents'] as int)),
      orderCount: delivered.length,
      reportedNetCents: hasNet
          ? delivered.fold<int>(0, (sum, r) => sum + (r['netCents'] as int))
          : null,
      importedOrders: orders, expectedUpdatedAt: expectedUpdatedAt, now: now);
}

/// Remove one imported order from the local declaration (e.g. a test order).
/// The previous declaration stays in history. Never touches live POS data.
void excludeImportedPlatformOrder(Json state,
    {required String source,
    required String day,
    required String id,
    required String expectedUpdatedAt,
    DateTime? now}) {
  final declaration = manualDailyPlatformSale(state, source, day);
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
  _saveDay(state, source, day, remaining,
      hasNet: declaration['reportedNetCents'] is int,
      expectedUpdatedAt: expectedUpdatedAt, now: now);
}

/// All active imported orders of a platform, newest first.
List<({String day, String stamp, Json row})> importedPlatformOrders(
    Json state, String source) {
  final rows = <({String day, String stamp, Json row})>[];
  for (final declaration in asMaps(state['manualDailyPlatformSales'])) {
    if (declaration['source'] != source || declaration['voided'] == true) continue;
    final day = declaration['day'], stamp = declaration['updatedAt'];
    if (day is! String || stamp is! String) continue;
    for (final row in asMaps(declaration['importedOrders'])) {
      rows.add((day: day, stamp: stamp, row: row));
    }
  }
  rows.sort((a, b) =>
      '${b.day} ${b.row['time']}'.compareTo('${a.day} ${a.row['time']}'));
  return rows;
}

String importedOrderProducts(Json row) {
  final details = row['reportDetails'];
  final products = details is Map ? details['products'] : null;
  return products is String ? products : '';
}

// ---------------------------------------------------------------- columns

/// Folded (lower case, Turkish letters to ASCII, no spaces/punctuation)
/// header names. Yemeksepeti `orderDetails` names first, then the names
/// used by Migros Yemek and other partner-panel exports.
const _idColumns = ['siparisno', 'siparisnumarasi', 'siparisid', 'siparis',
  'orderid', 'ordernumber', 'orderno', 'siparisnumara', 'siparisnosu'];
const _timeColumns = ['siparisinalindigizaman', 'siparistarihi',
  'siparistarihisaati', 'siparistarihvesaati', 'siparisolusturmatarihi',
  'olusturmatarihi', 'siparisverilmetarihi', 'siparisinverildigizaman',
  'siparisverilmezamani', 'siparisinalinmatarihi', 'tarih',
  'tarihsaat', 'orderdate', 'createdat', 'date'];
const _clockColumns = ['saat', 'siparissaati', 'time', 'siparisinsaati'];
const _statusColumns = ['siparisdurumu', 'durum', 'status', 'orderstatus',
  'siparisstatusu', 'durumu'];
const _grossColumns = ['aratoplam', 'siparistutari', 'toplamtutar',
  'sepettutari', 'bruttutar', 'brut', 'tutar', 'toplam', 'urunlertutari',
  'siparistoplami', 'totalamount', 'amount', 'satistutari'];
const _netColumns = ['tahminikazanc', 'restoranhakedisi', 'hakedis',
  'nethakedis', 'hakedistutari', 'nettutar', 'netkazanc', 'restorankazanci',
  'odenecektutar', 'restoranaodenecektutar', 'netamount', 'payout'];
const _productColumns = ['siparisurunleri', 'urunler', 'siparisicerigi',
  'siparisdetayi', 'urun', 'products', 'items'];

String _fold(String text) {
  const map = {'ı': 'i', 'İ': 'i', 'ş': 's', 'Ş': 's', 'ğ': 'g', 'Ğ': 'g',
    'ü': 'u', 'Ü': 'u', 'ö': 'o', 'Ö': 'o', 'ç': 'c', 'Ç': 'c', 'â': 'a',
    'î': 'i', 'û': 'u'};
  final buffer = StringBuffer();
  for (final ch in text.split('')) {
    buffer.write(map[ch] ?? ch.toLowerCase());
  }
  return buffer.toString().replaceAll(RegExp(r'[^a-z0-9]'), '');
}

String _status(String raw) {
  final s = _fold(raw);
  const delivered = {'teslimedildi', 'teslimedilen', 'tamamlandi',
    'tamamlanan', 'delivered', 'completed', 'basarili', 'teslim'};
  const cancelled = {'iptaledildi', 'iptal', 'iptaledilen', 'cancelled',
    'canceled', 'reddedildi', 'rejected', 'restoraniptali',
    'musteriiptali', 'iadeedildi', 'refunded'};
  if (delivered.contains(s)) return 'delivered';
  if (cancelled.contains(s) || s.startsWith('iptal')) return 'cancelled';
  return '';
}

String _note(List<String> header, List<String> row, String status) {
  int find(String name) => header.map(_fold).toList().indexOf(name);
  int? money(String name) {
    final i = find(name);
    return i < 0 ? null : reportCents(row[i]);
  }
  final waiting = money('siparisbeklemegecikmebedeli') ?? 0;
  final cancellation = money('onlenebiliriptalucreti') ?? 0;
  if (status == 'cancelled' && cancellation > 0) return 'preventable_cancel';
  return waiting > 0 ? 'waiting_fee' : '';
}

/// Whitelisted order facts kept locally for the archive. Products stay the
/// platform's own text (quantities/options), never guessed menu lines.
Json _details(List<String> folded, List<String> row) {
  final details = <String, dynamic>{};
  String? text(List<String> names) {
    for (final name in names) {
      final i = folded.indexOf(name);
      if (i >= 0 && row[i].trim().isNotEmpty) return row[i].trim();
    }
    return null;
  }
  const textColumns = <String, List<String>>{
    'products': _productColumns,
    'deliveryType': ['teslimatturu', 'teslimattipi', 'deliverytype'],
    'paymentType': ['odemeturu', 'odemetipi', 'paymenttype'],
    'paymentMethod': ['odemeyontemi', 'paymentmethod'],
    'acceptedAt': ['kabuledilmezamani', 'onayzamani'],
    'readyAt': ['hazirolmazamani', 'hazirlanmazamani'],
    'courierArrivedAt': ['kuryeninrestoranayaklastigizaman'],
    'deliveredAt': ['teslimedilmezamani', 'teslimzamani', 'teslimtarihi'],
    'cancelledAt': ['iptaledilmezamani', 'iptalzamani', 'iptaltarihi'],
  };
  for (final entry in textColumns.entries) {
    final value = text(entry.value);
    if (value != null) details[entry.key] = value;
  }
  const moneyColumns = <String, List<String>>{
    'commissionCents': ['komisyon', 'komisyontutari', 'komisyonbedeli'],
    'taxFeeCents': ['vergiucreti', 'kdv'],
    'discountCents': ['toplamindirim', 'indirim', 'indirimtutari'],
    'waitingFeeCents': ['siparisbeklemegecikmebedeli'],
    'cancellationFeeCents': ['onlenebiliriptalucreti'],
  };
  for (final entry in moneyColumns.entries) {
    final value = text(entry.value);
    final amount = value == null ? null : reportCents(value);
    if (amount != null) details[entry.key] = amount;
  }
  return details;
}

// ------------------------------------------------------------- formats

/// Amounts as Turkish reports write them, in integer kuruş, no floating
/// point: "1.580,00", "957,66", "1580.5", "1,580.00", "₺45", "45 TL".
/// Negative or malformed amounts return null.
int? reportCents(String text) {
  var v = text.replaceAll(RegExp(r'[\s\u00a0₺]|TL|TRY', caseSensitive: false), '');
  if (v.isEmpty || v.startsWith('-')) return null;
  String whole, fraction = '';
  final lastDot = v.lastIndexOf('.'), lastComma = v.lastIndexOf(',');
  final decimalAt = () {
    if (lastDot >= 0 && lastComma >= 0) return lastDot > lastComma ? lastDot : lastComma;
    final at = lastDot >= 0 ? lastDot : lastComma;
    if (at < 0) return -1;
    final sep = v[at];
    final groups = v.split(sep);
    // "1.234" / "1.234.567" are thousands; "12,5" / "12.50" are decimals.
    if (groups.length > 2 || v.length - at - 1 == 3) return -1;
    return at;
  }();
  if (decimalAt >= 0) {
    whole = v.substring(0, decimalAt);
    fraction = v.substring(decimalAt + 1);
  } else {
    whole = v;
  }
  final groupSep = decimalAt >= 0 ? (v[decimalAt] == ',' ? '.' : ',')
      : (lastDot >= 0 ? '.' : ',');
  if (whole.contains(groupSep)) {
    if (!RegExp('^\\d{1,3}(?:\\${groupSep}\\d{3})+\$').hasMatch(whole)) return null;
    whole = whole.replaceAll(groupSep, '');
  }
  if (!RegExp(r'^\d{1,11}$').hasMatch(whole) ||
      !RegExp(r'^\d{0,2}$').hasMatch(fraction)) {
    return null;
  }
  return int.parse(whole) * 100 +
      (fraction.isEmpty ? 0 : int.parse(fraction.padRight(2, '0')));
}

/// Istanbul (day, HH:mm) from report timestamps: ISO, "18.12.2026 14:32",
/// "18/12/2026 14:32:05", optionally with a separate time column. An
/// explicit UTC offset is converted; plain values are Istanbul wall time.
(String, String)? _istanbulStamp(String stamp, String clock) {
  final v = stamp.trim();
  final iso = RegExp(
          r'^(\d{4})-(\d{2})-(\d{2})(?:[ T](\d{1,2}):(\d{2})(?::\d{2}(?:\.\d+)?)?\s*(Z|[+-]\d{2}:?\d{2})?)?$')
      .firstMatch(v);
  final tr = RegExp(
          r'^(\d{1,2})[./-](\d{1,2})[./-](\d{4})(?:[ T](\d{1,2}):(\d{2})(?::\d{2})?)?$')
      .firstMatch(v);
  int? y, mo, d, h, mi;
  String? zone;
  if (iso != null) {
    y = int.parse(iso[1]!); mo = int.parse(iso[2]!); d = int.parse(iso[3]!);
    h = iso[4] == null ? null : int.parse(iso[4]!);
    mi = iso[5] == null ? null : int.parse(iso[5]!);
    zone = iso[6];
  } else if (tr != null) {
    d = int.parse(tr[1]!); mo = int.parse(tr[2]!); y = int.parse(tr[3]!);
    h = tr[4] == null ? null : int.parse(tr[4]!);
    mi = tr[5] == null ? null : int.parse(tr[5]!);
  } else {
    return null;
  }
  if (h == null) {
    final c = RegExp(r'^(\d{1,2}):(\d{2})(?::\d{2})?$').firstMatch(clock.trim());
    if (c == null) return null;
    h = int.parse(c[1]!); mi = int.parse(c[2]!);
  }
  if (mo < 1 || mo > 12 || d < 1 || d > 31 || h > 23 || mi! > 59) return null;
  var wall = DateTime.utc(y, mo, d, h, mi);
  if (wall.month != mo || wall.day != d) return null;
  if (zone != null) {
    final offset = zone == 'Z' ? Duration.zero : Duration(
        hours: int.parse(zone.substring(1, 3)),
        minutes: int.parse(zone.replaceAll(':', '').substring(3, 5)));
    final utc = zone.startsWith('-') ? wall.add(offset) : wall.subtract(offset);
    wall = utc.add(const Duration(hours: 3));
  }
  String two(int n) => n.toString().padLeft(2, '0');
  return ('${wall.year}-${two(wall.month)}-${two(wall.day)}',
      '${two(wall.hour)}:${two(wall.minute)}');
}

/// Quoted CSV (embedded separators, quotes, line breaks, BOM). The separator
/// is detected from the header: comma, semicolon (Turkish Excel) or tab.
List<List<String>> statementCsvRows(String raw) {
  final csv = raw.startsWith('\uFEFF') ? raw.substring(1) : raw;
  final firstLine = csv.split(RegExp(r'\r?\n')).first.replaceAll(RegExp(r'"[^"]*"'), '');
  final counts = {for (final s in [',', ';', '\t']) s: s.allMatches(firstLine).length};
  final sep = counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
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
          value.write('"');
          i++;
        } else {
          quoted = false;
          closedQuote = true;
        }
      } else {
        value.write(ch);
      }
    } else if (ch == sep) {
      field();
    } else if (ch == '\r' || ch == '\n') {
      if (ch == '\r' && i + 1 < csv.length && csv[i + 1] == '\n') i++;
      record();
    } else if (ch == '"' && !started && !closedQuote) {
      started = true;
      quoted = true;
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
