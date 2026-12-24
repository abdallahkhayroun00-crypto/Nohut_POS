import 'package:flutter/material.dart';

import 'brand.dart';
import 'order_reporting.dart' show istanbulDay;
import 'pos_logic.dart';
import 'service_stats.dart' show minutesText;
import 'trendyol_go_readonly.dart' show tgoOrders;

/// Every order the restaurant is working on now, oldest first: open Masa and
/// Gel-Al bills and online orders that are not on the way yet. A Gel-Al of an
/// earlier day is an Açık Hesap and has its own section.
List<Json> currentOrders(Json state, String businessDay, {DateTime? now}) {
  final clock = now ?? DateTime.now();
  bool today(Json o) {
    final at = DateTime.tryParse('${o['createdAt']}');
    // Taken before midnight is still current after it, as on the phones.
    return at != null && (istanbulDay(at) == businessDay || clock.difference(at).inHours < 6);
  }
  return [
    for (final o in asMaps(state['orders']))
      if (o['cancelled'] != true && o['closed'] != true &&
          (o['source'] == 'Masa' || o['source'] == 'Gel-Al' && today(o))) o,
    for (final o in tgoOrders(state))
      if (o['testPackage'] != true && const {'Created', 'Picking', 'Invoiced'}.contains(o['status']))
        {...o, 'source': 'Trendyol Go'},
  ]..sort((a, b) => '${a['createdAt']}'.compareTo('${b['createdAt']}'));
}

/// Owner 2026-12-23: an order nobody has delivered or paid is late after 20
/// minutes. New products start the clock again. Same rule as on the phones and
/// in the cloud alert (nohut_private.late_orders).
const lateAfterMinutes = 20;

bool orderLate(Json o, DateTime now) {
  if (o['source'] == 'Trendyol Go') {
    final at = DateTime.tryParse('${o['createdAt']}');
    return o['status'] == 'Picking' && at != null && now.difference(at).inMinutes >= lateAfterMinutes ||
        o['status'] == 'Created' && at != null && now.difference(at).inMinutes >= 5;
  }
  if (o['deliveredAt'] != null || o['closed'] == true || o['cancelled'] == true) return false;
  if (orderTotalCents(o) > 0 && orderDueCents(o) == 0) return false;
  final from = DateTime.tryParse('${o['serviceStartedAt'] ?? o['createdAt']}');
  return from != null && now.difference(from).inMinutes >= lateAfterMinutes;
}

/// Who took a Masa / Gel-Al order first; online the customer's name.
String orderPerson(Json o) => o['source'] == 'Trendyol Go' ? '${o['customerName'] ?? ''}'.trim()
    : [for (final b in asMaps(o['batches'])) '${b['staff'] ?? ''}'.trim()].where((n) => n.isNotEmpty).firstOrNull ?? '';

/// "Şu Anki Siparişler" on Genel Bakış (owner 2026-12-23), the same section as
/// on the phones: open a bill, add a product or take the payment from here.
class LiveOrdersPanel extends StatefulWidget {
  const LiveOrdersPanel({super.key, required this.orders, required this.now, required this.onOpen,
    required this.onAdd, required this.onPay, required this.onCash, required this.onDeliver, required this.onClose, required this.onOnline, required this.onAll});
  final List<Json> orders;
  final DateTime now;
  final ValueChanged<Json> onOpen, onAdd, onPay, onCash, onDeliver, onClose;
  final VoidCallback onOnline, onAll;

  @override
  State<LiveOrdersPanel> createState() => _LiveOrdersPanelState();
}

class _LiveOrdersPanelState extends State<LiveOrdersPanel> {
  static const _limit = 6;
  var _more = false;

  static bool _online(Json o) => o['source'] == 'Trendyol Go';

  @override
  Widget build(BuildContext context) {
    final all = widget.orders, shown = _more ? all : all.take(_limit).toList();
    final due = all.where((o) => !_online(o)).fold<int>(0, (n, o) => n + orderDueCents(o));
    int count(String s) => all.where((o) => o['source'] == s).length;
    final parts = [
      for (final (source, label) in const [('Masa', 'Masa'), ('Gel-Al', 'Gel-Al'), ('Trendyol Go', 'Online')])
        if (count(source) > 0) '$label ${count(source)}',
      if (due > 0) 'Tahsil edilecek ${formatTry(due)}',
      if (all.where((o) => orderLate(o, widget.now)).length case final n when n > 0) '$n sipariş gecikti',
    ];
    return Container(
      key: const ValueKey('live-orders'),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
        border: Border.all(color: NohutBrand.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Şu Anki Siparişler', style: TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 19, color: NohutBrand.ink)),
            Text(all.isEmpty ? 'Şu an açık sipariş yok.' : parts.join(' · '),
              style: const TextStyle(fontSize: 13, color: NohutBrand.muted)),
          ])),
          if (all.length > _limit) TextButton(key: const ValueKey('live-more'), onPressed: () => setState(() => _more = !_more),
            child: Text(_more ? 'Daha az göster' : '${all.length - _limit} sipariş daha')),
          TextButton(key: const ValueKey('live-all'), onPressed: widget.onAll, child: const Text('Tümü')),
        ]),
        if (shown.isNotEmpty) const SizedBox(height: 8),
        if (shown.isNotEmpty) LayoutBuilder(builder: (context, box) {
          final columns = box.maxWidth >= 1150 ? 3 : box.maxWidth >= 820 ? 2 : 1;
          final width = (box.maxWidth - 10 * (columns - 1)) / columns;
          return Wrap(spacing: 10, runSpacing: 10, children: [
            for (final o in shown) SizedBox(width: width, child: _card(o)),
          ]);
        }),
      ]),
    );
  }

  Widget _card(Json o) {
    final online = _online(o), masa = o['source'] == 'Masa';
    final id = online ? '${o['orderNumber'] ?? o['packageId']}' : '${o['id']}';
    final person = o['customer'] is Map ? '${(o['customer'] as Map)['name'] ?? ''}'.trim() : '';
    final title = online ? 'Trendyol Go #$id' : masa ? 'Masa ${o['table']}' : 'Gel-Al${person.isEmpty ? '' : ' · $person'}';
    final at = DateTime.tryParse('${o['createdAt']}');
    final minutes = at == null ? null : widget.now.difference(at).inMinutes.clamp(0, 1 << 30);
    final total = online ? (o['totalCents'] as num? ?? 0).toInt() : orderTotalCents(o);
    final due = online ? 0 : orderDueCents(o), paid = online ? 0 : orderPaidCents(o);
    final status = online
        ? switch (o['status']) { 'Created' => 'Yeni', 'Picking' => 'Hazırlanıyor', _ => 'Hazır' }
        : due == 0 && total > 0 ? 'Ödendi' : paid > 0 ? 'Kısmi ödendi' : o['deliveredAt'] != null ? 'Teslim edildi' : 'Açık';
    final items = [for (final l in online ? asMaps(o['lines']) : activeLines(o)) '${l['qty'] ?? 1}× ${l['name'] ?? 'Ürün'}'];
    final late = orderLate(o, widget.now);
    return Material(
      color: late ? NohutBrand.dangerSoft : NohutBrand.fill,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12),
        side: late ? const BorderSide(color: NohutBrand.danger, width: 1.6) : BorderSide.none),
      child: InkWell(
        key: ValueKey('live-order-$id'),
        borderRadius: BorderRadius.circular(12),
        onTap: online ? () => showOnlineOrder(context, o, widget.now, onGo: widget.onOnline) : () => widget.onOpen(o),
        child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 10), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(online ? Icons.delivery_dining_outlined : masa ? Icons.table_restaurant_outlined : Icons.shopping_bag_outlined,
                size: 20, color: online ? const Color(0xffF27A1A) : NohutBrand.green),
              const SizedBox(width: 8),
              Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
              const SizedBox(width: 8),
              Text(formatTry(due > 0 ? due : total), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
            ]),
            const SizedBox(height: 3),
            Text([if (minutes != null) minutesText(minutes), if (late) 'Gecikti' else status].join(' · '),
              style: TextStyle(fontSize: 12.5, color: late ? NohutBrand.danger : NohutBrand.muted, fontWeight: late ? FontWeight.w800 : null)),
            Text(items.isEmpty ? 'Ürün yok' : items.join(', '), maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: NohutBrand.ink)),
            // Who took it; online who ordered (owner 2026-12-24).
            if (orderPerson(o) case final who when who.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Row(children: [
              const Icon(Icons.person, size: 16, color: NohutBrand.green), const SizedBox(width: 4),
              Expanded(child: Text(who, key: ValueKey('live-person-$id'), maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: NohutBrand.green))),
            ])),
            const SizedBox(height: 8),
            if (!online && o['deliveredAt'] == null) ...[
              OutlinedButton.icon(key: ValueKey('live-deliver-$id'), onPressed: () => widget.onDeliver(o),
                icon: const Icon(Icons.done, size: 18), label: const Text('Teslim Edildi'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44), backgroundColor: Colors.white,
                  foregroundColor: NohutBrand.success, side: const BorderSide(color: NohutBrand.success, width: 1.4))),
              const SizedBox(height: 8),
            ],
            // Online orders are accepted and prepared on their own page.
            Row(children: online ? [
              Expanded(child: _button('live-online-$id', Icons.open_in_new, 'Siparişe Git', widget.onOnline)),
            ] : [
              Expanded(child: _button('live-add-$id', Icons.add, 'Ürün Ekle', () => widget.onAdd(o))),
              if (due > 0 || masa) const SizedBox(width: 8),
              if (due > 0) ...[
                Expanded(child: _button('live-cash-$id', Icons.payments_outlined, 'Nakit', () => widget.onCash(o))),
                const SizedBox(width: 8),
              ],
              if (due > 0) Expanded(child: _button('live-pay-$id', Icons.point_of_sale_outlined, 'Ödeme Al', () => widget.onPay(o), main: true))
              else if (masa) Expanded(child: _button('live-close-$id', Icons.done_all, 'Masayı Kapat', () => widget.onClose(o), main: true)),
            ]),
          ])),
      ),
    );
  }

  Widget _button(String key, IconData icon, String label, VoidCallback onTap, {bool main = false}) {
    const size = Size(0, 44), pad = EdgeInsets.symmetric(horizontal: 10);
    final text = Text(label, maxLines: 1, overflow: TextOverflow.ellipsis);
    return main
        ? FilledButton.icon(key: ValueKey(key), onPressed: onTap, icon: Icon(icon, size: 18), label: text,
            style: FilledButton.styleFrom(minimumSize: size, padding: pad))
        : OutlinedButton.icon(key: ValueKey(key), onPressed: onTap, icon: Icon(icon, size: 18), label: text,
            style: OutlinedButton.styleFrom(minimumSize: size, padding: pad, backgroundColor: Colors.white));
  }
}

/// One online order in the green look of the phones: its way, the customer,
/// the note, every product with what is left out, and the total.
Future<void> showOnlineOrder(BuildContext context, Json o, DateTime now, {required VoidCallback onGo}) => showDialog<void>(
  context: context, builder: (ctx) {
    const gold = Color(0xffe2c47e), soft = Color(0xffa9c6b8);
    final step = switch (o['status']) { 'Created' => 0, 'Picking' => 1, _ => 2 }, late = orderLate(o, now);
    final at = DateTime.tryParse('${o['createdAt']}'), who = orderPerson(o), note = '${o['customerNote'] ?? ''}'.trim();
    String names(Object? v) => v is List ? v.join(', ') : '';
    Widget choice(String label, String text, Color color) => text.isEmpty ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.only(top: 2),
      child: Text('$label$text', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: color)));
    return Dialog(key: const ValueKey('online-order'), clipBehavior: Clip.antiAlias, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(constraints: BoxConstraints(maxWidth: 520, maxHeight: MediaQuery.sizeOf(ctx).height * .9), child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(color: NohutBrand.green, padding: const EdgeInsets.fromLTRB(20, 16, 10, 16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Container(width: 46, height: 46, decoration: BoxDecoration(color: const Color(0xffF27A1A), borderRadius: BorderRadius.circular(14)),
                child: const Icon(Icons.delivery_dining_outlined, color: Colors.white, size: 26)),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('TRENDYOL GO', style: TextStyle(fontSize: 12.5, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: gold)),
                Text('#${o['orderNumber'] ?? o['packageId']}', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 24, color: Colors.white)),
              ])),
              if (at != null) Text('${minutesText(now.difference(at).inMinutes.clamp(0, 1 << 30))}${late ? ' · Gecikti' : ''}',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: late ? const Color(0xffFFB4A9) : Colors.white)),
              IconButton(tooltip: 'Kapat', onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close, color: Colors.white)),
            ]),
            const SizedBox(height: 14),
            Padding(padding: const EdgeInsets.only(right: 10), child: Row(children: [
              for (final (i, word) in const ['Yeni', 'Hazırlanıyor', 'Hazır'].indexed) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(child: Column(children: [
                  Container(height: 5, decoration: BoxDecoration(color: i <= step ? gold : Colors.white24, borderRadius: BorderRadius.circular(3))),
                  const SizedBox(height: 5),
                  Text(word, style: TextStyle(fontSize: 13, fontWeight: i <= step ? FontWeight.w800 : FontWeight.w500, color: i <= step ? Colors.white : soft)),
                ])),
              ],
            ])),
            if (who.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 14), child: Row(children: [
              CircleAvatar(radius: 17, backgroundColor: gold, child: Text(who.characters.first.toUpperCase(),
                style: const TextStyle(fontWeight: FontWeight.w800, color: NohutBrand.green))),
              const SizedBox(width: 10),
              const Text('Müşteri', style: TextStyle(fontSize: 13, color: soft)), const SizedBox(width: 8),
              Expanded(child: Text(who, key: const ValueKey('online-order-person'), maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white))),
            ])),
          ])),
          Flexible(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 14, 20, 4), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (note.isNotEmpty) Container(margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: NohutBrand.warningSoft, borderRadius: BorderRadius.circular(12)),
              child: Text('Not: $note', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: NohutBrand.warning))),
            for (final (i, l) in asMaps(o['lines']).indexed) Container(
              decoration: i == 0 ? null : const BoxDecoration(border: Border(top: BorderSide(color: NohutBrand.line))),
              padding: const EdgeInsets.symmetric(vertical: 11), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 40, child: Text('${l['qty'] ?? 1}×', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: NohutBrand.green))),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${l['name'] ?? 'Ürün'}', style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: NohutBrand.ink)),
                  choice('', names(l['options']), NohutBrand.muted),
                  choice('Çıkar: ', names(l['removed']), NohutBrand.danger),
                  choice('Ekstra: ', names(l['extras']), NohutBrand.success),
                ])),
                if (l['unitPriceCents'] case final num unit when unit > 0)
                  Text(formatTry(unit.toInt() * ((l['qty'] as num?)?.toInt() ?? 1)), style: const TextStyle(fontWeight: FontWeight.w700)),
              ])),
          ]))),
          Container(padding: const EdgeInsets.fromLTRB(20, 12, 20, 16), decoration: const BoxDecoration(border: Border(top: BorderSide(color: NohutBrand.line))),
            child: Row(children: [
              const Text('Toplam', style: TextStyle(fontSize: 15, color: NohutBrand.muted)), const SizedBox(width: 10),
              Expanded(child: Text(formatTry((o['totalCents'] as num? ?? 0).toInt()), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: NohutBrand.green))),
              FilledButton.icon(key: const ValueKey('online-order-go'), onPressed: () { Navigator.pop(ctx); onGo(); },
                icon: const Icon(Icons.open_in_new, size: 18), label: const Text('Siparişe Git')),
            ])),
        ])));
  });
