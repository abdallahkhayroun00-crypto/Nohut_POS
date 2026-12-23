import 'campaign_menu.dart';
import 'order_reporting.dart';
import 'sold_out.dart';

import 'dart:convert';

typedef Json = Map<String, dynamic>;

/// Deep copy with exactly the JSON round-trip contract (string keys,
/// finite numbers, bool, null, String, List, Map) but without serializing
/// text: the old `jsonDecode(jsonEncode(..))` cost ~3 s at 50k orders.
/// Anything JSON could not encode still throws, as before.
Json copyJson(Json value) => _copyJsonValue(value) as Map<String, dynamic>;

Object? _copyJsonValue(Object? value) {
  if (value == null || value is String || value is bool || value is int) {
    return value;
  }
  if (value is double) {
    if (!value.isFinite) {
      throw JsonUnsupportedObjectError(value);
    }
    return value;
  }
  if (value is Map) {
    final out = <String, dynamic>{};
    for (final entry in value.entries) {
      final key = entry.key;
      if (key is! String) throw JsonUnsupportedObjectError(value);
      out[key] = _copyJsonValue(entry.value);
    }
    return out;
  }
  if (value is List) {
    return <dynamic>[for (final item in value) _copyJsonValue(item)];
  }
  // Same as jsonEncode: objects with toJson() are converted, others throw.
  try {
    return _copyJsonValue(jsonDecode(jsonEncode(value)));
  } on JsonUnsupportedObjectError {
    rethrow;
  }
}

List<Json> asMaps(Object? source) {
  if (source is! List) return <Json>[];
  return source
      .whereType<Map>()
      .map((m) => Map<String, dynamic>.from(m))
      .toList();
}

int cents(Object? value) {
  if (value is num) return (value * 100).round();
  return 0;
}

double fromCents(int value) => value / 100.0;

List<Json> activeLines(Json order) {
  return [
    for (final batch in asMaps(order['batches']))
      for (final line in asMaps(batch['lines']))
        if (line['voided'] != true && line['correction'] != true) line,
  ];
}

/// Sales ownership belongs to the employee who opened the order, even when
/// later batches were entered by somebody else (including the cashier PC).
/// Historical anonymous PC orders must never be credited to a guessed person.
String orderOwnerName(Json order) {
  final first = asMaps(order['batches']).firstOrNull;
  final staff = '${first?['staff'] ?? ''}'.trim();
  return staff.isEmpty || staff == 'Kasa (PC)' ? 'Atanmamış' : staff;
}

int orderTotalCents(Json order) {
  if (order['cancelled'] == true) return 0;
  // Platform orders have an authoritative net amount after discounts.
  if ((order['source'] == 'Yemeksepeti' || order['source'] == 'Trendyol Go') &&
      order['platformSnapshot'] is Map) {
    final snapshot = order['platformSnapshot'] as Map;
    final total = cents(snapshot['orderTotal']);
    final cancelled = cents(order['platformCancelledAmount']);
    return (total - cancelled).clamp(0, 1 << 55).toInt();
  }
  return orderGrossCents(order) - orderDiscountCents(order);
}

/// Sum of the bill's lines before any discount.
int orderGrossCents(Json order) => activeLines(order).fold<int>(0, (sum, row) {
      final quantity = row['qty'] is num ? (row['qty'] as num).toInt() : 0;
      return sum + cents(row['price']) * quantity;
    });

/// İndirim % on a Masa / Gel-Al bill (owner 2026-12-18): `order.discount`
/// `{percent, reason, by, at}`; the amount follows the current lines.
int orderDiscountPercent(Json order) {
  final d = order['discount'];
  if (d is! Map || !(order['source'] == 'Masa' || order['source'] == 'Gel-Al')) return 0;
  final p = d['percent'];
  return p is int && p > 0 && p <= 100 ? p : 0;
}

int orderDiscountCents(Json order) {
  final p = orderDiscountPercent(order);
  return p == 0 ? 0 : (orderGrossCents(order) * p / 100).round();
}

int orderPaidCents(Json order) {
  if ((order['source'] == 'Yemeksepeti' || order['source'] == 'Trendyol Go') &&
      order['platformCollection'] == 'Pending') {
    return 0;
  }
  final paid = asMaps(order['payments']).fold<int>(
    0,
    (sum, payment) =>
        sum +
        (payment['reversed'] == true
            ? 0
            : cents(payment['amount']) -
                  asMaps(
                    payment['refunds'],
                  ).fold<int>(0, (n, r) => n + cents(r['amount']))),
  );
  return paid +
      (['Yemeksepeti', 'Trendyol Go'].contains(order['source'])
          ? asMaps(
              order['platformAdjustments'],
            ).fold<int>(0, (n, a) => n + cents(a['amount']))
          : 0);
}

int orderDueCents(Json order) {
  if (order['cancelled'] == true) return 0;
  // Platform payment does not become a restaurant till receivable.
  if (order['source'] == 'Yemeksepeti' || order['source'] == 'Trendyol Go') {
    return 0;
  }
  final due = orderTotalCents(order) - orderPaidCents(order);
  return due > 0 ? due : 0;
}

int paymentGuestCents(Json p, int id) {
  if (p['reversed'] == true) return 0;
  if (p['guestCheckId'] == id) {
    return cents(p['amount']) -
        asMaps(p['refunds']).fold<int>(0, (n, r) => n + cents(r['amount']));
  }
  return asMaps(p['guestAllocations'])
      .where((a) => a['guestCheckId'] == id)
      .fold<int>(0, (n, a) => n + cents(a['amount']));
}

Json? activeTable(Json db, int table) {
  for (final order in asMaps(db['orders'])) {
    if (order['source'] == 'Masa' &&
        order['table'] == table &&
        order['closed'] != true &&
        order['cancelled'] != true &&
        order['tableReleased'] != true &&
        asMaps(order['batches']).isNotEmpty) {
      return order;
    }
  }
  return null;
}

String _clock(DateTime? at) => at == null ? nowTime() : istanbulStamp(at.toUtc().toIso8601String()).substring(11);

String nowTime() {
  // Restaurant timestamps always use Türkiye local time (UTC+03:00),
  // independent of the Windows user's regional timezone.
  final now = DateTime.now().toUtc().add(const Duration(hours: 3));
  return '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
}

/// Refuse inactive products even if a cashier kept an old composer open
/// while the QR catalog was updated in another window.
void validateVisibleProductLines(Json state, List<Json> lines) {
  final hiddenIds = asMaps(state['localMenu'])
      .where((p) => p['active'] == false && p['id'] is int)
      .map((p) => p['id'] as int)
      .toSet();
  final out = soldOutToday(state);
  for (final line in lines) {
    if (line['customItem'] != true && isSoldOut(out, {...line, 'id': line['productId']})) {
      throw FormatException('${line['name'] ?? 'Ürün'} bugün tükendi. Siparişten çıkarın.');
    }
    if (line['campaignId'] != null ||
        (line['productId'] is int && (line['productId'] as int) < 0))
      prepareCampaignLine(state, line);
    if (hiddenIds.contains(line['productId'])) {
      throw const FormatException(
        'Ürün artık satışta değil; menüyü yenileyin.',
      );
    }
  }
}

/// The cashier reviews a draft, never a historical price snapshot. Refuse
/// stale drafts after sync or a local price/availability change.
void validateCashierDraft(Json state, List<Json> lines) {
  for (final line in lines) {
    if (line['customItem'] != true) continue;
    final item = prepareInternalItem(state, line);
    line['productId'] = item['id'];
    line['name'] = line['productKey'] = item['name'];
    line['price'] = item['price'];
    line.remove('saveToMenu');
  }
  validateProductLines(lines);
  final menu = orderingProducts(state);
  for (final line in lines) {
    if (line['customItem'] == true) continue;
    final p = menu.where((p) => p['id'] == line['productId']).firstOrNull;
    if (p?['campaignId'] != null) {
      if (cents(p!['price']) != cents(line['basePrice'] ?? line['price']))
        throw const FormatException(
          'Kampanya fiyatı değişti; menüyü yenileyin',
        );
      final next = prepareCampaignLine(state, line);
      if (cents(line['price']) != cents(next['price']))
        throw const FormatException(
          'Kampanya fiyatı değişti; menüyü yenileyin',
        );
      line.addAll(next);
    }
    if (p == null ||
        p['active'] == false ||
        p['price'] is! num ||
        cents(p['price']) != cents(line['basePrice'] ?? line['price']) ||
        (line['adjustmentCents'] != null &&
            (line['adjustmentCents'] is! int ||
                cents(line['price']) !=
                    cents(line['basePrice']) +
                        (line['adjustmentCents'] as int) +
                        componentExtraCents(line)))) {
      throw const FormatException(
        'Menü fiyatı veya ürün durumu değişti. Güncel menüyü alın; sepetiniz korunuyor.',
      );
    }
  }
}

Json prepareInternalItem(Json state, Json line) {
  final name = line['name'];
  final price = line['price'];
  if (name is! String ||
      name.trim().isEmpty ||
      name.trim().length > 100 ||
      price is! num ||
      !price.isFinite ||
      price <= 0 ||
      price > 99999.99) {
    throw const FormatException(
      'Özel ürün adı ve birim fiyatını kontrol edin.',
    );
  }
  final label = name.trim().replaceAll(RegExp(r'\s+'), ' ');
  final amount = fromCents(cents(price));
  if (amount <= 0) throw const FormatException('Birim fiyat sıfır olamaz.');
  const customId = 2000000001;
  if (line['saveToMenu'] != true) {
    return {'id': customId, 'name': label, 'price': amount};
  }
  final products = state.putIfAbsent('internalMenu', () => <dynamic>[]) as List;
  final existing = asMaps(products)
      .where((p) => p['name'] == label && cents(p['price']) == cents(amount))
      .firstOrNull;
  if (existing != null) return existing;
  final id =
      asMaps(products).fold<int>(
        customId,
        (n, p) => (p['id'] as int) > n ? p['id'] as int : n,
      ) +
      1;
  final item = {
    'id': id,
    'name': label,
    'price': amount,
    'category': 'side',
    'active': true,
  };
  products.add(item);
  return item;
}

void queueLocalKitchen(Json state, Json order, Map batch) {
  if (state['settings']?['receiptPolicy'] == 'onPayment') return;
  // Owner decision 2026-11-29: nothing prints on its own. The ticket content is
  // kept and printed only when someone presses Fiş Yazdır (see requestKitchenPrint).
  (state['printJobs'] as List).add({
    'orderId': order['id'], 'batchId': batch['id'], 'state': 'Yazdırılmadı',
    'created': nowTime(), 'createdAt': DateTime.now().toUtc().toIso8601String(),
    // Immutable content: cancellation must not rewrite an accepted ticket.
    'snapshot': copyJson({
      'order': {
        for (final key in [
          'id',
          'dailyNumber',
          'numberDay',
          'source',
          'table',
          'createdAt',
          'pickupChannel',
        ])
          key: order[key],
        // Name and promised time only: the phone number never goes on paper.
        if (order['customer'] is Map)
          'customer': {
            'name': (order['customer'] as Map)['name'],
            'time': (order['customer'] as Map)['time'],
          },
      },
      'batch': batch,
    }),
  });
}

bool correctionKitchenJob(Json state, Map job) {
  final snapshot = job['snapshot'];
  final batch = snapshot is Map ? snapshot['batch'] : null;
  final source = batch is Map
      ? batch
      : asMaps(
          mutableOrder(state, job['orderId'] as int)?['batches'],
        ).where((b) => b['id'] == job['batchId']).firstOrNull;
  return source is Map &&
      asMaps(source['lines']).any((l) => l['correction'] == true);
}

/// Cancelled originals and platform jobs must never be requeued as local food.
/// Fiş Yazdır: the one way a stored order slip reaches the printer.
/// Idempotent per click: a job already waiting or being sent is left alone,
/// and an ambiguous earlier outcome needs the existing "check, then reprint" flow.
bool requestKitchenPrint(Json state, Map job, {String? by}) {
  if (job['kind'] == 'paymentReceipt') return false;
  const printable = {'Yazdırılmadı', 'Kuyruğa gönderildi', 'Yazdırılamadı'};
  if (!printable.contains(job['state'])) return false;
  job['state'] = 'Bekliyor';
  job['manualAt'] = DateTime.now().toUtc().toIso8601String();
  job['createdAt'] = job['manualAt'];
  job['error'] = '';
  if (by != null) job['requestedBy'] = by;
  return true;
}

bool canRequeueLocalKitchen(Json state, Map job) {
  final order = mutableOrder(state, job['orderId'] as int);
  return order != null &&
      ['Masa', 'Gel-Al'].contains(order['source']) &&
      job['state'] != 'Gönderiliyor' &&
      job['state'] != 'İptal' &&
      (order['cancelled'] != true || correctionKitchenJob(state, job));
}

Json newLocalOrder({
  required Json state,
  required String source,
  required List<Json> productLines,
  int? table,
  String pickupChannel = 'Tezgahtan',
  // Gel-Al only. 'Yerinde': eaten at the counter, so full payment is the
  // handover (Teslim Edildi) and the slip closes by itself. 'Paket' keeps
  // the manual Teslim Edildi step.
  String serviceMode = 'Paket',
  String cashier = 'Kasa (PC)',
  int? staffId,
  // Gel-Al name / phone / promised time (and saved-customer id). Applied
  // BEFORE the first Sipariş Fişi snapshot so the first ticket shows them.
  Map? customer,
  // A phone order written while this computer was off keeps its moment.
  DateTime? at,
}) {
  if (!['Masa', 'Gel-Al'].contains(source)) {
    throw const FormatException('Use platform integration for delivery');
  }
  if (source == 'Masa' && (table == null || table < 1 || table > 5)) {
    throw const FormatException('Masa 1–5');
  }
  if (productLines.isEmpty) throw const FormatException('Ürün seçin');
  validateProductLines(productLines);
  validateVisibleProductLines(state, productLines);
  if (source == 'Masa' && activeTable(state, table!) != null) {
    throw const FormatException('Masa dolu; mevcut hesaba ek sipariş ekleyin');
  }
  if (!['Tezgahtan', 'Telefon'].contains(pickupChannel)) {
    throw const FormatException('Telefon siparişleri yalnızca Gel-Al');
  }
  if (!['Paket', 'Yerinde'].contains(serviceMode)) {
    throw const FormatException('Servis türü Paket veya Yerinde olmalı');
  }
  final id = state['nextId'] as int;
  state['nextId'] = id + 1;
  final created = (at ?? DateTime.now()).toUtc().toIso8601String(), clock = _clock(at);
  final order = <String, dynamic>{
    'id': id,
    'source': source,
    'table': source == 'Masa' ? table : null,
    'created': clock,
    'createdAt': created,
    'closed': false,
    'serviceStatus': 'Hazırlanıyor',
    'pickupChannel': source == 'Gel-Al' ? pickupChannel : null,
    'serviceMode': source == 'Gel-Al' ? serviceMode : null,
    'customer': <String, dynamic>{
      'name': '',
      'phone': '',
      'time': '',
      if (source == 'Gel-Al' && customer != null)
        for (final entry in customer.entries)
          if (['id', 'name', 'phone', 'time'].contains(entry.key))
            '${entry.key}': entry.value is String
                ? (entry.value as String).trim()
                : entry.value,
    },
    'batches': [
      <String, dynamic>{
        'id': 1,
        'staff': cashier,
        'staffId': ?staffId,
        'time': clock,
        'createdAt': created,
        'lines': productLines,
      },
    ],
    'payments': <dynamic>[],
    'events': ['$clock · $cashier — Sipariş oluşturuldu'],
  };
  (state['orders'] as List).add(order);
  assignDailyNumbers(state);
  queueLocalKitchen(state, order, (order['batches'] as List).first as Map);
  return order;
}

void addOrderBatch(
  Json state,
  int orderId,
  List<Json> productLines, {
  String cashier = 'Kasa (PC)',
  int? staffId,
  DateTime? at,
}) {
  if (productLines.isEmpty) throw const FormatException('Ürün seçin');
  validateProductLines(productLines);
  validateVisibleProductLines(state, productLines);
  final order =
      mutableOrder(state, orderId) ??
      (throw const FormatException('Sipariş bulunamadı'));
  if (order['terminalPending'] != null)
    throw const FormatException('Terminal sonucu bekleniyor');
  if (order['closed'] == true || order['cancelled'] == true) {
    throw const FormatException('Hesap kapalı');
  }
  if (['Yemeksepeti', 'Trendyol Go'].contains(order['source'])) {
    throw const FormatException('Platform siparişine yerel ürün eklenemez');
  }
  final stamp = (at ?? DateTime.now()).toUtc().toIso8601String(), clock = _clock(at);
  final batches = order['batches'] as List;
  final nextBatchId =
      batches.fold<int>(0, (n, item) {
        final batch = item as Map;
        return (batch['id'] as int) > n ? batch['id'] as int : n;
      }) +
      1;
  batches.add({
    'id': nextBatchId,
    'staff': cashier,
    if (staffId != null) 'staffId': staffId,
    'time': clock,
    'createdAt': stamp,
    'lines': productLines,
  });
  (order['events'] as List).add('$clock · $cashier · Ek sipariş');
  order['serviceStatus'] = 'Hazırlanıyor';
  order['serviceStartedAt'] = stamp;
  order.remove('readyAt');
  order.remove('deliveredAt');
  queueLocalKitchen(state, order, batches.last as Map);
}

/// Use only when working with the actual JSON map inside a transaction.
/// Unlike asMaps (copying), this helper returns the mutable stored order.
Json? mutableOrder(Json data, int orderId) {
  for (final row in data['orders'] as List) {
    if (row is Map && row['id'] == orderId) {
      return row.cast<String, dynamic>();
    }
  }
  return null;
}

void recordPayment(
  Json order,
  int amountCents,
  String method, {
  int? receivedCents,
  int? guestId,
}) {
  if (!['Nakit', 'Kart'].contains(method)) {
    throw const FormatException('Ödeme yöntemi Nakit veya Kart olmalı');
  }
  if (order['closed'] == true || order['cancelled'] == true) {
    throw const FormatException('Hesap kapalı');
  }
  if (order['terminalPending'] != null)
    throw const FormatException('Terminal işlemi bekleniyor');
  final due = orderDueCents(order);
  final guests = asMaps(order['guestChecks']);
  if (guests.isNotEmpty) {
    final unmatched = asMaps(order['payments'])
        .where((p) => p['guestCheckId'] == null && p['reversed'] != true)
        .fold<int>(
          0,
          (n, p) =>
              n +
              cents(p['amount']) -
              asMaps(
                p['refunds'],
              ).fold<int>(0, (v, r) => v + cents(r['amount'])) -
              asMaps(
                p['guestAllocations'],
              ).fold<int>(0, (v, a) => v + cents(a['amount'])),
        );
    if (unmatched > 0) {
      throw const FormatException('Önce geçmiş tahsilatı kişilere eşleştirin');
    }
    final guest = guests.where((g) => g['id'] == guestId).firstOrNull;
    if (guest == null) throw const FormatException('Kişi hesabını seçin');
    final allocation = asMaps(
      guest['allocations'],
    ).fold<int>(0, (n, a) => n + (a['cents'] as int));
    final paid = asMaps(
      order['payments'],
    ).fold<int>(0, (n, p) => n + paymentGuestCents(p, guestId!));
    if (amountCents > allocation - paid) {
      throw const FormatException('Kişi bakiyesi aşıldı');
    }
  }
  if (amountCents <= 0 || amountCents > due) {
    throw const FormatException('Geçersiz ödeme tutarı');
  }
  if (method == 'Nakit' &&
      (receivedCents == null || receivedCents < amountCents)) {
    throw const FormatException('Alınan nakit tutarı yetersiz');
  }
  (order['payments'] as List).add({
    'createdAt': DateTime.now().toUtc().toIso8601String(),
    'method': method,
    'amount': fromCents(amountCents),
    'received': receivedCents == null ? null : fromCents(receivedCents),
    'change': receivedCents == null
        ? null
        : fromCents(receivedCents - amountCents),
    'time': nowTime(),
    'by': 'Kasa (PC)',
    'guestCheckId': ?guestId,
  });
  (order['events'] as List).add(
    '${nowTime()} · Kasa (PC) · $method ${fromCents(amountCents)} TL',
  );
}

/// The money was taken on an earlier day but only written now (owner
/// 2026-12-23). The payments from index [first] on move to [day], so that
/// day's reports count them; the order keeps a note of when it was written.
/// Not before the order's own day and never in the future.
void backdatePayments(Json order, int first, String day, {DateTime? now}) {
  final clock = (now ?? DateTime.now()).toUtc();
  if (!validBusinessDate(day) || day.compareTo(istanbulDay(clock)) > 0 || day.compareTo(earliestPaymentDay(order)) < 0) {
    throw const FormatException('Ödeme tarihi sipariş tarihinden önce veya gelecekte olamaz');
  }
  if (day == istanbulDay(clock)) return;
  // Noon in Türkiye, but never earlier than the order itself on that day.
  var at = DateTime.parse('${day}T09:00:00.000Z');
  final opened = DateTime.tryParse('${order['createdAt']}')?.toUtc();
  if (opened != null && istanbulDay(opened) == day && !at.isAfter(opened)) at = opened.add(const Duration(milliseconds: 1));
  stampPayments(order, first, at);
  (order['events'] as List).add('Ödeme $day tarihine yazıldı · Kasa (PC) · ${clock.toIso8601String()}');
}

/// Payments [first]… of [order] were taken at [at], not now.
void stampPayments(Json order, int first, DateTime at) {
  final opened = DateTime.tryParse('${order['createdAt']}')?.toUtc();
  final t = opened != null && !at.toUtc().isAfter(opened) ? opened.add(const Duration(milliseconds: 1)) : at.toUtc();
  for (final p in (order['payments'] as List? ?? const []).skip(first)) {
    (p as Map)['createdAt'] = t.toIso8601String();
    p['time'] = istanbulStamp(t.toIso8601String()).substring(11);
  }
}

/// An open account can carry an earlier day than the moment it was typed in.
String earliestPaymentDay(Map order) {
  final opened = DateTime.tryParse('${order['createdAt']}');
  final created = opened == null ? '2000-01-01' : istanbulDay(opened);
  final account = '${order['accountDate'] ?? ''}';
  return validBusinessDate(account) && account.compareTo(created) < 0 ? account : created;
}

void validateProductLines(List<Json> lines) {
  if (lines.isEmpty || lines.length > 200)
    throw const FormatException('1–200 ürün satırı seçin');
  for (final l in lines) {
    if (l['qty'] is! int ||
        (l['qty'] as int) < 1 ||
        (l['qty'] as int) > 1000 ||
        l['price'] is! num ||
        !(l['price'] as num).isFinite ||
        (l['price'] as num) < 0) {
      throw const FormatException('Ürün adedi / fiyatı geçersiz');
    }
    if ((l['note'] != null &&
            (l['note'] is! String || (l['note'] as String).length > 500)) ||
        (l['removed'] != null &&
            (l['removed'] is! List ||
                (l['removed'] as List).length > 50 ||
                (l['removed'] as List).any(
                  (x) => x is! String || x.length > 100,
                )))) {
      throw const FormatException(
        'Not en fazla 500 karakter; malzeme listesi geçersiz.',
      );
    }
  }
}

void closeLocalTable(Json order) {
  if (order['terminalPending'] != null)
    throw const FormatException('Terminal sonucu bekleniyor');
  if (order['closed'] == true || order['cancelled'] == true)
    throw const FormatException('Hesap zaten kapalı');
  if (order['source'] != 'Masa') throw const FormatException('Yalnız masa hesabı kapatılır');
  if (orderDueCents(order) != 0) {
    throw const FormatException('Önce kalan hesabı kapatın');
  }
  order['closed'] = true;
  order['tableReleased'] = true;
  order['closedAt'] = DateTime.now().toUtc().toIso8601String();
  (order['events'] as List).add('${nowTime()} · Kasa (PC) · Masa kapatıldı');
}

String formatTry(int amount) {
  final absolute = amount.abs();
  final whole = (absolute ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => '.',
  );
  return '${amount < 0 ? '-' : ''}$whole,${(absolute % 100).toString().padLeft(2, '0')} ₺';
}

