import 'package:nohut_core/reservation_rules.dart';

import 'campaign_menu.dart';
import 'pos_logic.dart';

/// Owner request 2026-12-18: staff press `Misafir Geldi`, the reservation's
/// table opens by itself and the pre-order lands on the bill, then staff can
/// keep adding products through the normal table flow.
///
/// Reservations live in the authoritative Windows snapshot under
/// `state['reservations']`, so they share the POS revision, backup and
/// transaction. Pre-orders are never revenue: only the normal table order
/// created here becomes a sale, and only when it is paid as usual.

Json? mutableReservation(Json state, String id) {
  for (final row in (state['reservations'] as List?) ?? const []) {
    if (row is Map && row['id'] == id) return row.cast<String, dynamic>();
  }
  return null;
}

void _history(Json r, String actor, String action, {String reason = ''}) {
  (r.putIfAbsent('history', () => <dynamic>[]) as List).add({
    'at': DateTime.now().toUtc().toIso8601String(),
    'actor': actor,
    'action': action,
    if (reason.isNotEmpty) 'reason': reason,
  });
}

/// Product lines for the pre-order, priced from the CURRENT menu. A changed
/// price or a product taken off sale stops the check-in so staff review it
/// with the guest; nothing is silently repriced.
List<Json> preorderLinesForOrder(Json state, Json reservation) {
  final pre = reservation['preorder'];
  if (pre is! Map) return [];
  final menu = orderingProducts(state);
  final changed = <String>[];
  final lines = <Json>[];
  for (final raw in asMaps(pre['lines'])) {
    final product = menu.where((p) => p['id'] == raw['productId']).firstOrNull;
    final qty = raw['qty'];
    if (product == null ||
        product['active'] == false ||
        product['price'] is! num ||
        cents(product['price']) != raw['cents'] ||
        qty is! int) {
      changed.add('${raw['name'] ?? raw['productId']}');
      continue;
    }
    lines.add({
      'productId': product['id'],
      'name': product['name'],
      'productKey': product['name'],
      'qty': qty,
      'price': product['price'],
      if (raw['note'] is String && (raw['note'] as String).isNotEmpty) 'note': raw['note'],
    });
  }
  if (changed.isNotEmpty) {
    throw FormatException(
        'Ön siparişte fiyatı veya satış durumu değişen ürün var: ${changed.join(', ')}. '
        'Misafirle kontrol edip ön siparişi düzenleyin.');
  }
  return lines;
}

/// `Misafir Geldi`. Idempotent: a repeated press returns the same order and
/// never creates a second sale. Returns the opened table order, or null when
/// there was no pre-order (the table is then marked seated and the first
/// products staff add are linked by [linkSeatedReservation]).
Json? checkInReservation(
  Json state,
  String reservationId, {
  required String staffName,
  required String staffId,
  int? posStaffId,
  required DateTime now,
}) {
  final r = mutableReservation(state, reservationId) ??
      (throw const FormatException('Rezervasyon bulunamadı'));
  final status = ReservationStatus.values.byName(r['status'] as String);
  if (status == ReservationStatus.checkedIn) {
    final id = r['orderId'];
    return id is int ? mutableOrder(state, id) : null;
  }
  try {
    ReservationStateMachine.next(
      status,
      ReservationAction.checkIn,
      TransitionContext(
        actor: Actor.staff(staffId),
        now: now,
        serviceStart: DateTime.parse(r['start'] as String),
      ),
    );
  } on ReservationException catch (e) {
    throw FormatException(e.message);
  }
  final tables = [...(r['tables'] as List).cast<int>()]..sort();
  if (tables.isEmpty) throw const FormatException('Rezervasyona masa atanmamış');
  final table = tables.first;
  final busy = activeTable(state, table);
  if (busy != null) {
    throw FormatException(
        'Masa $table dolu (açık hesap #${busy['dailyNumber'] ?? busy['id']}). '
        'Önce hesabı kapatın veya rezervasyonun masasını değiştirin.');
  }
  final lines = preorderLinesForOrder(state, r);
  Json? order;
  if (lines.isNotEmpty) {
    order = newLocalOrder(
      state: state,
      source: 'Masa',
      table: table,
      productLines: lines,
      cashier: staffName,
      staffId: posStaffId,
    );
    _link(order, r);
    (order['events'] as List)
        .add('${nowTime()} · $staffName — Rezervasyon ${r['ref']} · ön sipariş adisyona eklendi');
    r['orderId'] = order['id'];
  }
  r['status'] = ReservationStatus.checkedIn.name;
  r['seatedTable'] = table;
  r['checkedInAt'] = now.toUtc().toIso8601String();
  r['checkedInBy'] = staffId;
  if (r['preorder'] is Map && lines.isNotEmpty) {
    (r['preorder'] as Map)['state'] = PreorderState.converted.name;
  }
  _history(r, staffId, 'checkIn');
  return order;
}

void _link(Json order, Json r) => order['reservation'] = {
      'id': r['id'],
      'ref': r['ref'],
      'tables': r['tables'],
      'party': r['party'],
    };

/// Call right after a table order is created: if a guest of a checked-in
/// reservation without a pre-order sits there, link the order to it once.
void linkSeatedReservation(Json state, Json order) {
  if (order['source'] != 'Masa' || order['reservation'] != null) return;
  for (final row in (state['reservations'] as List?) ?? const []) {
    if (row is! Map) continue;
    final r = row.cast<String, dynamic>();
    if (r['status'] == ReservationStatus.checkedIn.name &&
        r['orderId'] == null &&
        r['seatedTable'] == order['table']) {
      _link(order, r);
      r['orderId'] = order['id'];
      _history(r, 'system', 'orderLinked');
      return;
    }
  }
}

/// Status a reservation should show on the live table plan, never the guest.
String? reservationBadgeForTable(Json state, int table, DateTime now,
    {Duration lookAhead = const Duration(minutes: 90), int utcOffsetMinutes = 180}) {
  for (final r in asMaps(state['reservations'])) {
    final tables = (r['tables'] as List?)?.cast<int>() ?? const [];
    if (!tables.contains(table)) continue;
    final start = DateTime.tryParse('${r['start']}');
    if (start == null) continue;
    if (r['status'] == ReservationStatus.checkedIn.name && r['orderId'] == null) {
      return 'Misafir oturdu · sipariş bekleniyor';
    }
    if (r['status'] == ReservationStatus.confirmed.name &&
        start.isAfter(now.subtract(const Duration(minutes: 30))) &&
        start.isBefore(now.add(lookAhead))) {
      final local = LocalSlot.fromUtc(start, utcOffsetMinutes).toString().substring(11);
      return 'Rezerve $local · ${r['party']} kişi';
    }
  }
  return null;
}

/// Reservations a staff member may attach to an open table bill: today's
/// confirmed or seated bookings not yet linked to another bill.
List<Json> linkableReservations(Json state, DateTime now, {int utcOffsetMinutes = 180}) {
  final today = LocalSlot.fromUtc(now, utcOffsetMinutes).date;
  return [
    for (final r in asMaps(state['reservations']))
      if (DateTime.tryParse('${r['start']}') case final start?)
        if (LocalSlot.fromUtc(start, utcOffsetMinutes).date == today &&
            r['orderId'] == null &&
            (r['status'] == ReservationStatus.confirmed.name ||
                r['status'] == ReservationStatus.checkedIn.name))
          r
  ]..sort((a, b) => '${a['start']}'.compareTo('${b['start']}'));
}

/// `Rezervasyona Bağla` on an already open table bill. The guest counts as
/// arrived, the pre-order is added as an extra batch (existing lines stay),
/// and the reservation records the table it was actually seated at. Repeating
/// the same link is a no-op; linking a second bill is refused.
Json linkOrderToReservation(
  Json state,
  int orderId,
  String reservationId, {
  required String staffName,
  required String staffId,
  int? posStaffId,
  required DateTime now,
}) {
  final order = mutableOrder(state, orderId) ??
      (throw const FormatException('Sipariş bulunamadı'));
  final r = mutableReservation(state, reservationId) ??
      (throw const FormatException('Rezervasyon bulunamadı'));
  if (r['orderId'] == orderId) return order;
  if (r['orderId'] != null) {
    throw const FormatException('Bu rezervasyon başka bir adisyona bağlı');
  }
  if (order['reservation'] != null) {
    throw const FormatException('Bu adisyon zaten bir rezervasyona bağlı');
  }
  if (order['source'] != 'Masa' || order['closed'] == true || order['cancelled'] == true) {
    throw const FormatException('Yalnızca açık masa adisyonu bağlanabilir');
  }
  final status = ReservationStatus.values.byName(r['status'] as String);
  if (status != ReservationStatus.checkedIn) {
    try {
      ReservationStateMachine.next(
        status,
        ReservationAction.checkIn,
        TransitionContext(
          actor: Actor.staff(staffId),
          now: now,
          serviceStart: DateTime.parse(r['start'] as String),
        ),
      );
    } on ReservationException catch (e) {
      throw FormatException(e.message);
    }
  }
  final lines = preorderLinesForOrder(state, r);
  if (lines.isNotEmpty) {
    addOrderBatch(state, orderId, lines, cashier: staffName, staffId: posStaffId);
    if (r['preorder'] is Map) (r['preorder'] as Map)['state'] = PreorderState.converted.name;
  }
  _link(order, r);
  (order['events'] as List).add(
      '${nowTime()} · $staffName — Rezervasyon ${r['ref']} bağlandı'
      '${lines.isEmpty ? '' : ' · ön sipariş eklendi'}');
  final planned = (r['tables'] as List).cast<int>();
  if (!planned.contains(order['table'])) {
    _history(r, staffId, 'seatedAtOtherTable', reason: 'Masa ${order['table']}');
  }
  r['orderId'] = orderId;
  r['seatedTable'] = order['table'];
  r['status'] = ReservationStatus.checkedIn.name;
  r['checkedInAt'] ??= now.toUtc().toIso8601String();
  r['checkedInBy'] ??= staffId;
  _history(r, staffId, 'orderLinked');
  return order;
}
