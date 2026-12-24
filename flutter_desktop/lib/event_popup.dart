import 'package:flutter/material.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'notice.dart';
import 'pos_logic.dart';
import 'trendyol_returns.dart';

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
    this.details = '',
    this.openLabel = 'Aç',
    this.laterLabel = 'Tamam',
    this.urgent = false,
    this.payload = const {},
  });

  /// reservation | online | review | google
  final String kind;
  final String kicker, title, subtitle, note, openLabel, laterLabel;

  /// "Etiket: değer" lines shown as rows under the products.
  final String details;
  final List<String> lines;
  final bool urgent;
  final Json payload;

  IconData get icon => switch (kind) {
        'reservation' => Icons.event_available_outlined,
        'online' => Icons.delivery_dining_outlined,
        'return' => Icons.assignment_return_outlined,
        'review' || 'google' => Icons.rate_review_outlined,
        _ => Icons.notifications_active_outlined,
      };
}

String _hhmm(DateTime utc, int offset) {
  final l = utc.toUtc().add(Duration(minutes: offset));
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(l.day)}.${two(l.month)} · ${two(l.hour)}:${two(l.minute)}';
}

/// Quantity, product, choices, extras, what to leave out and the note.
String _productLine(Json l) {
  String join(Object? v) => v is List ? v.map((e) => '$e'.trim()).where((e) => e.isNotEmpty).join(', ') : '';
  return ['${l['qty'] ?? 1} × ${l['name'] ?? 'Ürün'}',
    if (join(l['options']).isNotEmpty) join(l['options']),
    if (join(l['extras']).isNotEmpty) 'Ekstra: ${join(l['extras'])}',
    if (join(l['removed']).isNotEmpty) 'Çıkar: ${join(l['removed'])}',
    if ('${l['note'] ?? ''}'.trim().isNotEmpty) '${l['note']}'.trim(),
  ].join(' · ');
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
    lines: [for (final l in pre) _productLine(l)],
    details: [
      if ('${r['phone'] ?? ''}'.trim().isNotEmpty) 'Telefon: ${r['phone']}',
      if ('${r['source'] ?? ''}'.isNotEmpty) 'Kaynak: ${r['source'] == 'Website' ? 'Web sitesi' : r['source']}',
      if (pre.isNotEmpty) 'Ön sipariş: ${pre.length} ürün',
    ].join('\n'),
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
    kicker: '${trUpper(platform)} · YENİ SİPARİŞ',
    title: 'Sipariş #${o['orderNumber'] ?? ''}',
    subtitle: [
      if ('${o['customerName'] ?? ''}'.isNotEmpty) '${o['customerName']}',
      if (o['pickup'] == true) 'Gel-Al' else 'Teslimat',
      if (total is int && o['totalKnown'] != false) formatTry(total),
    ].join(' · '),
    lines: [for (final l in lines) _productLine(l)],
    details: [
      if (o['createdAt'] != null && DateTime.tryParse('${o['createdAt']}') != null)
        'Sipariş saati: ${_hhmm(DateTime.parse('${o['createdAt']}'), 180)}',
      if ('${o['customerPhone'] ?? ''}'.trim().isNotEmpty) 'Telefon: ${o['customerPhone']}',
      if ('${o['deliveryAddress'] ?? ''}'.trim().isNotEmpty) 'Adres: ${'${o['deliveryAddress']}'.replaceAll('\n', ' ')}',
      if (total is int && o['totalKnown'] != false) 'Toplam: ${formatTry(total)}',
    ].join('\n'),
    note: '${o['customerNote'] ?? ''}'.trim().isEmpty ? '' : 'Müşteri notu: ${o['customerNote']}',
    openLabel: 'Siparişi Aç',
    payload: {'platform': platform},
  );
}

/// A Trendyol Go return the restaurant has to answer.
PosEvent returnEvent(Json r, Json? order, DateTime now) => PosEvent(
  kind: 'return',
  kicker: 'TRENDYOL GO · İADE TALEBİ',
  title: 'Sipariş #${r['orderNumber'] ?? ''}',
  subtitle: ['İade ${formatTry(r['totalCents'] as int? ?? 0)}', tgoReturnTimeLeft(r, now)].join(' · '),
  lines: tgoReturnLines(r, order),
  details: [
    if (tgoReturnReason(r).isNotEmpty) 'Neden: ${tgoReturnReason(r)}',
    if (order?['totalCents'] is int) 'Sipariş tutarı: ${formatTry(order!['totalCents'] as int)}',
    if (tgoReturnDeadline(r) case final d?) 'Son cevap: ${_hhmm(d, 180)}',
  ].join('\n'),
  note: tgoReturnNote(r).isEmpty ? '' : 'Müşteri notu: ${tgoReturnNote(r)}',
  openLabel: 'İadeyi Aç',
  urgent: true,
);

/// New reviews (already stored as durable notifications by ReviewSyncService).
PosEvent reviewEvent(List<Json> events) {
  // "Yeni Yorum · Yemeksepeti": the platform is in the notification's title.
  final from = {for (final e in events) '${e['title'] ?? ''}'.split(' · ').last};
  final where = trUpper(from.length == 1 && from.single.isNotEmpty && !from.single.startsWith('Yeni') ? from.single : 'Online');
  final high = events.any((e) => e['severity'] == 'high');
  return PosEvent(
    kind: 'review',
    kicker: high ? 'DÜŞÜK PUANLI YORUM · $where' : 'YENİ YORUM · $where',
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
    return AlertDialog(
      key: Key('event-popup-${event.kind}'),
      titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 10),
      contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      title: NoticeTitle(event.title, kicker: event.kicker, icon: event.icon,
        tone: event.urgent ? NoticeTone.warning : NoticeTone.ask),
      content: SizedBox(
        width: width < 550 ? width - 95 : 470,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (event.subtitle.isNotEmpty)
              Text(event.subtitle, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (event.lines.isNotEmpty || event.note.isNotEmpty || event.details.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Divider(),
            ],
            for (final line in event.lines) NoticeItem(line),
            if (event.details.isNotEmpty) NoticeDetails(event.details),
            if (event.note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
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
