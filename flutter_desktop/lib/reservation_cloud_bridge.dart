/// Website reservations in the Windows POS (owner 2026-12-18).
///
/// The public page writes to the cloud inbox (`reservation-inbox`). The
/// enrolled Windows agent pulls that inbox, shows each request in
/// Rezervasyonlar as `Onay bekliyor`, and sends staff decisions back
/// (`nohut_agent_reservation_inbox`), so the guest sees them on the ticket.
/// Windows stays the place where the restaurant decides; everything after
/// the guest arrives (Misafir Geldi, the bill) is local only.
library;

import 'package:nohut_core/reservation_rules.dart';

import 'campaign_menu.dart' show orderingProducts;
import 'customer_accounts.dart' show savePickupCustomer;
import 'pos_logic.dart';
import 'reservation_checkin.dart' show mutableReservation, reservationAllocations, reservationSettings;

const _cloudStatus = {
  'pending': 'awaitingConfirmation',
  'confirmed': 'confirmed',
  'declined': 'rejected',
  'cancelled': 'cancelled',
  'expired': 'expired',
};

/// Local states the cloud can no longer overwrite: the guest is here, or the
/// visit is over.
const _localOnly = {'checkedIn', 'completed', 'noShow'};

Json? websiteReservation(Json state, String cloudId) {
  for (final row in (state['reservations'] as List?) ?? const []) {
    if (row is Map && row['cloudId'] == cloudId) return row.cast<String, dynamic>();
  }
  return null;
}

/// Merges one `pull` answer. Returns how many reservations changed.
int mergeCloudReservations(Json state, List<dynamic> rows, {required DateTime now}) {
  final reservations = state.putIfAbsent('reservations', () => <dynamic>[]) as List;
  final menu = orderingProducts(state);
  var changed = 0;
  for (final raw in rows) {
    if (raw is! Map) continue;
    final row = raw.cast<String, dynamic>();
    final id = row['id'], slot = DateTime.tryParse('${row['slot']}');
    if (id is! String || slot == null) continue;
    final status = _cloudStatus['${row['state']}'];
    if (status == null) continue;
    final tables = [for (final t in (row['tables'] as List? ?? const [])) if (t is int) t]..sort();
    final proposal = row['proposal'] is Map ? Map<String, dynamic>.from(row['proposal'] as Map) : null;
    var r = websiteReservation(state, id);
    if (r == null) {
      // Declined/cancelled requests the PC never saw are not imported.
      if (status != 'awaitingConfirmation' && status != 'confirmed') continue;
      final name = '${row['name'] ?? ''}'.trim();
      final phone = '${row['phone'] ?? ''}';
      int? customerId;
      try {
        customerId = savePickupCustomer(state, name: name, phone: phone);
      } on FormatException {
        customerId = null;
      }
      r = <String, dynamic>{
        'id': 'W$id',
        'ref': '${row['reference']}',
        'cloudId': id,
        'source': 'Website',
        'name': name,
        'phone': phone,
        'customerId': ?customerId,
        'createdAt': '${row['createdAt'] ?? now.toUtc().toIso8601String()}',
        'createdBy': 'website',
      };
      final lines = <Json>[
        for (final f in (row['food'] as List? ?? const []))
          if (f is Map && f['qty'] is int)
            if (menu.where((p) => p['name'] == f['name']).firstOrNull case final p?)
              {'productId': p['id'], 'name': p['name'], 'qty': f['qty'], 'cents': cents(p['price'])}
            else
              {'productId': null, 'name': '${f['name']}', 'qty': f['qty'], 'cents': 0},
      ];
      if (lines.isNotEmpty) r['preorder'] = {'state': PreorderState.accepted.name, 'lines': lines};
      reservations.add(r);
      changed++;
    }
    final before = '${r['status']}|${r['start']}|${r['party']}|${r['tables']}|${r['cloudRevision']}|${r['cloudProposal']}';
    r['cloudRevision'] = row['revision'] is int ? row['revision'] : 0;
    if (proposal == null) {
      r.remove('cloudProposal');
    } else {
      r['cloudProposal'] = proposal;
    }
    final waiting = r['cloudOutbox'] is Map;
    if (!waiting && !_localOnly.contains(r['status'])) {
      r['status'] = status;
      r['start'] = slot.toUtc().toIso8601String();
      r['end'] = slot.toUtc().add(Duration(minutes: reservationSettings(state).durationMinutes)).toIso8601String();
      r['party'] = row['party'] is int ? row['party'] : r['party'] ?? 1;
      r['tables'] = tables;
      r['arrangement'] = tables.length <= 1
          ? TableOptionKind.single.name
          : row['join'] == true
              ? TableOptionKind.merged.name
              : TableOptionKind.separate.name;
    }
    if ('${r['status']}|${r['start']}|${r['party']}|${r['tables']}|${r['cloudRevision']}|${r['cloudProposal']}' != before) {
      changed++;
    }
  }
  return changed;
}

/// Decisions waiting to be sent: `{reservationId, payload}`.
List<({String reservationId, Json payload})> pendingCloudDecisions(Json state) => [
      for (final r in asMaps(state['reservations']))
        if (r['cloudOutbox'] case final Map out)
          (
            reservationId: '${r['id']}',
            payload: {
              'action': out['decision'],
              'id': r['cloudId'],
              'revision': out['revision'] ?? 0,
              'reference': r['ref'],
            },
          ),
    ];

/// Server answer for one decision. `ok` clears it; a refusal (the guest
/// changed something, the table was taken) is shown on the booking and the
/// next pull brings the cloud state back.
void applyCloudDecisionResult(Json state, String reservationId, String status, {required DateTime now}) {
  final r = mutableReservation(state, reservationId);
  if (r == null || r['cloudOutbox'] is! Map) return;
  final out = r.remove('cloudOutbox') as Map;
  if (status == 'ok') {
    r.remove('cloudError');
    (r.putIfAbsent('history', () => <dynamic>[]) as List)
        .add({'at': now.toUtc().toIso8601String(), 'actor': 'cloud', 'action': 'sent_${out['decision']}'});
  } else {
    r['cloudError'] = switch (status) {
      'conflict' => 'Web sitesinde bu masa dolu; karar gönderilemedi.',
      'stale' => 'Müşteri rezervasyonu az önce değiştirdi; güncel hali yükleniyor.',
      _ => 'Karar web sitesine gönderilemedi ($status).',
    };
    // Back to what the cloud says on the next pull.
    if (out['decision'] == 'confirmed' || out['decision'] == 'declined') r['status'] = 'awaitingConfirmation';
  }
}

void _queue(Json r, String decision) {
  if (r['cloudId'] == null) return;
  r['cloudOutbox'] = {'decision': decision, 'revision': r['cloudRevision'] ?? 0};
  r.remove('cloudError');
}

/// `Onayla` on a website request: confirmed here at once, sent to the site.
void confirmWebsiteReservation(Json state, String reservationId, {required String staffId, required DateTime now}) {
  final r = _website(state, reservationId);
  if (r['status'] != 'awaitingConfirmation') throw const FormatException('Bu talep onay beklemiyor');
  if (r['cloudProposal'] != null) throw const FormatException('Önce müşterinin değişiklik talebini cevaplayın');
  if (((r['tables'] as List?) ?? const []).isEmpty) throw const FormatException('Talepte masa yok');
  final settings = reservationSettings(state);
  final start = DateTime.parse('${r['start']}');
  try {
    AvailabilityEngine(settings, allocations: [
      for (final a in reservationAllocations(state))
        if (a.reservationId != r['id']) a
    ], now: now)
        .decide(AllocationRequest(
            slot: LocalSlot.fromUtc(start, settings.utcOffsetMinutes),
            party: (r['party'] as int?) ?? 1,
            tables: ((r['tables'] as List?) ?? const []).cast<int>(),
            channel: BookingChannel.staff,
            excludeReservation: '${r['id']}'));
  } on ReservationException catch (e) {
    throw FormatException(e.tables.isEmpty ? e.message : '${e.message} (Masa ${e.tables.join(', ')})');
  }
  r['status'] = 'confirmed';
  r['confirmation'] = {'method': 'website', 'by': staffId, 'at': now.toUtc().toIso8601String()};
  _queue(r, 'confirmed');
  _log(r, staffId, 'websiteConfirmed', now);
}

/// `Reddet` on a website request.
void declineWebsiteReservation(Json state, String reservationId, {required String staffId, required DateTime now}) {
  final r = _website(state, reservationId);
  if (r['status'] != 'awaitingConfirmation') throw const FormatException('Bu talep onay beklemiyor');
  r['status'] = 'rejected';
  _queue(r, 'declined');
  _log(r, staffId, 'websiteDeclined', now);
}

/// Answer to the guest's change or cancel request from the website.
void answerWebsiteProposal(Json state, String reservationId, {required bool accept, required String staffId, required DateTime now}) {
  final r = _website(state, reservationId);
  final p = r['cloudProposal'];
  if (p is! Map) throw const FormatException('Bekleyen müşteri talebi yok');
  if (accept && p['kind'] != 'cancel') {
    final slot = DateTime.tryParse('${p['slot']}');
    final tables = [for (final t in (p['tables'] as List? ?? const [])) if (t is int) t]..sort();
    if (slot == null || tables.isEmpty) throw const FormatException('Değişiklik talebi okunamadı');
    final settings = reservationSettings(state);
    try {
      AvailabilityEngine(settings, allocations: reservationAllocations(state), now: now).decide(AllocationRequest(
          slot: LocalSlot.fromUtc(slot.toUtc(), settings.utcOffsetMinutes),
          party: p['party'] is int ? p['party'] as int : (r['party'] as int? ?? 1),
          tables: tables,
          channel: BookingChannel.staff,
          excludeReservation: '${r['id']}'));
    } on ReservationException catch (e) {
      throw FormatException(e.tables.isEmpty ? e.message : '${e.message} (Masa ${e.tables.join(', ')})');
    }
    r['start'] = slot.toUtc().toIso8601String();
    r['end'] = slot.toUtc().add(Duration(minutes: settings.durationMinutes)).toIso8601String();
    r['tables'] = tables;
    if (p['party'] is int) r['party'] = p['party'];
  } else if (accept) {
    r['status'] = 'cancelled';
    r['cancelledAt'] = now.toUtc().toIso8601String();
  }
  r.remove('cloudProposal');
  _queue(r, accept ? 'accept' : 'reject');
  _log(r, staffId, accept ? 'websiteProposalAccepted' : 'websiteProposalRejected', now);
}

/// Called after a local `İptal Et` on a confirmed website booking, so the
/// guest's ticket shows it too.
void queueWebsiteCancel(Json state, String reservationId) {
  final r = mutableReservation(state, reservationId);
  if (r != null && r['cloudId'] != null && r['status'] == 'cancelled') _queue(r, 'cancelled');
}

Json _website(Json state, String id) {
  final r = mutableReservation(state, id);
  if (r == null) throw const FormatException('Rezervasyon bulunamadı');
  if (r['cloudId'] == null) throw const FormatException('Bu rezervasyon web sitesinden gelmedi');
  if (r['cloudOutbox'] is Map) throw const FormatException('Önceki karar web sitesine gönderiliyor, biraz bekleyin');
  return r;
}

void _log(Json r, String actor, String action, DateTime now) =>
    (r.putIfAbsent('history', () => <dynamic>[]) as List)
        .add({'at': now.toUtc().toIso8601String(), 'actor': actor, 'action': action});

/// Guest notifications that only the POS knows about (owner 2026-12-18):
/// `arrived` after Misafir Geldi, `completed` once the linked bill is closed.
/// Each is sent once; `cloudNotified` remembers what was sent.
List<({String reservationId, Json payload})> pendingGuestEvents(Json state) {
  final closed = {
    for (final o in asMaps(state['orders']))
      if (o['id'] is int && o['closed'] == true && o['cancelled'] != true) o['id'],
  };
  final out = <({String reservationId, Json payload})>[];
  for (final r in asMaps(state['reservations'])) {
    if (r['cloudId'] == null) continue;
    final sent = (r['cloudNotified'] as List?)?.map((e) => '$e').toSet() ?? const <String>{};
    final arrived = r['status'] == 'checkedIn' || r['status'] == 'completed';
    if (arrived && !sent.contains('arrived')) {
      out.add((reservationId: '${r['id']}', payload: {'id': r['cloudId'], 'kind': 'arrived'}));
    }
    if (arrived && closed.contains(r['orderId']) && !sent.contains('completed')) {
      out.add((reservationId: '${r['id']}', payload: {'id': r['cloudId'], 'kind': 'completed'}));
    }
  }
  return out;
}

/// Records a guest notification as handed to the cloud (also when the
/// booking no longer exists there, so it is not retried forever).
void markGuestEventSent(Json state, String reservationId, String kind) {
  final r = mutableReservation(state, reservationId);
  if (r == null) return;
  final sent = (r['cloudNotified'] as List?)?.map((e) => '$e').toList() ?? <String>[];
  if (!sent.contains(kind)) r['cloudNotified'] = [...sent, kind];
}

/// Restaurant-made bookings (NF-XXXX) mirrored to the cloud so the guest can
/// find them on /reservasyon (owner 2026-12-18 chose "minimal data"): number,
/// time, party, tables and status only. The phone is sent once per sync and
/// stored in the cloud only as a keyed hash; the name never leaves Windows.
const _guestState = {
  'requested': 'pending', 'pendingAuthority': 'pending', 'awaitingConfirmation': 'pending',
  'confirmed': 'confirmed', 'checkedIn': 'arrived', 'completed': 'completed',
  'cancelled': 'cancelled', 'expired': 'expired', 'noShow': 'absent', 'rejected': 'declined',
};

List<Json> staffReservationMirror(Json state, {required DateTime now}) {
  final from = now.toUtc().subtract(const Duration(days: 2));
  final rows = <Json>[];
  for (final r in asMaps(state['reservations'])) {
    final ref = '${r['ref'] ?? ''}';
    final start = DateTime.tryParse('${r['start']}');
    final party = r['party'];
    final st = _guestState['${r['status']}'];
    if (r['cloudId'] != null || !RegExp(r'^NF-[A-Z2-9]{4}$').hasMatch(ref) ||
        start == null || start.isBefore(from) || party is! int || party < 1 || party > 200 || st == null) {
      continue;
    }
    final phone = '${r['phone'] ?? ''}';
    rows.add({
      'ref': ref,
      'slot': start.toUtc().toIso8601String(),
      'party': party,
      'tables': [for (final t in (r['tables'] as List?) ?? const []) if (t is int) t],
      'state': st,
      if (RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(phone)) 'phone': phone,
    });
  }
  rows.sort((a, b) => '${a['ref']}'.compareTo('${b['ref']}'));
  return rows.length > 400 ? rows.sublist(0, 400) : rows;
}


/// The closed bill of a booking, for the guest's ticket (owner 2026-12-18:
/// "he can see what he took and download the fiş"). Only after the bill is
/// closed; lines, discount and totals only, never the name or payments' tender.
List<Json> reservationBills(Json state, {required DateTime now}) {
  final orders = {for (final o in asMaps(state['orders'])) if (o['id'] is int) o['id']: o};
  final from = now.toUtc().subtract(const Duration(days: 30));
  final out = <Json>[];
  for (final r in asMaps(state['reservations'])) {
    final ref = '${r['ref'] ?? ''}';
    final start = DateTime.tryParse('${r['start']}');
    final o = orders[r['orderId']];
    if (o == null || o['closed'] != true || o['cancelled'] == true || start == null || start.isBefore(from) ||
        !RegExp(r'^(NF-[A-Z2-9]{4}|[A-F0-9]{8})$').hasMatch(ref)) {
      continue;
    }
    out.add({
      'ref': ref,
      'closedAt': DateTime.tryParse('${o['closedAt']}')?.toUtc().toIso8601String(),
      'lines': [
        for (final l in activeLines(o))
          {'name': '${l['name'] ?? 'Ürün'}', 'qty': (l['qty'] as num?)?.toInt() ?? 1, 'cents': cents(l['price'])},
      ],
      'discountPercent': orderDiscountPercent(o),
      'discountCents': orderDiscountCents(o),
      'totalCents': orderTotalCents(o),
      'paidCents': orderPaidCents(o),
    });
  }
  out.sort((a, b) => '${a['ref']}'.compareTo('${b['ref']}'));
  return out.length > 200 ? out.sublist(0, 200) : out;
}
