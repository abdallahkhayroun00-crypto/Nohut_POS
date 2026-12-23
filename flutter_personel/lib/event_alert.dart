import 'dart:convert' show htmlEscape;


import 'tr.dart';
import 'pos_api.dart' show Json;
import 'style.dart';

/// One ordered product of an alert, with its options, notes and "Çıkar".
class AlertItem {
  AlertItem(this.qty, this.name);
  final String qty, name;
  final List<String> details = [];
}

/// The alert text as Nohut POS and the cloud write it (one detail per line,
/// see order_alert_text.dart). Text in another shape stays in [text].
class AlertBody {
  AlertBody._(this.items, this.text, this.customerNote, this.total, this.who, this.stars);
  factory AlertBody.parse(String body) {
    final items = <AlertItem>[], text = <String>[];
    var note = '', total = '', who = '';
    double? stars;
    for (final raw in body.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final item = RegExp(r'^(\d+)× (.+)$').firstMatch(line);
      final score = RegExp(r'^(\d(?:[.,]\d)?) ★\s*(.*)$').firstMatch(line);
      if (item != null) {
        items.add(AlertItem(item[1]!, item[2]!));
      } else if (items.isNotEmpty && line.startsWith('– ')) {
        items.last.details.add(line.substring(2));
      } else if (items.isNotEmpty && line.startsWith('Not: ')) {
        items.last.details.add(line);
      } else if (line.startsWith('Müşteri notu: ')) {
        note = line.substring(14);
      } else if (items.isNotEmpty && line.startsWith('Toplam ')) {
        final parts = line.substring(7).split(' · ');
        total = parts.first;
        who = parts.skip(1).join(' · ');
      } else if (score != null && text.isEmpty) {
        stars = double.tryParse(score[1]!.replaceAll(',', '.'));
        if (score[2]!.isNotEmpty) text.add(score[2]!);
      } else {
        text.add(line);
      }
    }
    return AlertBody._(items, text, note, total, who, stars);
  }
  final List<AlertItem> items;
  final List<String> text;
  final String customerNote, total, who;
  final double? stars;

  /// The closed notification: everything on one line.
  String get summary => items.isEmpty ? [if (stars != null) '$stars ★', ...text.map(tr)].join(' ')
      : [for (final i in items) '${i.qty}× ${i.name}'].join(', ');

  /// The opened notification on Android (simple HTML).
  String get html {
    String e(String s) => htmlEscape.convert(s);
    return [
      if (stars != null) '<b>${'★' * stars!.round()}${'☆' * (5 - stars!.round().clamp(0, 5))}  $stars</b>',
      for (final t in text) e(tr(t)),
      for (final i in items) ...['<b>${e(i.qty)}×  ${e(i.name)}</b>', for (final d in i.details) '&nbsp;&nbsp;&nbsp;&nbsp;<i>${e(tr(d))}</i>'],
      if (customerNote.isNotEmpty) '<b>${e(tr('Müşteri notu: $customerNote'))}</b>',
      if (total.isNotEmpty) '<b>${e(tr('Toplam $total'))}</b>${who.isEmpty ? '' : ' · ${e(tr(who))}'}',
    ].join('<br>');
  }

  /// Whether [name] sent this order (the pop-up is for the others).
  static bool sentBy(String body, String name) {
    final n = name.trim(), last = body.trim().split('\n').last.trim();
    return n.isNotEmpty && (last == n || last.startsWith('Toplam ') && last.endsWith(' · $n'));
  }
}

(IconData, String) alertKind(String category) => switch (category) {
  'reservation' => (Icons.event_available_outlined, 'REZERVASYON'),
  'order.platform' => (Icons.delivery_dining_outlined, 'ONLINE SİPARİŞ'),
  'order.table' => (Icons.table_restaurant_outlined, 'MASA SİPARİŞİ'),
  'order.pickup' => (Icons.takeout_dining_outlined, 'GEL-AL SİPARİŞİ'),
  'order.late' => (Icons.timer_outlined, 'GECİKEN SİPARİŞ'),
  'report.daily' => (Icons.summarize_outlined, 'GÜN SONU'),
  'review' => (Icons.rate_review_outlined, 'YENİ YORUM'),
  'print.error' => (Icons.print_disabled_outlined, 'YAZICI'),
  'payment.error' => (Icons.error_outline, 'ÖDEME'),
  _ => (Icons.notifications_active_outlined, 'BİLDİRİM'),
};

/// The card shown over the open app for a new order, review or booking
/// (owner 2026-12-22: every detail, in the restaurant's own look).
class EventPopup extends StatelessWidget {
  const EventPopup({super.key, required this.event, this.more = 0});
  final Json event;
  final int more;

  @override
  Widget build(BuildContext context) {
    final cat = '${event['category']}', nc = context.nohut;
    final (icon, label) = alertKind(cat);
    final body = AlertBody.parse('${event['body'] ?? ''}');
    final canOpen = cat == 'reservation' || cat.startsWith('order') || cat == 'review';
    const cream = Color(0xffF7EFDD);
    return Dialog(
      key: const ValueKey('event-popup'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      clipBehavior: Clip.antiAlias,
      backgroundColor: nc.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26), side: const BorderSide(color: NohutStyle.gold, width: 1.6)),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          color: nc.brandPanel, padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 6, 16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(padding: const EdgeInsets.all(2), decoration: const BoxDecoration(shape: BoxShape.circle, color: NohutStyle.gold),
              child: ClipOval(child: Image.asset('assets/nohut-logo.webp', width: 50, height: 50))),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(icon, size: 16, color: NohutStyle.goldSoft), const SizedBox(width: 6),
                Flexible(child: Text(label, style: const TextStyle(fontSize: 12.5, letterSpacing: .8, fontWeight: FontWeight.w800, color: NohutStyle.goldSoft))),
              ]),
              const SizedBox(height: 3),
              Text('${event['title']}', style: const TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 21, height: 1.15, color: cream)),
            ])),
            IconButton(key: const ValueKey('event-popup-minimize'), tooltip: 'Küçült', color: cream,
              onPressed: () => Navigator.pop(context, 'later'), icon: const Icon(Icons.remove)),
          ])),
        Flexible(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (body.stars != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Row(children: [
              for (var i = 1; i <= 5; i++) Icon(i <= body.stars!.round() ? Icons.star_rounded : Icons.star_outline_rounded, color: NohutStyle.gold, size: 28),
              const SizedBox(width: 8),
              Text('${body.stars}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
            ])),
            for (final t in body.text) Padding(padding: const EdgeInsets.only(bottom: 6),
              child: Text(t, style: const TextStyle(fontSize: 16, height: 1.35, fontWeight: FontWeight.w600))),
            for (final (i, item) in body.items.indexed) Container(
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: BoxDecoration(border: i == 0 ? null : Border(top: BorderSide(color: nc.outline))),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(constraints: const BoxConstraints(minWidth: 38), alignment: Alignment.center, height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(color: NohutStyle.goldSoft, borderRadius: BorderRadius.circular(10)),
                  child: Text('${item.qty}×', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: Color(0xff3d300b)))),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(padding: const EdgeInsets.only(top: 4), child: Text(item.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
                  for (final d in item.details) Text(d, style: TextStyle(fontSize: 14,
                    fontWeight: d.startsWith('Not: ') || d.startsWith('Çıkar') ? FontWeight.w700 : FontWeight.w500,
                    color: d.startsWith('Not: ') || d.startsWith('Çıkar') ? nc.danger : nc.muted)),
                ])),
              ])),
            if (body.customerNote.isNotEmpty) Container(
              margin: const EdgeInsets.only(top: 6, bottom: 4), padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: NohutStyle.goldSoft, borderRadius: BorderRadius.circular(14)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.sticky_note_2_outlined, size: 20, color: Color(0xff3d300b)), const SizedBox(width: 8),
                Expanded(child: Text('Müşteri notu: ${body.customerNote}',
                  style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xff3d300b)))),
              ])),
            if (body.total.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [
              Expanded(child: Text(body.who, style: TextStyle(color: nc.muted, fontWeight: FontWeight.w600))),
              Text(body.total, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 21)),
            ])),
            if (more > 0) Padding(padding: const EdgeInsets.only(top: 8),
              child: Text('+$more bildirim daha', style: TextStyle(color: nc.muted))),
          ]))),
        Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), child: Row(children: [
          Expanded(child: SizedBox(height: 50, child: OutlinedButton(onPressed: () => Navigator.pop(context, 'ok'), child: const Text('Tamam')))),
          if (canOpen) ...[
            const SizedBox(width: 10),
            Expanded(flex: 2, child: SizedBox(height: 50, child: FilledButton.icon(
              key: const ValueKey('event-popup-open'),
              onPressed: () => Navigator.pop(context, 'open'), icon: Icon(icon),
              label: Text(cat == 'reservation' ? 'Rezervasyonlar' : cat == 'review' ? 'Yorumlar' : 'Siparişi Aç')))),
          ],
        ])),
      ])));
  }
}
