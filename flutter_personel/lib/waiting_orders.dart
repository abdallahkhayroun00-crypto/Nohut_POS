/// Payments and Kapat sent while Nohut POS is off (owner 2026-12-23): laid
/// over the open orders so nobody takes the same money twice. Nohut POS still
/// decides when it opens; a refused payment is named on its order.
library;

import 'cloud_link.dart' show Json;

int _i(Object? v) => v is num ? v.toInt() : 0;

/// [orders] as the cloud has them, [waiting] = `waitingOrders` of the same
/// read, oldest first.
List<Json> overlayWaiting(List<Json> orders, List<Json> waiting) => [
  for (final o in orders)
    if (waiting.where((w) => w['orderId'] == o['id']).toList() case final mine when mine.isNotEmpty) _with(o, mine) else o,
];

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
