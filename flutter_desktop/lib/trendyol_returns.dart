/// Trendyol Go returns (İade), owner 2026-12-23. Read with the documented
/// `GET /integrator/claim/meal/suppliers/{supplierId}/claims`; nothing here
/// writes to the platform. The original order row is never changed: what a
/// return takes off a sale is worked out from these rows.
library;

import 'pos_logic.dart';
import 'trendyol_go_readonly.dart';

const tgoReturnsKey = 'trendyolGoReturns';

/// The partner panel counts down 24 hours. The API sends no deadline and its
/// document mentions 4 hours, so the first reminder comes before those.
const tgoReturnWindow = Duration(hours: 24);
const _reminders = {'3h': Duration(hours: 3), '21h': Duration(hours: 21)};

List<Json> tgoReturns(Json state) => asMaps(state[tgoReturnsKey]);

String _t(Object? v, [int max = 300]) {
  final s = '${v ?? ''}'.trim();
  return s.length <= max ? s : s.substring(0, max);
}

Json? normalizeTgoReturn(Json raw, String supplierId) {
  final id = _t(raw['id'], 80), order = _t(raw['orderNumber'], 64);
  final created = (raw['createdDate'] as num?)?.toInt() ?? 0;
  final items = asMaps(raw['claimItems']);
  if (id.isEmpty || order.isEmpty || created <= 0 || items.isEmpty) return null;
  return {
    'id': id, 'supplierId': supplierId, 'storeId': _t(raw['storeId'], 24),
    'orderNumber': order,
    // "0" means the platform has not linked the package yet.
    'packageId': _t(raw['packageId'], 80) == '0' ? '' : _t(raw['packageId'], 80),
    'createdAt': tgoTime(created),
    'type': _t(raw['type'], 24),
    'refundType': _t(raw['sellerRefundType'], 24),
    'totalCents': tgoCents(raw['totalPrice']),
    'items': [
      for (final i in items) () {
        final asked = i['customerClaimItemReason'], ended = i['completionClaimItemReason'];
        return {
          'id': _t(i['id'], 80), 'lineItemId': _t(i['lineItemId'], 40),
          'status': _t(i['status'], 40), 'priceCents': tgoCents(i['price']),
          'reason': asked is Map ? _t(asked['name']) : '',
          'note': _t(i['note'], 600),
          'outcome': ended is Map ? _t(ended['reasonText']) : '',
          // False only when Trendyol itself carries the refund.
          'sellerPays': !(ended is Map && ended['isSellerPaid'] == false),
          if (i['completionDate'] is num) 'completedAt': tgoTime(i['completionDate']),
          'images': [
            for (final u in i['imageUrls'] is List ? i['imageUrls'] as List : const [])
              if ('$u'.startsWith('https://') && '$u'.length <= 600) '$u',
          ].take(10).toList(),
        };
      }(),
    ],
  };
}

/// waiting | review | accepted | rejected | partly | other
String tgoReturnState(Json r) {
  final s = {for (final i in asMaps(r['items'])) '${i['status']}'};
  if (s.contains('WaitingInAction')) return 'waiting';
  if (s.contains('Unresolved')) return 'review';
  if (s.length == 1 && s.first == 'Accepted') return 'accepted';
  if (s.length == 1 && s.first == 'Rejected') return 'rejected';
  if (s.length == 2 && s.containsAll(['Accepted', 'Rejected'])) return 'partly';
  return 'other';
}

String tgoReturnLabel(String state) => switch (state) {
  'waiting' => 'Cevap bekliyor',
  'review' => 'Trendyol inceliyor',
  'accepted' => 'Onaylandı',
  'rejected' => 'Reddedildi',
  'partly' => 'Kısmen onaylandı',
  _ => 'İşlemde',
};

List<Json> waitingTgoReturns(Json state) => [
  for (final r in tgoReturns(state)) if (tgoReturnState(r) == 'waiting') r,
]..sort((a, b) => '${a['createdAt']}'.compareTo('${b['createdAt']}'));

DateTime? tgoReturnDeadline(Json r) =>
    DateTime.tryParse('${r['createdAt']}')?.toUtc().add(tgoReturnWindow);

/// Money the restaurant gives back: accepted items it pays for itself. A
/// product sent again costs no money.
int tgoReturnRefundCents(Json r) => r['refundType'] == 'PRODUCT_RESEND' ? 0 : [
  for (final i in asMaps(r['items']))
    if (i['status'] == 'Accepted' && i['sellerPays'] != false) i['priceCents'] as int? ?? 0,
].fold(0, (a, b) => a + b);

Json? tgoReturnOrder(Json state, Json r) {
  final package = '${r['packageId'] ?? ''}';
  final same = [for (final o in mutableTgoOrders(state)) if ('${o['supplierId']}' == '${r['supplierId']}') o];
  return same.where((o) => package.isNotEmpty && '${o['packageId']}' == package).firstOrNull ??
      // The number is shared by split packages, so only a single match counts.
      switch ([for (final o in same) if ('${o['orderNumber']}' == '${r['orderNumber']}') o]) {
        [final one] => one,
        _ => null,
      };
}

/// What accepted returns take off each order, by [tgoOrderKey].
Map<String, int> tgoReturnedCents(Json state) {
  final back = <String, int>{}, seenTotal = <String, int>{};
  for (final r in tgoReturns(state)) {
    final refund = tgoReturnRefundCents(r);
    if (refund <= 0) continue;
    final order = tgoReturnOrder(state, r);
    if (order == null) continue;
    final key = tgoOrderKey(order), seen = r['orderTotalCents'];
    back[key] = (back[key] ?? 0) + refund;
    if (seen is int && seen > (seenTotal[key] ?? 0)) seenTotal[key] = seen;
  }
  if (back.isEmpty) return back;
  for (final o in mutableTgoOrders(state)) {
    final key = tgoOrderKey(o), total = o['totalCents'];
    if (!back.containsKey(key) || total is! int) continue;
    // Should Trendyol lower the order total by itself, it is not taken twice.
    final lowered = (seenTotal[key] ?? total) - total;
    back[key] = (back[key]! - (lowered > 0 ? lowered : 0)).clamp(0, total < 0 ? 0 : total).toInt();
  }
  return back;
}

/// The amount of the order that stays a sale.
int? tgoSaleCents(Json order, Map<String, int> returned) {
  final total = order['totalCents'];
  return total is int ? total - (returned[tgoOrderKey(order)] ?? 0) : null;
}

/// "2 × Mütebbel · 200,00 ₺" for each returned product.
List<String> tgoReturnLines(Json r, Json? order) {
  final names = <String, String>{
    for (final l in asMaps(order?['lineFacts']))
      for (final id in l['itemIds'] is List ? l['itemIds'] as List : const []) '$id': '${l['name']}',
  };
  final qty = <String, int>{}, sum = <String, int>{};
  for (final i in asMaps(r['items'])) {
    final name = names['${i['lineItemId']}'] ?? 'Ürün adı Trendyol panelinde';
    qty[name] = (qty[name] ?? 0) + 1;
    sum[name] = (sum[name] ?? 0) + (i['priceCents'] as int? ?? 0);
  }
  return [for (final n in qty.keys) '${qty[n]} × $n · ${formatTry(sum[n]!)}'];
}

Iterable<String> _texts(Json r, String key) => {
  for (final i in asMaps(r['items'])) if ('${i[key] ?? ''}'.isNotEmpty) '${i[key]}',
};
String tgoReturnReason(Json r) => _texts(r, 'reason').join(', ');
String tgoReturnNote(Json r) => _texts(r, 'note').join(' · ');
String tgoReturnOutcome(Json r) => _texts(r, 'outcome').join(', ');
List<String> tgoReturnImages(Json r) => {
  for (final i in asMaps(r['items'])) for (final u in i['images'] is List ? i['images'] as List : const []) '$u',
}.toList();

String tgoReturnTimeLeft(Json r, DateTime now) {
  final left = tgoReturnDeadline(r)?.difference(now.toUtc());
  if (left == null) return '';
  if (left.isNegative) return 'Süre doldu';
  return left.inHours > 0 ? '${left.inHours} sa ${left.inMinutes % 60} dk kaldı' : '${left.inMinutes} dk kaldı';
}

/// Puts [fresh] into [state]. False when nothing changed, so nothing has to
/// be written. Rows are never removed.
bool mergeTgoReturns(Json state, List<Json> fresh, DateTime now) {
  final rows = {for (final r in tgoReturns(state)) '${r['id']}': r};
  final at = now.toUtc().toIso8601String();
  var changed = false;
  for (final f in fresh) {
    final prior = rows['${f['id']}'], merged = {...f};
    final waiting = tgoReturnState(f) == 'waiting';
    if ('${f['packageId']}'.isEmpty && '${prior?['packageId'] ?? ''}'.isNotEmpty) merged['packageId'] = prior!['packageId'];
    final total = prior?['orderTotalCents'] ?? tgoReturnOrder(state, merged)?['totalCents'];
    if (total is int) merged['orderTotalCents'] = total;
    if (prior?['waitingSeenAt'] != null || waiting) merged['waitingSeenAt'] = prior?['waitingSeenAt'] ?? at;
    final closed = const {'accepted', 'rejected', 'partly'}.contains(tgoReturnState(f));
    if (closed && merged['waitingSeenAt'] != null) merged['closedSeenAt'] = prior?['closedSeenAt'] ?? at;
    if (prior != null && canonicalReturn(prior) == canonicalReturn(merged)) continue;
    rows['${f['id']}'] = merged;
    changed = true;
  }
  if (changed) state[tgoReturnsKey] = rows.values.toList();
  return changed;
}

/// Order-independent text of a row, for comparing only.
String canonicalReturn(Object? v) => switch (v) {
  Map() => '{${(v.keys.map((k) => '$k').toList()..sort()).map((k) => '$k:${canonicalReturn(v[k])}').join(',')}}',
  List() => '[${v.map(canonicalReturn).join(',')}]',
  _ => '$v',
};

/// Reads every page of the last 30 days. [get] does one authorised GET.
Future<List<Json>> readTgoReturns(String supplierId, DateTime now,
    Future<Json> Function(Map<String, String> query) get) async {
  final out = <Json>[];
  for (var page = 0; page < 10; page++) {
    final j = await get({
      'page': '$page', 'size': '50',
      'createdStartDate': '${now.toUtc().subtract(const Duration(days: 30)).millisecondsSinceEpoch}',
      'createdEndDate': '${now.toUtc().millisecondsSinceEpoch}',
    });
    if (j['content'] is! List) throw const FormatException('İade yanıtı geçersiz.');
    final rows = asMaps(j['content']);
    for (final r in rows) {
      final n = normalizeTgoReturn(r, supplierId);
      if (n != null) out.add(n);
    }
    final pages = (j['totalPages'] as num?)?.toInt();
    if (pages != null ? page + 1 >= pages : rows.length < 50) break;
  }
  return out;
}

/// Bell, Windows and phone notifications: a new request, reminders while it
/// waits, and its result. Only for requests the POS saw waiting; older ones
/// are history.
List<Json> tgoReturnEvents(Json state, DateTime now) {
  final events = <Json>[];
  for (final r in tgoReturns(state)) {
    final seen = '${r['waitingSeenAt'] ?? ''}';
    if (seen.isEmpty) continue;
    final order = tgoReturnOrder(state, r), waits = tgoReturnState(r) == 'waiting';
    void add(String what, String at, String title, List<String> body) => events.add({
      'eventId': 'tgo:return:${r['id']}:$what', 'category': 'order.platform', 'createdAt': at,
      'title': title, 'body': body.where((l) => l.isNotEmpty).join('\n'),
      'ref': {'kind': 'return', 'key': '${r['id']}'},
    });
    final what = [
      ...tgoReturnLines(r, order),
      if (tgoReturnReason(r).isNotEmpty) 'Neden: ${tgoReturnReason(r)}',
      if (tgoReturnNote(r).isNotEmpty) 'Müşteri notu: ${tgoReturnNote(r)}',
      'Toplam ${formatTry(r['totalCents'] as int? ?? 0)}',
    ];
    add('new', seen, 'Trendyol Go · İade talebi ${r['orderNumber']}', what);
    final created = DateTime.tryParse('${r['createdAt']}')?.toUtc();
    if (waits && created != null) {
      for (final e in _reminders.entries) {
        final due = created.add(e.value);
        if (now.toUtc().isBefore(due) || !DateTime.parse(seen).toUtc().isBefore(due)) continue;
        add(e.key, due.toIso8601String(), 'İade cevap bekliyor · ${r['orderNumber']}',
          [tgoReturnTimeLeft(r, now), ...what]);
      }
    }
    if ('${r['closedSeenAt'] ?? ''}'.isNotEmpty) {
      final refund = tgoReturnRefundCents(r);
      add('closed', '${r['closedSeenAt']}', 'İade ${tgoReturnLabel(tgoReturnState(r)).toLowerCase()} · ${r['orderNumber']}', [
        refund > 0 ? '${formatTry(refund)} satıştan düşüldü' : 'Satış tutarı değişmedi', tgoReturnOutcome(r)]);
    }
  }
  return events;
}
