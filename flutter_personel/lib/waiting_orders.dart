/// New orders, added products, payments and Kapat sent while Nohut POS is off
/// (owner 2026-12-23): laid over the open orders so nobody takes the same
/// order or money twice. Nohut POS still decides when it opens; a refused
/// payment is named on its order, a refused order in [refusedOrders].
library;

import 'cloud_link.dart' show Json;

int _i(Object? v) => v is num ? v.toInt() : 0;

/// [orders] as the cloud has them, [waiting] = `waitingOrders` of the same
/// read, oldest first. [products] = the menu, for the names of new products.
List<Json> overlayWaiting(List<Json> orders, List<Json> waiting, {List<Json> products = const []}) => [
  for (final o in orders)
    if (waiting.where((w) => w['orderId'] == o['id']).toList() case final mine when mine.isNotEmpty)
      _with(_added(o, mine, products), mine) else o,
  for (final w in waiting) if (w['action'] == 'create' && w['state'] == 'waiting') _created(w, products),
];

/// New orders and added products that Nohut POS did not take.
List<Json> refusedOrders(List<Json> waiting) => [
  for (final w in waiting) if (w['state'] == 'refused' && const {'create', 'add'}.contains(w['action'])) w,
];

/// Lines of the request as the order screens read them. Their keys belong to
/// no line of Nohut POS yet, so they can be read but not edited.
List<Json> _lines(Json w, List<Json> products) {
  final names = {for (final p in products) p['id']: p['name']}, raw = w['lines'];
  var i = 0;
  return [
    if (raw is List) for (final l in raw) if (l is Map) {
      'key': 'w_${w['requestId']}:${i++}', 'name': l['name'] ?? names[l['productId']] ?? 'Ürün', 'qty': _i(l['qty']),
      'price': _unit(l) / 100, 'waiting': true,
      if (l['note'] is String && l['note'] != '') 'note': l['note'],
      if (l['removed'] is List && (l['removed'] as List).isNotEmpty) 'removed': l['removed'],
    },
  ];
}

int _unit(Map l) => _i(l['customItem'] == true ? l['unitPriceCents'] : l['expectedPriceCents']) + _i(l['adjustmentCents']) +
    [if (l['components'] is List) for (final c in l['components'] as List) if (c is Map) _i(c['adjustmentCents'])].fold<int>(0, (a, b) => a + b);

int _sum(Object? lines) => [
  if (lines is List) for (final l in lines) if (l is Map && l['voided'] != true && l['correction'] != true)
    (((l['price'] as num?) ?? 0) * 100).round() * _i(l['qty']),
].fold<int>(0, (a, b) => a + b);

Json _created(Json w, List<Json> products) {
  final lines = _lines(w, products), total = _sum(lines);
  return {
    'id': 'w_${w['requestId']}', 'waitingOrder': true, 'source': w['source'], 'table': w['table'], 'createdAt': w['issuedAt'],
    'customerName': w['customerName'], 'pickupChannel': w['pickupChannel'], 'serviceMode': w['serviceMode'], 'by': w['by'],
    'closed': false, 'cancelled': false, 'totalCents': total, 'paidCents': 0, 'dueCents': total,
    'batches': [{'id': 1, 'staff': w['by'], 'createdAt': w['issuedAt'], 'lines': lines}],
  };
}

Json _added(Json o, List<Json> mine, List<Json> products) {
  final adds = [for (final w in mine) if (w['action'] == 'add' && w['state'] == 'waiting') w];
  if (adds.isEmpty) return o;
  final batches = [
    if (o['batches'] is List) ...o['batches'] as List,
    for (final w in adds) {'id': 'w_${w['requestId']}', 'staff': w['by'], 'createdAt': w['issuedAt'], 'lines': _lines(w, products)},
  ];
  // Counted like Nohut POS: a discount follows the products.
  final gross = batches.fold<int>(0, (n, b) => n + (b is Map ? _sum(b['lines']) : 0));
  final percent = o['discount'] is Map ? ((o['discount'] as Map)['percent'] as num? ?? 0) : 0;
  final added = adds.fold<int>(0, (n, w) => n + _sum(_lines(w, products)));
  final total = percent > 0 ? gross - (gross * percent / 100).round() : _i(o['totalCents']) + added;
  return {...o, 'batches': batches, 'totalCents': total, 'dueCents': total - _i(o['paidCents']),
    'waitingItems': adds.fold<int>(0, (n, w) => n + _lines(w, products).fold<int>(0, (m, l) => m + _i(l['qty'])))};
}

Json _with(Json o, List<Json> mine) {
  final sent = mine.where((w) => w['state'] == 'waiting').toList();
  final pays = sent.where((w) => _i(w['amountCents']) > 0).toList();
  final sum = pays.fold<int>(0, (n, w) => n + _i(w['amountCents']));
  final due = _i(o['dueCents']) - sum;
  final refused = mine.where((w) => w['state'] == 'refused' && _i(w['amountCents']) > 0).lastOrNull;
  return {
    ...o,
    if (sum > 0) ...{
      'paidCents': _i(o['paidCents']) + sum, 'dueCents': due < 0 ? 0 : due, 'waitingPayments': pays,
      if (o['guestChecks'] is List) 'guestChecks': [
        for (final g in o['guestChecks'] as List)
          if (g is Map) {...g, 'balanceCents': _i(g['balanceCents']) - pays.where((w) => w['guestId'] == g['id'])
              .fold<int>(0, (n, w) => n + _i(w['amountCents']))},
      ],
    },
    if (sent.any((w) => w['action'] == 'close')) 'closed': true,
    if (refused != null && due > 0) 'refusedPayment': refused,
  };
}
