import 'package:flutter/material.dart';
import 'package:nohut_core/reservation_rules.dart';

import 'brand.dart';
import 'operations_ui.dart' show EditState;
import 'pos_logic.dart';
import 'customer_accounts.dart' show savedCustomers;
import 'reservation_checkin.dart';
import 'reservation_form.dart';
import 'reservation_cloud_bridge.dart';
import 'tables_panel.dart' show StatusPill;

/// Windows `Rezervasyonlar` (Masalar & Siparişler → Rezervasyonlar). Uses the
/// existing POS look: white bordered tiles, green actions, status pills.
/// Data lives in the authoritative snapshot (`state['reservations']`).

const _border = Color(0xffE1E7E3);
const _windowsActor = 'pos-windows';
const _windowsName = 'Kasa (PC)';

(String, Color, Color) reservationStatusStyle(String status) => switch (status) {
      'confirmed' => ('Onaylandı', const Color(0xff1F6B45), const Color(0xffE3F2E8)),
      'checkedIn' => ('Misafir Geldi', Colors.white, NohutBrand.green),
      'awaitingConfirmation' || 'pendingAuthority' || 'requested' => (
          reservationStatusText[ReservationStatus.values.byName(status)]!,
          const Color(0xff765720),
          const Color(0xfffff1d6)
        ),
      'completed' => ('Tamamlandı', NohutBrand.muted, const Color(0xffeeeeea)),
      _ => (
          reservationStatusText[ReservationStatus.values.asNameMap()[status] ?? ReservationStatus.cancelled]!,
          const Color(0xff8d3930),
          const Color(0xfff6e6e3)
        ),
    };

/// +905320000007 → +90 532 000 00 07 (Turkish mobiles); others unchanged.
String? _phone(Object? raw) {
  if (raw == null) return null;
  final m = RegExp(r'^\+90(\d{3})(\d{3})(\d{2})(\d{2})$').firstMatch('$raw');
  return m == null ? '$raw' : '+90 ${m[1]} ${m[2]} ${m[3]} ${m[4]}';
}

String _hhmm(Object? iso, int offset) {
  final t = DateTime.tryParse('$iso');
  return t == null ? '—' : LocalSlot.fromUtc(t, offset).toString().substring(11);
}

String _tables(Json r) {
  final t = (r['tables'] as List?)?.cast<int>() ?? const [];
  return t.isEmpty ? 'Masa atanmadı' : 'Masa ${t.join(' + ')}';
}

int _preItems(Json r) => asMaps((r['preorder'] as Map?)?['lines']).fold<int>(0, (n, l) => n + ((l['qty'] as int?) ?? 0));
int _preCents(Json r) =>
    asMaps((r['preorder'] as Map?)?['lines']).fold<int>(0, (n, l) => n + ((l['qty'] as int?) ?? 0) * ((l['cents'] as int?) ?? 0));

List<Json> reservationsForDay(Json state, String day, {int offset = 180}) => [
      for (final r in asMaps(state['reservations']))
        if (DateTime.tryParse('${r['start']}') case final s? when LocalSlot.fromUtc(s, offset).date == day) r
    ]..sort((a, b) => '${a['start']}'.compareTo('${b['start']}'));

class ReservationsPanel extends StatefulWidget {
  const ReservationsPanel({
    super.key,
    required this.state,
    required this.edit,
    required this.now,
    this.onOpenOrder,
    this.onOnlineRequests,
    this.onOpenUrl,
    this.onNewReservation,
    this.utcOffsetMinutes = 180,
  });
  final Json state;
  final EditState edit;
  final DateTime now;
  final ValueChanged<int>? onOpenOrder;
  final VoidCallback? onOnlineRequests;

  /// Opens a link with the system handler (WhatsApp Desktop / browser).
  final Future<bool> Function(String url)? onOpenUrl;

  /// Opens + Masa Siparişi with the Rezervasyon type preselected.
  final VoidCallback? onNewReservation;
  final int utcOffsetMinutes;

  @override
  State<ReservationsPanel> createState() => _ReservationsPanelState();
}

class _ReservationsPanelState extends State<ReservationsPanel> {
  // Business day in Istanbul time, not the UTC date (after 21:00 UTC the
  // restaurant is already on the next calendar day).
  DateTime get _today {
    final l = widget.now.toUtc().add(Duration(minutes: widget.utcOffsetMinutes));
    return DateTime.utc(l.year, l.month, l.day);
  }

  late DateTime day = _today;
  String? selected;

  String get dayKey => LocalSlot.fromUtc(day.add(const Duration(hours: 12)), 0).date;

  @override
  Widget build(BuildContext context) {
    final list = reservationsForDay(widget.state, dayKey, offset: widget.utcOffsetMinutes);
    final pick = list.where((r) => r['id'] == selected).firstOrNull ?? list.firstOrNull;
    final live = list.where((r) => ReservationStateMachine.holdsTables(ReservationStatus.values.byName('${r['status']}')));
    final waiting = list.where((r) => r['status'] == 'awaitingConfirmation').length;
    final pre = list.where((r) => _preItems(r) > 0 && r['status'] == 'confirmed');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          IconButton.outlined(
              tooltip: 'Önceki gün',
              onPressed: () => setState(() => day = day.subtract(const Duration(days: 1))),
              icon: const Icon(Icons.chevron_left)),
          const SizedBox(width: 8),
          Text(_dayLabel(day), style: const TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 20)),
          const SizedBox(width: 8),
          IconButton.outlined(
              tooltip: 'Sonraki gün',
              onPressed: () => setState(() => day = day.add(const Duration(days: 1))),
              icon: const Icon(Icons.chevron_right)),
          const SizedBox(width: 8),
          OutlinedButton(onPressed: () => setState(() => day = _today), child: const Text('Bugün')),
          const Spacer(),
          if (widget.onNewReservation != null) ...[
            FilledButton.icon(
                onPressed: widget.onNewReservation,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Yeni Rezervasyon')),
            const SizedBox(width: 8),
          ],
          if (widget.onOnlineRequests != null)
            OutlinedButton.icon(
                onPressed: widget.onOnlineRequests,
                icon: const Icon(Icons.public, size: 18),
                label: const Text('Online Talepler')),
        ]),
        const SizedBox(height: 12),
        _Strip(items: [
          (Icons.event_seat_outlined, 'Rezervasyon', '${live.length}', '${live.fold<int>(0, (n, r) => n + ((r['party'] as int?) ?? 0))} misafir'),
          (Icons.hourglass_bottom, 'Onay Bekliyor', '$waiting', waiting == 0 ? 'Bekleyen yok' : 'Müşteriyle iletişime geçin'),
          (Icons.restaurant_menu, 'Ön Sipariş', '${pre.length}', '${pre.fold<int>(0, (n, r) => n + _preItems(r))} ürün · ödeme değil'),
          (Icons.how_to_reg_outlined, 'Geldi', '${list.where((r) => r['status'] == 'checkedIn').length}', 'Masada'),
        ]),
        const SizedBox(height: 12),
        Expanded(
          child: list.isEmpty
              ? _emptyDay()
              : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: _border)),
                      child: ListView.separated(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: list.length,
                        separatorBuilder: (_, __) => const Divider(height: 1, color: _border),
                        itemBuilder: (_, i) => _row(list[i], list[i]['id'] == pick?['id']),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(width: 380, child: pick == null ? const SizedBox() : _detail(pick)),
                ]),
        ),
      ],
    );
  }

  /// An empty day still answers "when is the next booking?": the coming
  /// days that have reservations, one tap to jump there.
  Widget _emptyDay() {
    final upcoming = <(DateTime, int, int)>[];
    for (var i = 1; i <= 30 && upcoming.length < 6; i++) {
      final d = day.add(Duration(days: i));
      final key = LocalSlot.fromUtc(d.add(const Duration(hours: 12)), 0).date;
      final rows = reservationsForDay(widget.state, key, offset: widget.utcOffsetMinutes).where((r) =>
          ReservationStateMachine.holdsTables(ReservationStatus.values.byName('${r['status']}')) ||
          r['status'] == 'awaitingConfirmation').toList();
      if (rows.isNotEmpty) {
        upcoming.add((d, rows.length, rows.fold<int>(0, (n, r) => n + ((r['party'] as int?) ?? 0))));
      }
    }
    return Container(
      key: const ValueKey('reservations-empty'),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: _border)),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 64, height: 64, decoration: BoxDecoration(color: NohutBrand.gold.withValues(alpha: 0.16), shape: BoxShape.circle),
            child: const Icon(Icons.event_available_outlined, size: 30, color: NohutBrand.ink)),
        const SizedBox(height: 12),
        const Text('Bu gün için rezervasyon yok.', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: NohutBrand.ink)),
        const SizedBox(height: 4),
        const Text('Telefonla gelen rezervasyonu Yeni Rezervasyon ile, web talebini Online Talepler’den ekleyin.',
            textAlign: TextAlign.center, style: TextStyle(color: NohutBrand.muted)),
        if (widget.onNewReservation != null) ...[
          const SizedBox(height: 14),
          FilledButton.icon(onPressed: widget.onNewReservation, icon: const Icon(Icons.add, size: 18),
              label: const Text('Yeni Rezervasyon')),
        ],
        const SizedBox(height: 22),
        Text(upcoming.isEmpty ? 'Önümüzdeki 30 günde rezervasyon yok.' : 'YAKLAŞAN GÜNLER',
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 0.7, color: NohutBrand.muted)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
          for (final (d, n, party) in upcoming)
            ActionChip(
              key: ValueKey('reservations-jump-${d.toIso8601String().substring(0, 10)}'),
              avatar: const Icon(Icons.event_outlined, size: 16),
              label: Text('${_dayLabel(d)} · $n rezervasyon · $party kişi'),
              onPressed: () => setState(() => day = d)),
        ]),
      ])),
    );
  }

  String _dayLabel(DateTime d) {
    const days = ['Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi', 'Pazar'];
    const months = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
    return '${days[d.weekday - 1]}, ${d.day} ${months[d.month - 1]}';
  }

  Widget _row(Json r, bool active) {
    final faded = !ReservationStateMachine.holdsTables(ReservationStatus.values.byName('${r['status']}'));
    final items = _preItems(r);
    return Material(
      color: active ? NohutBrand.green.withValues(alpha: .06) : Colors.transparent,
      child: InkWell(
        onTap: () => setState(() => selected = r['id'] as String),
        child: Opacity(
          opacity: faded ? .55 : 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(children: [
              SizedBox(
                  width: 58,
                  child: Text(_hhmm(r['start'], widget.utcOffsetMinutes),
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${r['name']} · ${r['party']} kişi',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  Text(
                      [_tables(r), '${r['ref']}', if (items > 0) 'ön sipariş $items ürün', if (r['source'] != null) '${r['source']}'].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, color: NohutBrand.muted)),
                ]),
              ),
              StatusPill(reservationStatusStyle('${r['status']}'), width: 112),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _checkIn(Json r) async {
    int? table;
    if (((r['tables'] as List?) ?? const []).isEmpty) {
      // Booked without a table: pick a free one now.
      final count = reservationSettings(widget.state).tables.length;
      table = await showDialog<int>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Misafiri hangi masaya oturtalım?'),
          content: Wrap(spacing: 8, runSpacing: 8, children: [
            for (var t = 1; t <= count; t++)
              if (activeTable(widget.state, t) case final busy)
                ChoiceChip(
                  key: ValueKey('seat-table-$t'),
                  label: Text(busy == null ? 'Masa $t' : 'Masa $t · dolu'),
                  selected: false,
                  onSelected: busy == null ? (_) => Navigator.pop(ctx, t) : null,
                ),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç'))],
        ),
      );
      if (table == null) return;
    }
    widget.edit((s) => checkInReservation(s, r['id'] as String,
        staffName: _windowsName, staffId: _windowsActor, table: table, now: DateTime.now().toUtc()));
  }

  Widget _detail(Json r) {
    final lines = asMaps((r['preorder'] as Map?)?['lines']);
    final canSeat = r['status'] == 'confirmed';
    final orderId = r['orderId'];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: _border)),
      child: ListView(children: [
        Text('REZERVASYON · ${r['ref']}',
            style: const TextStyle(fontSize: 11.5, letterSpacing: 1.2, fontWeight: FontWeight.w700, color: Color(0xff8A6A2E))),
        const SizedBox(height: 4),
        Text('${r['name']}', style: const TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 24)),
        if ((r['phone'] ?? r['phoneMasked'] ?? r['contact']) != null)
          Text([?(_phone(r['phone']) ?? r['phoneMasked']), ?r['contact']].join(' · '),
              style: const TextStyle(color: NohutBrand.muted)),
        const SizedBox(height: 8),
        Align(alignment: Alignment.centerLeft, child: StatusPill(reservationStatusStyle('${r['status']}'))),
        const SizedBox(height: 12),
        for (final (k, v) in [
          ('Saat', _hhmm(r['start'], widget.utcOffsetMinutes)),
          ('Kişi', '${r['party']}'),
          ('Masa', _tables(r)),
          ('Kaynak', '${r['source'] ?? '—'}'),
          if (r['note'] != null) ('Not', '${r['note']}'),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              SizedBox(width: 90, child: Text(k, style: const TextStyle(color: NohutBrand.muted))),
              Expanded(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w700))),
            ]),
          ),
        const SizedBox(height: 14),
        if (r['cloudId'] != null) ..._website(r),
        if (canSeat) ...[
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), backgroundColor: NohutBrand.green),
            onPressed: () => _checkIn(r),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Misafir Geldi', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              Text('${_tables(r)} açılır${lines.isEmpty ? '' : ', ön sipariş adisyona eklenir'}',
                  style: const TextStyle(fontSize: 12, color: Color(0xffCFE0D6))),
            ]),
          ),
          const SizedBox(height: 8),
        ],
        if (orderId is int && widget.onOpenOrder != null)
          FilledButton.tonalIcon(
              onPressed: () => widget.onOpenOrder!(orderId),
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('Adisyonu Aç')),
        if (r['status'] == 'awaitingConfirmation' || r['status'] == 'confirmed') ...[
          ..._whatsApp(r),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (r['cloudId'] == null)
              OutlinedButton.icon(onPressed: () => _editReservation(r), icon: const Icon(Icons.edit_outlined, size: 18), label: const Text('Düzenle')),
            if (r['status'] == 'confirmed' && _late(r))
              OutlinedButton.icon(onPressed: () => _noShow(r), icon: const Icon(Icons.person_off_outlined, size: 18), label: const Text('Gelmedi')),
            OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: const Color(0xffA33A22)),
                onPressed: () => _cancel(r),
                icon: const Icon(Icons.event_busy_outlined, size: 18),
                label: const Text('İptal Et')),
          ]),
        ],
        if (r['status'] != 'checkedIn' && orderId == null &&
            (r['cloudId'] == null || const {'rejected', 'cancelled', 'expired'}.contains(r['status'])) &&
            r['cloudOutbox'] is! Map) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
                key: const ValueKey('reservation-delete'),
                style: TextButton.styleFrom(foregroundColor: const Color(0xffA33A22)),
                onPressed: () => _delete(r),
                icon: const Icon(Icons.delete_outline, size: 18),
                label: const Text('Sil')),
          ),
        ],
        if (r['customerId'] is int) _historyLine(r['customerId'] as int),
        if (r['status'] == 'checkedIn' && orderId == null)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('Misafir oturdu. Masaya ilk ürünler eklenince adisyon bu rezervasyona bağlanır.',
                style: TextStyle(fontSize: 12.5, color: NohutBrand.muted)),
          ),
        if (lines.isNotEmpty) ...[
          const Divider(height: 28, color: _border),
          const Text('Ön sipariş · tahmini', style: TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 16)),
          const SizedBox(height: 6),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Expanded(child: Text('${l['qty']}× ${l['name']}')),
                Text(formatTry(((l['qty'] as int?) ?? 0) * ((l['cents'] as int?) ?? 0))),
              ]),
            ),
          const SizedBox(height: 4),
          Row(children: [
            const Expanded(child: Text('Tahmini toplam', style: TextStyle(fontWeight: FontWeight.w800))),
            Text(formatTry(_preCents(r)), style: const TextStyle(fontWeight: FontWeight.w800)),
          ]),
          const Text('Ödeme değildir · satış masada kapanır', style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
        ],
      ]),
    );
  }
}

extension on _ReservationsPanelState {
  /// Website requests: decide here, the guest's ticket follows.
  List<Widget> _website(Json r) {
    final now = DateTime.now().toUtc();
    final p = r['cloudProposal'];
    final waiting = r['status'] == 'awaitingConfirmation' && p is! Map;
    String when(Object? iso) {
      final t = DateTime.tryParse('$iso');
      if (t == null) return '—';
      final l = LocalSlot.fromUtc(t.toUtc(), widget.utcOffsetMinutes).toString();
      return '${l.substring(8, 10)}.${l.substring(5, 7)} ${l.substring(11)}';
    }
    return [
      if (r['cloudOutbox'] is Map)
        const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('Karar web sitesine gönderiliyor…', style: TextStyle(fontSize: 12.5, color: NohutBrand.muted))),
      if (r['cloudError'] != null)
        Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('${r['cloudError']}', style: const TextStyle(fontSize: 12.5, color: Color(0xffA33A22)))),
      if (p is Map) ...[
        Container(
          key: const ValueKey('website-proposal'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xffFFF6E0), borderRadius: BorderRadius.circular(10)),
          child: Text(
              p['kind'] == 'cancel'
                  ? 'Müşteri web sitesinden İPTAL istedi.'
                  : 'Müşteri değişiklik istedi: ${when(p['slot'])} · ${p['party']} kişi · Masa ${(p['tables'] as List? ?? const []).join(' + ')}',
              style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: FilledButton(
                  key: const ValueKey('website-proposal-accept'),
                  onPressed: () => widget.edit((s) => answerWebsiteProposal(s, '${r['id']}', accept: true, staffId: _windowsActor, now: now)),
                  child: Text(p['kind'] == 'cancel' ? 'İptali Kabul Et' : 'Değişikliği Kabul Et'))),
          const SizedBox(width: 8),
          Expanded(
              child: OutlinedButton(
                  onPressed: () => widget.edit((s) => answerWebsiteProposal(s, '${r['id']}', accept: false, staffId: _windowsActor, now: now)),
                  child: const Text('Reddet'))),
        ]),
        const SizedBox(height: 10),
      ],
      if (waiting) ...[
        Row(children: [
          Expanded(
            child: FilledButton(
              key: const ValueKey('website-confirm'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: NohutBrand.green),
              onPressed: () => widget.edit((s) => confirmWebsiteReservation(s, '${r['id']}', staffId: _windowsActor, now: now)),
              child: const Text('Onayla', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton(
              key: const ValueKey('website-decline'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), foregroundColor: const Color(0xffA33A22)),
              onPressed: () => widget.edit((s) => declineWebsiteReservation(s, '${r['id']}', staffId: _windowsActor, now: now)),
              child: const Text('Reddet'),
            ),
          ),
        ]),
        const Padding(
            padding: EdgeInsets.only(top: 6, bottom: 8),
            child: Text('Web sitesinden gelen talep. Onay veya ret müşterinin bilet sayfasında görünür.',
                style: TextStyle(fontSize: 12, color: NohutBrand.muted))),
      ],
    ];
  }

  List<Widget> _whatsApp(Json r) {
    final url = reservationWhatsAppUrl(r, utcOffsetMinutes: widget.utcOffsetMinutes);
    final contact = '${r['contactState'] ?? ''}';
    final sentAt = DateTime.tryParse('${r['contactRequestedAt'] ?? ''}');
    final note = switch (contact) {
      'requested' => 'Onay mesajı açıldı${sentAt == null ? '' : ' · ${_hhmm(sentAt.toIso8601String(), widget.utcOffsetMinutes)}'}'
          ' · müşterinin cevabı bekleniyor',
      'customerReplied' => 'Müşteri WhatsApp\'tan onayladı',
      _ => url == null ? 'Tam telefon numarası yok · WhatsApp mesajı açılamaz' : null,
    };
    return [
      const SizedBox(height: 8),
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46), foregroundColor: const Color(0xff1F6B45)),
        onPressed: url == null || widget.onOpenUrl == null
            ? null
            : () async {
                if (!await widget.onOpenUrl!(url)) return;
                widget.edit((s) => markWhatsAppRequested(s, '${r['id']}', staffId: _windowsActor, now: DateTime.now().toUtc()));
              },
        icon: const Icon(Icons.chat_outlined, size: 18),
        label: Text(contact == 'requested' ? 'WhatsApp Mesajını Tekrar Aç' : 'WhatsApp\'tan Onay İste'),
      ),
      if (contact == 'requested' || (r['status'] == 'awaitingConfirmation' && url != null)) ...[
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
          onPressed: () => _confirmReply(r),
          icon: const Icon(Icons.verified_outlined, size: 18),
          label: const Text('Müşteri Onayladı'),
        ),
      ],
      if (note != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(note, style: const TextStyle(fontSize: 12.5, color: NohutBrand.muted)),
        ),
    ];
  }

  bool _late(Json r) {
    final start = DateTime.tryParse('${r['start']}');
    return start != null && DateTime.now().toUtc().isAfter(start.add(Duration(minutes: reservationSettings(widget.state).lateGraceMinutes)));
  }

  Widget _historyLine(int customerId) {
    final h = customerHistory(widget.state, customerId);
    final past = h.reservations.length - 1, orders = h.orders.length;
    if (past <= 0 && orders == 0) {
      return const Padding(
          padding: EdgeInsets.only(top: 10),
          child: Text('İlk rezervasyonu · numara müşteri kaydına bağlandı', style: TextStyle(fontSize: 12.5, color: NohutBrand.muted)));
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(children: [
        const Icon(Icons.history, size: 16, color: NohutBrand.green),
        const SizedBox(width: 6),
        Expanded(
            child: Text('Bu numarayla ${past > 0 ? '$past rezervasyon' : ''}${past > 0 && orders > 0 ? ' · ' : ''}${orders > 0 ? '$orders sipariş' : ''} daha var',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: NohutBrand.green))),
      ]),
    );
  }

  void _fail(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(e is FormatException ? e.message : '$e')));
  }

  Future<void> _editReservation(Json r) async {
    final start = DateTime.parse('${r['start']}').toUtc().add(Duration(minutes: widget.utcOffsetMinutes));
    String two(int n) => n.toString().padLeft(2, '0');
    final result = await showReservationForm(
      context,
      customers: savedCustomers(widget.state),
      title: 'Rezervasyonu Düzenle · ${r['ref']}',
      action: 'Kaydet',
      initial: {
        'name': r['name'],
        'phone': r['phone'] ?? '',
        'contact': r['contact'] ?? '',
        'date': '${start.year}-${two(start.month)}-${two(start.day)}',
        'time': '${two(start.hour)}:${two(start.minute)}',
        'party': r['party'],
        'tables': r['tables'],
        'source': r['source'],
        'note': r['note'] ?? '',
        'customerId': ?r['customerId'],
      },
    );
    if (result == null) return;
    try {
      widget.edit((s) => updateStaffReservation(s, '${r['id']}',
          localStart: '${result['date']}T${result['time']}',
          party: result['party'] as int,
          tables: (result['tables'] as List).cast<int>(),
          name: '${result['name']}',
          phone: '${result['phone']}',
          source: '${r['source']}' == 'Website' ? 'Website' : '${result['source']}',
          note: '${result['note']}',
          contact: '${result['contact'] ?? ''}',
          staffId: _windowsActor,
          now: DateTime.now().toUtc()));
    } on Object catch (e) {
      _fail(e);
    }
  }

  Future<void> _delete(Json r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${r['ref']} silinsin mi?'),
        content: Text('${r['name']} · ${_hhmm(r['start'], widget.utcOffsetMinutes)} · ${r['party']} kişi\n\n'
            'Rezervasyon listeden tamamen kalkar. Müşteri kaydı kalır.'),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          FilledButton(
              key: const ValueKey('reservation-delete-confirm'),
              style: FilledButton.styleFrom(backgroundColor: const Color(0xffA33A22)),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Sil')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      widget.edit((s) => deleteReservation(s, '${r['id']}'));
    } on Object catch (e) {
      _fail(e);
    }
  }

  Future<void> _cancel(Json r) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text('${r['ref']} iptal edilsin mi?'),
          content: SizedBox(
            width: 440,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('${r['name']} · ${_hhmm(r['start'], widget.utcOffsetMinutes)} · ${r['party']} kişi'),
              const SizedBox(height: 10),
              Wrap(spacing: 6, children: [
                for (final q in ['Müşteri iptal etti', 'Ulaşılamadı', 'Restoran kapalı'])
                  ActionChip(label: Text(q), onPressed: () => update(() => reason.text = q)),
              ]),
              const SizedBox(height: 8),
              TextField(controller: reason, decoration: const InputDecoration(labelText: 'İptal nedeni *'), onChanged: (_) => update(() {})),
            ]),
          ),
          actions: [
            OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
            FilledButton(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xffA33A22)),
                onPressed: reason.text.trim().isEmpty ? null : () => Navigator.pop(ctx, true),
                child: const Text('İptal Et')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      widget.edit((s) => cancelStaffReservation(s, '${r['id']}', reason: reason.text, staffId: _windowsActor, now: DateTime.now().toUtc()));
    } on Object catch (e) {
      _fail(e);
    }
  }

  void _noShow(Json r) {
    try {
      widget.edit((s) => markReservationNoShow(s, '${r['id']}', staffId: _windowsActor, now: DateTime.now().toUtc()));
    } on Object catch (e) {
      _fail(e);
    }
  }

  Future<void> _confirmReply(Json r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Müşteri onayladı mı?'),
        content: Text('${r['ref']} · ${r['name']}\n\nMüşterinin WhatsApp\'tan "ONAYLIYORUM" cevabını gördüyseniz kaydedin.'),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Evet, onayladı')),
        ],
      ),
    );
    if (ok == true) {
      widget.edit((s) => markWhatsAppConfirmed(s, '${r['id']}', staffId: _windowsActor, now: DateTime.now().toUtc()));
    }
  }
}

class _Strip extends StatelessWidget {
  const _Strip({required this.items});
  final List<(IconData, String, String, String)> items;
  @override
  Widget build(BuildContext context) => Row(children: [
        for (final (i, (icon, label, value, note)) in items.indexed) ...[
          if (i > 0) const SizedBox(width: 12),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: _border)),
              child: Row(children: [
                Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(color: NohutBrand.green.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10)),
                    child: Icon(icon, size: 20, color: NohutBrand.green)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, style: const TextStyle(fontSize: 12, color: NohutBrand.muted, fontWeight: FontWeight.w600)),
                    Text(value, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                    Text(note, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: NohutBrand.muted)),
                  ]),
                ),
              ]),
            ),
          ),
        ],
      ]);
}

/// Banner + button on an open table bill (`Rezervasyona Bağla`).
class ReservationLinkBar extends StatelessWidget {
  const ReservationLinkBar({super.key, required this.state, required this.order, required this.edit, required this.now});
  final Json state;
  final Json order;
  final EditState edit;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    if (order['source'] != 'Masa') return const SizedBox.shrink();
    final linked = order['reservation'];
    if (linked is Map) {
      return _bar(Icons.check_circle_outline, 'Rezervasyon ${linked['ref']}', 'Bu adisyona bağlı', null);
    }
    final options = linkableReservations(state, now);
    if (options.isEmpty) return const SizedBox.shrink();
    final here = options.where((r) => ((r['tables'] as List?) ?? const []).contains(order['table'])).firstOrNull;
    return _bar(
      Icons.event_seat_outlined,
      here == null ? 'Bugün bağlanabilecek ${options.length} rezervasyon var' : 'Bu masada ${_hhmm(here['start'], 180)} rezervasyonu var',
      here == null ? 'Misafir başka masaya oturduysa bağlayın' : '${here['name']} · ${here['party']} kişi${_preItems(here) > 0 ? ' · ön sipariş ${_preItems(here)} ürün' : ''}',
      () => _pick(context, options, here),
    );
  }

  Widget _bar(IconData icon, String title, String sub, VoidCallback? onLink) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
            color: const Color(0xfffbf4e4), borderRadius: BorderRadius.circular(12), border: Border.all(color: NohutBrand.gold)),
        child: Row(children: [
          Icon(icon, color: const Color(0xff765720)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
              Text(sub, style: const TextStyle(fontSize: 12.5, color: Color(0xff765720))),
            ]),
          ),
          if (onLink != null)
            FilledButton.icon(onPressed: onLink, icon: const Icon(Icons.link, size: 18), label: const Text('Rezervasyona Bağla')),
        ]),
      );

  Future<void> _pick(BuildContext context, List<Json> options, Json? here) async {
    var chosen = (here ?? options.first)['id'] as String;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Siparişi rezervasyona bağla'),
          content: SizedBox(
            width: 560,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Masa ${order['table']} · Adisyon #${order['dailyNumber'] ?? order['id']} · bugün',
                  style: const TextStyle(color: NohutBrand.muted)),
              const SizedBox(height: 10),
              for (final r in options)
                RadioListTile<String>(
                  value: r['id'] as String,
                  groupValue: chosen,
                  onChanged: (v) => set(() => chosen = v!),
                  title: Row(children: [
                    Expanded(
                      child: Text('${_hhmm(r['start'], 180)} · ${r['name']} · ${r['party']} kişi',
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                    StatusPill(reservationStatusStyle('${r['status']}')),
                  ]),
                  subtitle: Text([
                    '${r['ref']}',
                    _tables(r) + (((r['tables'] as List?) ?? const []).contains(order['table']) ? '' : ' (başka masa)'),
                    _preItems(r) > 0 ? 'ön sipariş ${_preItems(r)} ürün (~${formatTry(_preCents(r))})' : 'ön sipariş yok',
                  ].join(' · ')),
                ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0xfffbf4e4), borderRadius: BorderRadius.circular(10)),
                child: const Text(
                    'Bağlanınca rezervasyon Misafir Geldi olur, ön siparişteki ürünler bu adisyona ek sipariş olarak eklenir. '
                    'Mevcut ürünler korunur. Ödeme masada her zamanki gibi alınır.'),
              ),
            ]),
          ),
          actions: [
            OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Bağla ve ön siparişi ekle')),
          ],
        ),
      ),
    );
    if (ok == true) {
      edit((s) => linkOrderToReservation(s, order['id'] as int, chosen,
          staffName: _windowsName, staffId: _windowsActor, now: DateTime.now().toUtc()));
    }
  }
}
