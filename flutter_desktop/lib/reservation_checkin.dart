import 'package:nohut_core/reservation_rules.dart';

import 'dart:math';

import 'campaign_menu.dart';
import 'customer_accounts.dart';
import 'phone_cart.dart';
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
    // A staff pre-order keeps the full cart line (notes, removed ingredients,
    // campaign components); its base price was checked above.
    final full = raw['line'];
    lines.add(full is Map
        ? copyJson(full.cast<String, dynamic>())
        : {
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
  int? table,
  required DateTime now,
}) {
  final chosen = table;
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
  final planned = [...((r['tables'] as List?) ?? const []).cast<int>()]..sort();
  // A booking made without a table gets one when the guest arrives; staff
  // may also seat a guest at another free table than planned.
  if (planned.isEmpty && chosen == null) throw const FormatException('Misafiri oturtmak için masa seçin');
  if (chosen != null && (chosen < 1 || chosen > reservationSettings(state).tables.length)) {
    throw const FormatException('Masa geçersiz');
  }
  final seatAt = chosen ?? planned.first;
  final busy = activeTable(state, seatAt);
  if (busy != null) {
    throw FormatException(
        'Masa $seatAt dolu (açık hesap #${busy['dailyNumber'] ?? busy['id']}). '
        'Önce hesabı kapatın veya rezervasyonun masasını değiştirin.');
  }
  final lines = preorderLinesForOrder(state, r);
  Json? order;
  if (lines.isNotEmpty) {
    order = newLocalOrder(
      state: state,
      source: 'Masa',
      table: seatAt,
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
  if (planned.isEmpty) r['tables'] = [seatAt];
  r['seatedTable'] = seatAt;
  r['checkedInAt'] = now.toUtc().toIso8601String();
  r['checkedInBy'] = staffId;
  if (r['preorder'] is Map && lines.isNotEmpty) {
    (r['preorder'] as Map)['state'] = PreorderState.converted.name;
  }
  _history(r, staffId, 'checkIn');
  return order;
}

void _link(Json order, Json r) {
  order['reservation'] = {
    'id': r['id'],
    'ref': r['ref'],
    'tables': r['tables'],
    'party': r['party'],
  };
  // Phone-keyed customer history (owner 2026-12-18): the bill carries the
  // customer id and name, never the phone (it is printed on nothing).
  if (r['customerId'] is int) {
    final c = order['customer'];
    order['customer'] = {
      if (c is Map) ...c.cast<String, dynamic>(),
      'id': r['customerId'],
      'name': r['name'],
    };
  }
}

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

/// A seated reservation that spans several tables keeps ONE bill on the table
/// it was seated at; the other tables point to it (`Masa 1 grubu · 16 kişi`).
({int table, String label})? reservationGroupHost(Json state, int table) {
  for (final r in asMaps(state['reservations'])) {
    if (r['status'] != ReservationStatus.checkedIn.name) continue;
    final host = r['seatedTable'];
    final tables = (r['tables'] as List?)?.cast<int>() ?? const [];
    if (host is! int || host == table || !tables.contains(table)) continue;
    final id = r['orderId'];
    final order = id is int ? mutableOrder(state, id) : null;
    if (order != null && order['closed'] == true) continue;
    return (table: host, label: 'Masa $host grubu · ${r['party']} kişi');
  }
  return null;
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
    final soon = start.isAfter(now.subtract(const Duration(minutes: 30))) && start.isBefore(now.add(lookAhead));
    if (!soon) continue;
    final local = LocalSlot.fromUtc(start, utcOffsetMinutes).toString().substring(11);
    if (r['status'] == ReservationStatus.confirmed.name) return 'Rezerve $local · ${r['party']} kişi';
    if (r['status'] == ReservationStatus.awaitingConfirmation.name) return 'Onay bekliyor $local · ${r['party']} kişi';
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
  final planned = ((r['tables'] as List?) ?? const []).cast<int>();
  if (planned.isEmpty && order['table'] is int) {
    r['tables'] = [order['table']];
  } else if (!planned.contains(order['table'])) {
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


ReservationSettings reservationSettings(Json state) {
  final raw = state['reservationSettings'];
  if (raw is Map) {
    try {
      return ReservationSettings.fromJson(raw.cast<String, Object?>());
    } on Object {
      // fall through: invalid stored settings never block staff bookings
    }
  }
  return ReservationSettings.unverifiedDefaults();
}

List<TableAllocation> reservationAllocations(Json state) => [
      for (final r in asMaps(state['reservations']))
        if (ReservationStatus.values.asNameMap()[r['status']] case final st?
            when ReservationStateMachine.holdsTables(st))
          if (DateTime.tryParse('${r['start']}') case final start?)
            if (DateTime.tryParse('${r['end']}') case final end?)
              for (final t in ((r['tables'] as List?) ?? const []).cast<int>())
                TableAllocation(
                  reservationId: r['id'] as String,
                  table: t,
                  interval: Interval(start, end),
                  state: st == ReservationStatus.awaitingConfirmation
                      ? AllocationState.hold
                      : AllocationState.confirmed,
                  holdExpires: DateTime.tryParse('${r['holdExpires']}'),
                  online: r['source'] == 'Website',
                ),
    ];

String _newRef(Json state) {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final rng = Random.secure();
  final taken = {for (final r in asMaps(state['reservations'])) r['ref']};
  while (true) {
    final ref = 'NF-${List.generate(4, (_) => alphabet[rng.nextInt(alphabet.length)]).join()}';
    if (!taken.contains(ref)) return ref;
  }
}

/// `+ Yeni Sipariş → Rezervasyon`: a booking staff take by phone, WhatsApp
/// or in person. Same conflict rules as the website, confirmed at once (staff
/// spoke to the guest). The phone number is the customer key: the first
/// booking creates the customer, later bookings and bills join that record.
const _phoneOptional = {'Instagram', 'Yerinde'};

/// Staff bookings may carry just a first name ("Selma"), owner 2026-12-18;
/// the website keeps asking for Ad Soyad.
String _staffName(String raw) {
  final s = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (s.length < 2 || s.length > 90 ||
      !RegExp(r"^\p{L}[\p{L}.'’-]*( \p{L}[\p{L}.'’-]*)*$", unicode: true).hasMatch(s)) {
    throw const FormatException('Misafir adını harflerle yazın (en az 2 harf).');
  }
  return s;
}

String _staffPhone(String raw) {
  try {
    return normalizePhone(raw);
  } on ReservationException {
    throw const FormatException('Telefon numarası geçersiz. Örnek: 0532 123 45 67');
  }
}

/// Instagram (or other) name of a guest without a phone, e.g. `@nohut.fan`.
String? _contact(String raw) {
  final c = raw.trim();
  if (c.isEmpty) return null;
  if (c.length > 60) throw const FormatException('Instagram adı en fazla 60 karakter');
  return c;
}

Json createStaffReservation(
  Json state, {
  required String localStart,
  required int party,
  required List<int> tables,
  required String name,
  required String phone,
  String source = 'Telefon',
  String note = '',
  String contact = '',
  List<Json> cartLines = const [],
  required String staffId,
  required DateTime now,
}) {
  final settings = reservationSettings(state);
  final cleanName = _staffName(name);
  // Instagram DMs and walk-ins often come without a number (owner
  // 2026-12-18): the phone is optional there, the Instagram name is kept.
  final cleanPhone = phone.trim().isEmpty && _phoneOptional.contains(source) ? null : _staffPhone(phone);
  final cleanContact = _contact(contact);
  if (note.length > 300) throw const FormatException('Not en fazla 300 karakter');
  if (!['Telefon', 'WhatsApp', 'Instagram', 'Yerinde'].contains(source)) {
    throw const FormatException('Rezervasyon kaynağı geçersiz');
  }
  final AllocationDecision decision;
  try {
    decision = AvailabilityEngine(settings, allocations: reservationAllocations(state), now: now).decide(
        AllocationRequest(slot: LocalSlot.parse(localStart), party: party, tables: tables, channel: BookingChannel.staff));
  } on ReservationException catch (e) {
    throw FormatException(e.tables.isEmpty ? e.message : '${e.message} (Masa ${e.tables.join(', ')})');
  }
  if (cartLines.isNotEmpty) validateProductLines(cartLines);
  final customerId = cleanPhone == null ? null : savePickupCustomer(state, name: cleanName, phone: cleanPhone);
  final reservations = state.putIfAbsent('reservations', () => <dynamic>[]) as List;
  final r = <String, dynamic>{
    'id': 'R${now.microsecondsSinceEpoch}${Random.secure().nextInt(1 << 32)}',
    'ref': _newRef(state),
    'status': ReservationStatus.confirmed.name,
    'start': decision.interval.start.toIso8601String(),
    'end': decision.interval.end.toIso8601String(),
    'party': party,
    'tables': decision.option.tables,
    'arrangement': decision.option.kind.name,
    'name': cleanName,
    if (cleanPhone != null) 'phone': cleanPhone,
    if (customerId != null) 'customerId': customerId,
    if (cleanContact != null) 'contact': cleanContact,
    'source': source,
    if (note.trim().isNotEmpty) 'note': note.trim(),
    'confirmation': {'method': ConfirmationMethod.phoneCall.name, 'by': staffId, 'at': now.toUtc().toIso8601String()},
    if (cartLines.isNotEmpty)
      'preorder': {
        'state': PreorderState.accepted.name,
        'lines': [
          for (final l in cartLines)
            {
              'productId': l['productId'],
              'name': l['name'],
              'qty': l['qty'],
              'cents': cents(l['basePrice'] ?? l['price']),
              'line': copyJson(l),
            }
        ],
      },
    'createdAt': now.toUtc().toIso8601String(),
    'createdBy': staffId,
  };
  reservations.add(r);
  _history(r, staffId, 'createdByStaff');
  return r;
}

/// Everything known for one phone-keyed customer, newest first.
({List<Json> reservations, List<Json> orders}) customerHistory(Json state, int customerId) => (
      reservations: [
        for (final r in asMaps(state['reservations']))
          if (r['customerId'] == customerId) r
      ]..sort((a, b) => '${b['start']}'.compareTo('${a['start']}')),
      orders: [
        for (final o in asMaps(state['orders']))
          if (o['customer'] is Map && (o['customer'] as Map)['id'] == customerId) o
      ]..sort((a, b) => '${b['createdAt']}'.compareTo('${a['createdAt']}')),
    );

const _trMonths = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
const _trDays = ['Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi', 'Pazar'];

/// The ready-made WhatsApp text staff send to ask the guest to confirm
/// (owner 2026-12-18). Free: it only opens WhatsApp with the text filled in;
/// staff press send themselves. No paid messaging API is involved.
String reservationWhatsAppText(Json r, {int utcOffsetMinutes = 180}) {
  final start = DateTime.parse('${r['start']}').toUtc().add(Duration(minutes: utcOffsetMinutes));
  two(int n) => n.toString().padLeft(2, '0');
  final tables = ((r['tables'] as List?) ?? const []).join(' + ');
  final lines = asMaps((r['preorder'] as Map?)?['lines']);
  final total = lines.fold<int>(0, (n, l) => n + ((l['cents'] as int?) ?? 0) * ((l['qty'] as int?) ?? 1));
  return [
    'Merhaba ${r['name']},',
    'Nohut Falafel rezervasyon bilgileriniz:',
    '',
    'Rezervasyon No: ${r['ref']}',
    'Tarih: ${start.day} ${_trMonths[start.month - 1]} ${_trDays[start.weekday - 1]}',
    'Saat: ${two(start.hour)}:${two(start.minute)}',
    'Kişi: ${r['party']}',
    if (tables.isNotEmpty) 'Masa: $tables',
    if (lines.isNotEmpty) ...[
      'Ön sipariş:',
      for (final l in lines) '• ${l['qty']} × ${l['name']}',
      'Ön sipariş toplamı: ${formatTry(total)} (ödeme restoranda)',
    ],
    if ('${r['note'] ?? ''}'.trim().isNotEmpty) 'Not: ${r['note']}',
    '',
    'Rezervasyonunuzu onaylamak için lütfen bu mesaja "ONAYLIYORUM" yazın.',
    'Değişiklik veya iptal için bize yazabilirsiniz. Teşekkürler!',
  ].join('\n');
}

/// `https://wa.me/<digits>?text=...` for the guest's full phone, or null
/// when the POS only knows a masked number.
String? reservationWhatsAppUrl(Json r, {int utcOffsetMinutes = 180}) {
  final phone = '${r['phone'] ?? ''}';
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  if (!phone.startsWith('+') || digits.length < 8) return null;
  return Uri.https('wa.me', '/$digits', {'text': reservationWhatsAppText(r, utcOffsetMinutes: utcOffsetMinutes)})
      .toString();
}

/// Staff opened WhatsApp with the confirmation request.
void markWhatsAppRequested(Json state, String reservationId, {required String staffId, required DateTime now}) {
  final r = mutableReservation(state, reservationId) ?? (throw const FormatException('Rezervasyon bulunamadı'));
  r['contactState'] = ContactState.requested.name;
  r['contactRequestedAt'] = now.toUtc().toIso8601String();
  _history(r, staffId, 'whatsappRequested');
}

/// Staff read the guest's "ONAYLIYORUM" reply and record it explicitly.
/// An awaiting booking becomes confirmed; a confirmed one only gets the reply.
void markWhatsAppConfirmed(Json state, String reservationId, {required String staffId, required DateTime now}) {
  final r = mutableReservation(state, reservationId) ?? (throw const FormatException('Rezervasyon bulunamadı'));
  final status = ReservationStatus.values.byName('${r['status']}');
  if (status == ReservationStatus.awaitingConfirmation) {
    try {
      r['status'] = ReservationStateMachine.next(
        status,
        ReservationAction.confirm,
        TransitionContext(
          actor: Actor.staff(staffId),
          now: now,
          serviceStart: DateTime.parse('${r['start']}'),
          method: ConfirmationMethod.whatsappReply,
          spokeToCustomer: true,
          allocationValid: true,
        ),
      ).name;
    } on ReservationException catch (e) {
      throw FormatException(e.message);
    }
    r['confirmation'] = {'method': ConfirmationMethod.whatsappReply.name, 'by': staffId, 'at': now.toUtc().toIso8601String()};
    if (r['cloudId'] != null) r['cloudOutbox'] = {'decision': 'confirmed', 'revision': r['cloudRevision'] ?? 0};
  } else if (status != ReservationStatus.confirmed) {
    throw FormatException('Bu rezervasyon ${reservationStatusText[status] ?? status.name}');
  }
  r['contactState'] = ContactState.customerReplied.name;
  _history(r, staffId, 'whatsappConfirmed');
}

/// `Düzenle` on the Windows Rezervasyonlar page (owner 2026-12-18). Same
/// conflict rules as a new staff booking, ignoring the booking's own tables.
/// A new time, party or table asks the guest again on WhatsApp.
Json updateStaffReservation(
  Json state,
  String reservationId, {
  required String localStart,
  required int party,
  required List<int> tables,
  required String name,
  required String phone,
  required String source,
  String note = '',
  String? contact,
  required String staffId,
  required DateTime now,
}) {
  final r = mutableReservation(state, reservationId) ?? (throw const FormatException('Rezervasyon bulunamadı'));
  final status = ReservationStatus.values.byName('${r['status']}');
  if (status != ReservationStatus.confirmed && status != ReservationStatus.awaitingConfirmation) {
    throw FormatException('${reservationStatusText[status] ?? status.name} rezervasyon düzenlenemez');
  }
  // The guest's ticket on the website would still show the old booking.
  if (r['cloudId'] != null) {
    throw const FormatException('Web sitesinden gelen rezervasyon burada düzenlenemez. '
        'Müşteri sitede değiştirebilir; ya da iptal edip yeni rezervasyon açın.');
  }
  final cleanName = _staffName(name);
  final hadPhone = r['phone'] != null;
  // Instagram / walk-in: clearing the number removes it from the booking.
  final dropPhone = phone.trim().isEmpty && hadPhone && _phoneOptional.contains(source);
  final cleanPhone = phone.trim().isEmpty && (!hadPhone || dropPhone) ? null : _staffPhone(phone);
  if (note.length > 300) throw const FormatException('Not en fazla 300 karakter');
  if (!['Telefon', 'WhatsApp', 'Instagram', 'Yerinde', 'Website'].contains(source)) {
    throw const FormatException('Rezervasyon kaynağı geçersiz');
  }
  final AllocationDecision decision;
  try {
    decision = AvailabilityEngine(reservationSettings(state), allocations: reservationAllocations(state), now: now).decide(
        AllocationRequest(
            slot: LocalSlot.parse(localStart),
            party: party,
            tables: tables,
            channel: BookingChannel.staff,
            excludeReservation: reservationId));
  } on ReservationException catch (e) {
    throw FormatException(e.tables.isEmpty ? e.message : '${e.message} (Masa ${e.tables.join(', ')})');
  }
  final before = {'start': r['start'], 'party': r['party'], 'tables': r['tables'], 'name': r['name']};
  final moved = r['start'] != decision.interval.start.toIso8601String() ||
      r['party'] != party ||
      '${r['tables']}' != '${decision.option.tables}';
  r
    ..['start'] = decision.interval.start.toIso8601String()
    ..['end'] = decision.interval.end.toIso8601String()
    ..['party'] = party
    ..['tables'] = decision.option.tables
    ..['arrangement'] = decision.option.kind.name
    ..['name'] = cleanName
    ..['source'] = source
    ..['updatedAt'] = now.toUtc().toIso8601String()
    ..['updatedBy'] = staffId;
  if (note.trim().isEmpty) {
    r.remove('note');
  } else {
    r['note'] = note.trim();
  }
  if (contact != null) {
    final c = _contact(contact);
    if (c == null) {
      r.remove('contact');
    } else {
      r['contact'] = c;
    }
  }
  if (dropPhone) {
    r
      ..remove('phone')
      ..remove('phoneMasked')
      ..remove('customerId')
      ..remove('contactState')
      ..remove('contactRequestedAt');
  }
  if (cleanPhone != null) {
    r['phone'] = cleanPhone;
    r['phoneMasked'] = maskPhone(cleanPhone);
    r['customerId'] = savePickupCustomer(state, name: cleanName, phone: cleanPhone);
  }
  if (moved) {
    r.remove('contactState');
    r.remove('contactRequestedAt');
  }
  _history(r, staffId, 'edited', reason: '${before['start']} · ${before['party']} kişi · Masa ${before['tables']}');
  return r;
}

/// Staff cancel with a reason; never while a bill is open for the booking.
/// Sil (owner 2026-12-18, clean up test bookings): removes a booking for
/// good. Never one at the table or with a bill; a website request only once
/// it is closed there (declined, cancelled, expired), so the next pull does
/// not bring it back.
void deleteReservation(Json state, String reservationId) {
  final r = mutableReservation(state, reservationId) ?? (throw const FormatException('Rezervasyon bulunamadı'));
  if (r['status'] == ReservationStatus.checkedIn.name || r['orderId'] != null) {
    throw const FormatException('Masada olan veya adisyonu olan rezervasyon silinemez');
  }
  if (r['cloudId'] != null &&
      (r['cloudOutbox'] is Map || !const {'rejected', 'cancelled', 'expired'}.contains(r['status']))) {
    throw const FormatException('Web sitesi talebini önce reddedin veya iptal edin');
  }
  (state['reservations'] as List).removeWhere((x) => x is Map && x['id'] == reservationId);
}

void cancelStaffReservation(Json state, String reservationId,
    {required String reason, required String staffId, required DateTime now}) {
  final r = mutableReservation(state, reservationId) ?? (throw const FormatException('Rezervasyon bulunamadı'));
  final order = r['orderId'] is int ? mutableOrder(state, r['orderId'] as int) : null;
  final wasWaiting = r['status'] == ReservationStatus.awaitingConfirmation.name;
  if (r['cloudOutbox'] is Map) throw const FormatException('Önceki karar web sitesine gönderiliyor, biraz bekleyin');
  try {
    r['status'] = ReservationStateMachine.next(
      ReservationStatus.values.byName('${r['status']}'),
      ReservationAction.cancel,
      TransitionContext(
        actor: Actor.staff(staffId),
        now: now,
        serviceStart: DateTime.parse('${r['start']}'),
        reason: reason,
        hasActiveOrder: order != null && order['closed'] != true && order['cancelled'] != true,
      ),
    ).name;
  } on ReservationException catch (e) {
    throw FormatException(reason.trim().isEmpty ? 'İptal nedeni yazın' : e.message);
  }
  r['cancelledAt'] = now.toUtc().toIso8601String();
  // Website booking: the guest's ticket shows it too (sent by the bridge).
  if (r['cloudId'] != null) {
    r['cloudOutbox'] = {'decision': wasWaiting ? 'declined' : 'cancelled', 'revision': r['cloudRevision'] ?? 0};
  }
  _history(r, staffId, 'cancelledByStaff', reason: reason.trim());
}

/// `Gelmedi`: only after the late grace and never with an open bill.
void markReservationNoShow(Json state, String reservationId, {required String staffId, required DateTime now}) {
  final r = mutableReservation(state, reservationId) ?? (throw const FormatException('Rezervasyon bulunamadı'));
  try {
    r['status'] = ReservationStateMachine.next(
      ReservationStatus.values.byName('${r['status']}'),
      ReservationAction.noShow,
      TransitionContext(
        actor: Actor.staff(staffId),
        now: now,
        serviceStart: DateTime.parse('${r['start']}'),
        lateGraceMinutes: reservationSettings(state).lateGraceMinutes,
        hasActiveOrder: r['orderId'] != null,
      ),
    ).name;
  } on ReservationException {
    throw FormatException('Gelmedi, saatinden ${reservationSettings(state).lateGraceMinutes} dakika sonra işaretlenebilir');
  }
  _history(r, staffId, 'noShow');
}

/// What staff phones see (LAN and later cloud): yesterday to two weeks
/// ahead. Staff may call or WhatsApp the guest, so the number is included;
/// history, customer ids and composer line copies stay on the PC.
List<Json> staffReservationProjection(Json state, DateTime now, {int utcOffsetMinutes = 180}) {
  final from = now.toUtc().subtract(const Duration(days: 1)), to = now.toUtc().add(const Duration(days: 14));
  return [
    for (final r in asMaps(state['reservations']))
      if (DateTime.tryParse('${r['start']}') case final start? when start.isAfter(from) && start.isBefore(to))
        {
          for (final key in ['id', 'ref', 'status', 'start', 'end', 'party', 'tables', 'name', 'phoneMasked', 'phone',
              'source', 'note', 'contactState', 'orderId', 'seatedTable'])
            if (r[key] != null) key: r[key],
          if (r['contact'] != null) 'contact': r['contact'],
          'preorder': [
            for (final l in asMaps((r['preorder'] as Map?)?['lines']))
              {'name': l['name'], 'qty': l['qty'], 'cents': l['cents']},
          ],
          if (reservationWhatsAppUrl(r, utcOffsetMinutes: utcOffsetMinutes) case final url?) 'whatsappUrl': url,
        },
  ]..sort((a, b) => '${a['start']}'.compareTo('${b['start']}'));
}

/// Reservation commands from staff phones (`/api/staff/actions`), validated
/// here exactly like the Windows buttons.
Json applyStaffReservationAction(Json s, Json payload, Json staff, {required DateTime now}) {
  final staffId = 'emp-${staff['id']}', name = '${staff['name']}';
  final id = payload['reservationId'];
  String rid() => id is String ? id : throw const FormatException('Rezervasyon seçin');
  switch (payload['action']) {
    case 'reservation.checkIn':
      final t = payload['table'];
      final order = checkInReservation(s, rid(),
          staffName: name, staffId: staffId, posStaffId: staff['id'] as int?, table: t is int ? t : null, now: now);
      return {'ok': true, 'reservationId': id, 'orderId': ?order?['id']};
    case 'reservation.linkOrder':
      final orderId = payload['orderId'];
      if (orderId is! int) throw const FormatException('Sipariş seçin');
      linkOrderToReservation(s, orderId, rid(), staffName: name, staffId: staffId, now: now);
      return {'ok': true, 'reservationId': id, 'orderId': orderId};
    case 'reservation.whatsappRequested':
      markWhatsAppRequested(s, rid(), staffId: staffId, now: now);
    case 'reservation.whatsappConfirmed':
      markWhatsAppConfirmed(s, rid(), staffId: staffId, now: now);
    case 'reservation.cancel':
      cancelStaffReservation(s, rid(), reason: '${payload['reason'] ?? ''}', staffId: staffId, now: now);
    case 'reservation.noShow':
      markReservationNoShow(s, rid(), staffId: staffId, now: now);
    case 'reservation.create' || 'reservation.edit':
      final tables = payload['tables'], party = payload['party'];
      if (tables is! List || tables.any((t) => t is! int) || party is! int) {
        throw const FormatException('Rezervasyon bilgisi eksik');
      }
      final start = '${payload['date']}T${payload['time']}';
      if (payload['action'] == 'reservation.create') {
        final lines = payload['lines'];
        final r = createStaffReservation(s,
            localStart: start,
            party: party,
            tables: tables.cast<int>(),
            name: '${payload['name'] ?? ''}',
            phone: '${payload['phone'] ?? ''}',
            source: '${payload['source'] ?? 'Telefon'}',
            note: '${payload['note'] ?? ''}',
            contact: '${payload['contact'] ?? ''}',
            cartLines: lines is List && lines.isNotEmpty ? phoneCartLines(s, lines) : const [],
            staffId: staffId,
            now: now);
        return {'ok': true, 'reservationId': r['id'], 'ref': r['ref']};
      }
      updateStaffReservation(s, rid(),
          localStart: start,
          party: party,
          tables: tables.cast<int>(),
          name: '${payload['name'] ?? ''}',
          phone: '${payload['phone'] ?? ''}',
          source: '${payload['source'] ?? 'Telefon'}',
          note: '${payload['note'] ?? ''}',
          contact: payload['contact'] is String ? payload['contact'] as String : null,
          staffId: staffId,
          now: now);
    default:
      throw const FormatException('Rezervasyon işlemi geçersiz');
  }
  return {'ok': true, 'reservationId': id};
}
