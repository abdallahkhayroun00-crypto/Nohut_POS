import 'package:flutter/material.dart';

import 'brand.dart';
import 'pos_logic.dart';

/// Owner request (2026-12-18): website reservations, online platform orders
/// and new reviews arrive as the same centred card the POS already shows for
/// an order sent from a staff phone (see StaffOrderPopup), instead of a thin
/// SnackBar or a banner at the top.
class PosEvent {
  const PosEvent({
    required this.kind,
    required this.kicker,
    required this.title,
    this.subtitle = '',
    this.lines = const [],
    this.note = '',
    this.openLabel = 'Aç',
    this.laterLabel = 'Tamam',
    this.urgent = false,
    this.payload = const {},
  });

  /// reservation | online | review | google
  final String kind;
  final String kicker, title, subtitle, note, openLabel, laterLabel;
  final List<String> lines;
  final bool urgent;
  final Json payload;

  IconData get icon => switch (kind) {
        'reservation' => Icons.event_available_outlined,
        'online' => Icons.delivery_dining_outlined,
        'review' || 'google' => Icons.rate_review_outlined,
        _ => Icons.notifications_active_outlined,
      };
}

String _hhmm(DateTime utc, int offset) {
  final l = utc.toUtc().add(Duration(minutes: offset));
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(l.day)}.${two(l.month)} · ${two(l.hour)}:${two(l.minute)}';
}

/// One card per new website booking: who, when, how many, which table and
/// any pre-ordered food.
PosEvent reservationEvent(Json r, {int utcOffsetMinutes = 180}) {
  final start = DateTime.tryParse('${r['start']}');
  final tables = [for (final t in (r['tables'] as List? ?? const [])) t];
  final pre = r['preorder'] is Map ? asMaps((r['preorder'] as Map)['lines']) : <Json>[];
  final waiting = r['status'] == 'awaitingConfirmation';
  return PosEvent(
    kind: 'reservation',
    kicker: waiting ? 'WEB SİTESİNDEN REZERVASYON TALEBİ' : 'WEB SİTESİNDEN REZERVASYON',
    title: '${r['name'] ?? 'Misafir'} · ${r['party'] ?? 1} kişi',
    subtitle: [
      if (start != null) _hhmm(start, utcOffsetMinutes),
      tables.isEmpty ? 'Masa seçilmedi' : 'Masa ${tables.join('+')}',
      if ('${r['ref'] ?? ''}'.isNotEmpty) 'Ref ${r['ref']}',
    ].join(' · '),
    lines: [for (final l in pre) '${l['qty'] ?? 1} × ${l['name'] ?? 'Ürün'}'],
    note: [
      if ('${r['note'] ?? ''}'.trim().isNotEmpty) 'Not: ${r['note']}',
      if (waiting) 'Onaylamak veya reddetmek için Rezervasyonlar ekranını açın.',
    ].join('\n'),
    openLabel: 'Rezervasyonu Aç',
    urgent: waiting,
    payload: {'id': r['id']},
  );
}

/// A new Trendyol Go / Yemeksepeti / Migros order.
PosEvent onlineOrderEvent(Json o, {String platform = 'Trendyol Go'}) {
  final lines = asMaps(o['lines']);
  final total = o['totalCents'];
  return PosEvent(
    kind: 'online',
    kicker: '${platform.toUpperCase()} · YENİ SİPARİŞ',
    title: 'Sipariş #${o['orderNumber'] ?? ''}',
    subtitle: [
      if ('${o['customerName'] ?? ''}'.isNotEmpty) '${o['customerName']}',
      if (o['pickup'] == true) 'Gel-Al' else 'Teslimat',
      if (total is int && o['totalKnown'] != false) formatTry(total),
    ].join(' · '),
    lines: [
      for (final l in lines)
        '${l['qty'] ?? 1} × ${l['name'] ?? 'Ürün'}'
            '${(l['options'] is List && (l['options'] as List).isNotEmpty) ? ' · ${(l['options'] as List).join(', ')}' : ''}',
    ],
    note: '${o['customerNote'] ?? ''}'.trim().isEmpty ? '' : 'Müşteri notu: ${o['customerNote']}',
    openLabel: 'Siparişi Aç',
    payload: {'platform': platform},
  );
}

/// New reviews (already stored as durable notifications by ReviewSyncService).
PosEvent reviewEvent(List<Json> events) {
  final high = events.any((e) => e['severity'] == 'high');
  return PosEvent(
    kind: 'review',
    kicker: high ? 'DÜŞÜK PUANLI YORUM · TRENDYOL GO' : 'YENİ YORUM · TRENDYOL GO',
    title: events.length == 1 ? 'Yeni değerlendirme' : '${events.length} yeni değerlendirme',
    lines: [for (final e in events.take(4)) '${e['body'] ?? ''}'.trim()].where((l) => l.isNotEmpty).toList(),
    note: events.length > 4 ? '+${events.length - 4} yorum daha' : '',
    openLabel: 'Yorumu Gör',
    laterLabel: 'Daha Sonra',
    urgent: high,
    payload: {'ids': [for (final e in events) '${e['eventId']}']},
  );
}

PosEvent googleReviewEvent(int count) => PosEvent(
      kind: 'google',
      kicker: 'YENİ YORUM · GOOGLE',
      title: count == 1 ? '1 yeni Google yorumu' : '$count yeni Google yorumu',
      openLabel: 'Yorumları Gör',
      laterLabel: 'Daha Sonra',
    );

/// The card itself: same shape, colours and buttons as StaffOrderPopup.
class PosEventPopup extends StatelessWidget {
  const PosEventPopup({super.key, required this.event, required this.onOpen, required this.onDismiss});

  final PosEvent event;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final tint = event.urgent ? const Color(0xffFBEDCE) : const Color(0xffE7F3EA);
    final ink = event.urgent ? const Color(0xff8A5000) : NohutBrand.green;
    return AlertDialog(
      key: Key('event-popup-${event.kind}'),
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 10),
      contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      title: Row(children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(14)),
          child: Icon(event.icon, color: ink, size: 28),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(event.kicker, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: ink)),
            Text(event.title,
                style: const TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 22, color: NohutBrand.green)),
          ]),
        ),
      ]),
      content: SizedBox(
        width: width < 550 ? width - 95 : 470,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (event.subtitle.isNotEmpty)
              Text(event.subtitle, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (event.lines.isNotEmpty || event.note.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Divider(),
            ],
            for (final line in event.lines)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 6),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: NohutBrand.cream),
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                child: Text(line, style: const TextStyle(fontSize: 15)),
              ),
            if (event.note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(event.note, style: const TextStyle(color: NohutBrand.muted)),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(key: const Key('event-popup-later'), onPressed: onDismiss, child: Text(event.laterLabel)),
        FilledButton.icon(
          key: const Key('event-popup-open'),
          onPressed: onOpen,
          icon: Icon(event.icon),
          label: Text(event.openLabel),
        ),
      ],
    );
  }
}
