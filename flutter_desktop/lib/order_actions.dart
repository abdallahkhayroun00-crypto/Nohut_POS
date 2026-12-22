import 'package:nohut_core/dish_options.dart';

import 'pos_logic.dart';
import 'campaign_menu.dart';
import 'operations.dart';
import 'product_customization.dart';

export 'operations.dart' show recordMixedPayment, recordProductPayment;

/// Applied only inside revision-checked SQLite commands.
void editLocalLine(
  Json order,
  String key,
  int quantity,
  String note,
  List<String> removed,
  String by, {
  int? adjustmentCents,
  Object? components,
}) {
  requireLocal(order);
  requireOpen(order);
  if (quantity < 0 ||
      quantity > 1000 ||
      note.length > 500 ||
      removed.length > 50 ||
      removed.any((s) => s.length > 100)) {
    throw const FormatException('Adet / not / malzeme geçersiz');
  }
  final parts = key.split(':');
  if (parts.length != 2) throw const FormatException('Ürün satırı geçersiz');
  final batch = (order['batches'] as List)
      .whereType<Map>()
      .where((b) => '${b['id']}' == parts[0])
      .firstOrNull;
  final index = int.tryParse(parts[1]);
  if (batch == null ||
      index == null ||
      index < 0 ||
      index >= (batch['lines'] as List).length)
    throw const FormatException('Ürün bulunamadı');
  final line = (batch['lines'] as List)[index] as Map;
  if (line['voided'] == true || line['correction'] == true)
    throw const FormatException('Ürün iptal edilmiş');
  final customized = Map<String, dynamic>.from(line);
  if (line['campaignId'] != null) {
    customized['components'] = mergeCampaignComponents(
      asMaps(line['components']),
      components,
    );
  } else if (components != null &&
      (components is! List || components.isNotEmpty)) {
    throw const FormatException('Ürün kampanya değil');
  }
  // "Yarım porsiyon" and "İndirim %" are in the note, so a phone needs no
  // price; taking them out of the note brings the full price back.
  final price = priceOfNote(note), before = priceOfNote('${line['note'] ?? ''}');
  applyLineCustomization(
    customized,
    price.changesPrice ? price.delta(cents(line['basePrice'] ?? line['price']))
        : adjustmentCents ?? (before.changesPrice ? 0 : line['adjustmentCents'] as int? ?? 0),
    note,
    removed,
  );
  final previous = line['qty'] as int,
      nextTotal =
          orderTotalCents(order) -
          cents(line['price']) * previous +
          cents(customized['price']) * quantity;
  if (nextTotal < orderPaidCents(order) ||
      allocatedTo(order, key) > cents(customized['price']) * quantity) {
    throw const FormatException(
      'Önce fazla tahsilatı iade edin veya kişi payını azaltın',
    );
  }
  (order.putIfAbsent('lineEdits', () => <dynamic>[]) as List).add({
    'key': key,
    'before': copyJson(Map<String, dynamic>.from(line)),
    'by': by,
    'at': utcNow(),
  });
  line.addAll(customized);
  line['qty'] = quantity;
  line['voided'] = quantity == 0;
  line['note'] = note;
  line['removed'] = removed;
  if (quantity > previous) {
    order['serviceStatus'] = 'Hazırlanıyor';
    order['serviceStartedAt'] = utcNow();
    order.remove('readyAt');
    order.remove('deliveredAt');
  }
  (order['events'] as List).add(
    '${utcNow()} · $by · ${line['name']} $previous → $quantity · $note',
  );
}

/// İndirim on chosen products only (owner 2026-12-22). `percent` 0 takes it
/// off again. Same rules as the discount on the whole bill.
void applyProductDiscount(Json order, Set<String> keys, int percent, String reason, {required String by}) {
  requireLocal(order);
  requireOpen(order);
  if (percent < 0 || percent > 100 || keys.isEmpty) throw const FormatException('Ürün ve indirim yüzdesi seçin');
  final why = reason.trim();
  if (percent > 0 && (why.length < 2 || why.length > 120)) throw const FormatException('İndirim nedeni yazın');
  if (asMaps(order['payments']).any((p) => paymentNetCents(p) > 0)) {
    throw const FormatException('Ödeme alınmış hesapta indirim değiştirilemez');
  }
  if (asMaps(order['guestChecks']).isNotEmpty) {
    throw const FormatException('Hesap kişilere bölünmüş; önce bölmeyi sıfırlayın');
  }
  final lines = {for (final l in checkLines(order)) l.key: l.line};
  for (final key in keys) {
    final line = lines[key] ?? (throw const FormatException('Ürün bulunamadı'));
    final note = '${line['note'] ?? ''}', price = priceOfNote(note);
    if (!price.changesPrice && (line['adjustmentCents'] as int? ?? 0) != 0) {
      throw FormatException('${line['name']}: fiyatı elle değiştirilmiş; Ürünleri Düzenle’den düzeltin');
    }
    // A reason already on the line belongs to the previous discount.
    final free = percent > 0 && !price.text.contains(why) ? [why, if (price.text.isNotEmpty) price.text].join(' · ') : price.text;
    editLocalLine(order, key, line['qty'] as int,
        noteWithSpice(PriceNote(half: price.half, cut: percent, text: free).full, spiceOf(note)),
        (line['removed'] as List? ?? const []).cast<String>(), by);
  }
}

void moveLocalTable(Json state, Json order, int table, String by) {
  requireLocal(order);
  requireOpen(order);
  if (order['source'] != 'Masa' || table < 1 || table > 5)
    throw const FormatException('Masa 1–5 seçin');
  final occupied = activeTable(state, table);
  if (occupied != null && occupied['id'] != order['id'])
    throw const FormatException('Hedef masa dolu; hesaplar birleştirilmedi');
  final previous = order['table'];
  order['table'] = table;
  (order['events'] as List).add('${utcNow()} · $by · Masa $previous → $table');
}

void closeLocalOrder(Json order) {
  requireLocal(order);
  requireOpen(order);
  if (orderDueCents(order) > 0)
    throw const FormatException('Önce kalan hesabı ödeyin');
  order['closed'] = true;
  order['tableReleased'] = true;
  order['closedAt'] = utcNow();
  (order['events'] as List).add('${utcNow()} · Hesap kapatıldı');
}

void queuePaymentReceipt(
  Json state,
  Json order, {
  required String requestId,
  String? receipt,
  bool allowUnpaid = false,
  String? language,
}) {
  requireLocal(order);
  if (!allowUnpaid && orderPaidCents(order) <= 0)
    throw const FormatException('Önce ödeme kaydedin');
  final jobs = state['printJobs'] as List;
  if (jobs.whereType<Map>().any((j) => j['receiptRequestId'] == requestId))
    return;
  jobs.add({
    'orderId': order['id'],
    'batchId':
        jobs.whereType<Map>().fold<int>(
          0,
          (n, j) => j['batchId'] is int && (j['batchId'] as int) < n
              ? j['batchId'] as int
              : n,
        ) -
        1,
    'kind': 'paymentReceipt',
    'receiptRequestId': requestId,
    'state': 'Bekliyor',
    'createdAt': utcNow(),
    'created': nowTime(),
    'text': receipt ?? billText(order),
    'language': ?language,
  });
}

void recordStaffNotice(
  Json state,
  Json order,
  String id,
  String staff,
  String action,
) {
  final notices = state.putIfAbsent('staffNotices', () => <dynamic>[]) as List;
  notices.add({
    'id': id,
    'orderId': order['id'],
    'staff': staff,
    'action': action,
    'table': order['table'],
    'at': utcNow(),
  });
  if (notices.length > 100) notices.removeRange(0, notices.length - 100);
}
