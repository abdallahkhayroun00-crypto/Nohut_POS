import 'package:nohut_core/delivery_map.dart' show hasDeliveryMap;

import 'delivery_map_window.dart' show showDeliveryMap;
import 'tr.dart';
import 'models.dart' show menuPartText, orderTotal;
import 'order_payments.dart' show billLines;
import 'pos_api.dart' show Json, money, rows;
import 'online_board.dart' show onlineCancelled, onlineLane, onlineStatusLabel, platformColor;
import 'style.dart';
import 'tables_board.dart' show boardDue, boardDuration, boardLate, boardMinutes, boardStatus, lateAfterMinutes;
import 'week_look.dart' show fitText, weekDeep, weekGold, weekSoft;

/// What a button of "Şu Anki Siparişler" or its quick window does.
enum LiveAct { open, add, pay, cash, close, deliver }

/// The window behind a tap in "Şu Anki Siparişler" (owner 2026-12-24): the same
/// green head for Masa, Gel-Al and online, with who took the order.

/// Everybody who wrote on the bill, the one who opened it first.
List<String> orderStaff(Json o) {
  final names = <String>{
    for (final v in [for (final b in rows(o['batches'])) b['staff'], if (rows(o['batches']).isEmpty) o['owner'] ?? o['staffName'] ?? o['by']])
      if ('${v ?? ''}'.trim().isNotEmpty) '$v'.trim()};
  return names.toList();
}

/// Who is behind an order in one word: our colleague, online the customer.
String orderPerson(Json o) => const {'Masa', 'Gel-Al'}.contains(o['source'])
    ? orderStaff(o).firstOrNull ?? '' : '${o['customerName'] ?? ''}'.trim();

String _clock(Object? iso) {
  final at = DateTime.tryParse('${iso ?? ''}')?.toUtc().add(const Duration(hours: 3));
  return at == null ? '' : '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
}

class OrderHead extends StatelessWidget {
  const OrderHead({super.key, required this.title, required this.kind, required this.icon, required this.color, required this.steps,
    this.minutes, this.late = false, this.clock = '', this.person = '', this.role = '', this.others = const [], this.facts = const []});
  final String title, kind, clock, person, role;
  final IconData icon;
  final Color color;
  /// (word, reached): the way of the order.
  final List<(String, bool)> steps;
  final int? minutes;
  final bool late;
  final List<String> others, facts;

  @override
  Widget build(BuildContext context) {
    const red = Color(0xffFFB4A9);
    return Material(key: const ValueKey('order-head'), color: context.nohut.brandPanel, borderRadius: BorderRadius.circular(18), clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(width: 46, height: 46, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
                child: Icon(icon, color: Colors.white, size: 25)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(upperTr(tr(kind)), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, letterSpacing: rtl ? 0 : 1.2, fontWeight: FontWeight.w800, color: weekGold)),
              fitText(title, const TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 23, height: 1.25, color: Colors.white)),
            ])),
            if (minutes != null) ...[
              const SizedBox(width: 10),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(boardDuration(minutes!), style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: late ? red : Colors.white)),
                Text(late ? 'Gecikti' : clock, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: late ? red : weekSoft)),
              ]),
            ],
          ]),
          if (steps.isNotEmpty) const SizedBox(height: 14),
          if (steps.isNotEmpty) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final (i, (word, on)) in steps.indexed) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(child: Column(children: [
                Container(height: 5, decoration: BoxDecoration(color: on ? weekGold : Colors.white24, borderRadius: BorderRadius.circular(3))),
                const SizedBox(height: 5),
                fitText(word, TextStyle(fontSize: 12.5, fontWeight: on ? FontWeight.w800 : FontWeight.w500, color: on ? Colors.white : weekSoft)),
              ])),
            ],
          ]),
        ])),
        if (person.isNotEmpty || facts.isNotEmpty) Container(color: weekDeep, padding: const EdgeInsets.fromLTRB(16, 10, 16, 11), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (person.isNotEmpty) Row(children: [
            Container(width: 34, height: 34, alignment: Alignment.center, decoration: const BoxDecoration(color: weekGold, shape: BoxShape.circle),
              child: Text('${upperTr(person.characters.first)}¦', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: Color(0xff123e30)))),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(role, style: const TextStyle(fontSize: 12.5, color: weekSoft)),
              Text('$person¦', key: const ValueKey('order-person'), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: Colors.white)),
            ])),
            if (others.isNotEmpty) Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              const Text('Ekleyen', style: TextStyle(fontSize: 12.5, color: weekSoft)),
              Text('${others.join(', ')}¦', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white)),
            ])),
          ]),
          if (person.isNotEmpty && facts.isNotEmpty) const SizedBox(height: 9),
          if (facts.isNotEmpty) Wrap(spacing: 6, runSpacing: 6, children: [for (final f in facts) Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: .1), borderRadius: BorderRadius.circular(20)),
            child: Text(f, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.white)))]),
        ])),
      ]));
  }
}

/// The head of a Masa / Gel-Al bill.
Widget localOrderHead(Json o, {required String title, required int total, required int due, required bool late, required DateTime now}) {
  final staff = orderStaff(o), masa = o['source'] == 'Masa', waits = o['waitingOrder'] == true;
  final guest = '${o['customerName'] ?? o['guestName'] ?? ''}'.trim();
  return OrderHead(
    title: title, kind: masa ? 'Masa' : 'Gel-Al', icon: masa ? Icons.table_restaurant_outlined : Icons.shopping_bag_outlined, color: NohutStyle.gold,
    minutes: o['createdAt'] == null ? null : boardMinutes(o, now), late: late, clock: _clock(o['createdAt']),
    steps: [('Alındı', !waits), ('Teslim edildi', o['deliveredAt'] != null), ('Ödendi', total > 0 && due == 0)],
    person: staff.firstOrNull ?? '', role: 'Siparişi alan', others: staff.skip(1).toList(),
    facts: [if (guest.isNotEmpty) '$guest¦']);
}

String _payment(Object? v) => switch ('${v ?? ''}') {
  '' => '', 'PAY_WITH_CARD' => 'Kart', 'PAY_WITH_CASH' => 'Nakit', final o => '${o.replaceAll('_', ' ')}¦'};

/// One product of the quick window.
class QuickLine {
  const QuickLine({required this.qty, required this.name, required this.cents, this.detail = '', this.removed = '', this.extras = ''});
  final int qty, cents;
  final String name, detail, removed, extras;
}

/// The quick window over the page (owner 2026-12-24: "just as popup", design
/// chosen from two): everything about one order at a glance.
class QuickOrder extends StatelessWidget {
  const QuickOrder({super.key, required this.title, required this.icon, required this.color, required this.state, required this.lines, required this.total,
    this.person = '', this.role = '', this.minutes, this.late = false, this.note = '', this.facts = '', this.due, this.struck = false, this.actions = const []});
  final String title, state, person, role, note, facts;
  final IconData icon;
  final Color color;
  final int? minutes, due;
  final int total;
  final bool late, struck;
  final List<QuickLine> lines;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    const red = Color(0xffFFB4A9);
    Widget choice(String label, String names, Color color) => names.isEmpty ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.only(top: 1),
        child: Text('$label: $names', style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w700, color: color)));
    Widget line(QuickLine l) => Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(constraints: const BoxConstraints(minWidth: 32), height: 28, alignment: Alignment.center, padding: const EdgeInsets.symmetric(horizontal: 5),
        decoration: BoxDecoration(color: NohutStyle.goldSoft, borderRadius: BorderRadius.circular(8)),
        child: Text('${l.qty}×', style: const TextStyle(fontSize: 15, height: 1.2, fontWeight: FontWeight.w800, color: Color(0xff3d300b)))),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l.name, style: TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w800, color: nc.ink)),
        if (l.detail.isNotEmpty) Text(l.detail, style: TextStyle(fontSize: 13.5, height: 1.3, color: nc.muted)),
        choice('Çıkar', l.removed, nc.danger),
        choice('Ekstra', l.extras, nc.success),
      ])),
      if (l.cents > 0) Padding(padding: const EdgeInsetsDirectional.only(start: 8, top: 2),
          child: Text(money(l.cents), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: nc.muted))),
    ]));
    return Dialog(key: const ValueKey('quick-order'), insetPadding: const EdgeInsets.all(16), clipBehavior: Clip.antiAlias, backgroundColor: nc.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: ConstrainedBox(constraints: BoxConstraints(maxWidth: 460, maxHeight: MediaQuery.sizeOf(context).height * .86), child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(color: nc.brandPanel, padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 4, 12), child: Row(children: [
            Container(width: 42, height: 42, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(13)), child: Icon(icon, color: Colors.white, size: 24)),
            const SizedBox(width: 11),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              fitText(title, const TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 20, height: 1.25, color: Colors.white)),
              if (person.isNotEmpty) Row(children: [
                Text('${tr(role)}: ¦', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: weekSoft)),
                Flexible(child: Text('$person¦', key: const ValueKey('order-person'), maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: weekGold))),
              ]),
            ])),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (minutes != null) Text(boardDuration(minutes!), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: late ? red : Colors.white)),
              Text(late ? 'Gecikti' : state, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: late ? red : weekSoft)),
            ]),
            IconButton(key: const ValueKey('quick-x'), tooltip: 'Kapat', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: weekSoft)),
          ])),
          Flexible(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(14, 7, 14, 6), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (lines.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text('Ürünler Nohut POS’ta.', style: TextStyle(color: nc.muted))),
            for (final l in lines) line(l),
            // As the customer wrote it, in every language.
            if (note.isNotEmpty) Container(key: const ValueKey('order-note'), margin: const EdgeInsets.symmetric(vertical: 5), padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(color: nc.warningSoft, borderRadius: BorderRadius.circular(11)), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.sticky_note_2_outlined, size: 18, color: nc.warning), const SizedBox(width: 8),
                Expanded(child: Text('$note¦', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: nc.warning))),
              ])),
          ]))),
          Container(margin: const EdgeInsets.symmetric(horizontal: 14), padding: const EdgeInsets.only(top: 9, bottom: 13),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: nc.outline))), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text(due != null ? 'Kalan' : 'Toplam', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: nc.muted))),
                Text(money(due ?? total), key: const ValueKey('order-total'), style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: struck ? nc.muted : nc.heading,
                    decoration: struck ? TextDecoration.lineThrough : null)),
              ]),
              if (due != null || facts.isNotEmpty) Text([if (due != null) 'Toplam: ${money(total)}', if (facts.isNotEmpty) facts].join(' · '),
                  style: TextStyle(fontSize: 13, color: nc.muted)),
              ...actions,
            ])),
        ])));
  }
}

/// A Masa / Gel-Al order from "Şu Anki Siparişler". Returns the button pressed;
/// [LiveAct.open] is the whole page (edit, split, discount, move, print).
Future<LiveAct?> showQuickOrder(BuildContext context, Json o, {required DateTime now, bool enabled = true}) => showDialog<LiveAct>(
  context: context, builder: (ctx) {
    final nc = ctx.nohut, masa = o['source'] == 'Masa', local = o['id'] is int;
    final total = orderTotal(o), due = boardDue(o), waits = rows(o['waitingPayments']).isNotEmpty;
    final guest = '${o['customerName'] ?? o['guestName'] ?? ''}'.trim(), late = boardLate(o, now);
    final delivered = o['deliveredAt'] != null, state = delivered && due > 0 && !waits ? 'Teslim edildi' : boardStatus(o).$1;
    Widget button(String key, IconData icon, String label, LiveAct act, {Color? fill, Color? ink, bool on = true}) => Expanded(child: SizedBox(height: 46,
      child: fill == null
        ? OutlinedButton.icon(key: ValueKey('quick-$key'), onPressed: enabled && on ? () => Navigator.pop(ctx, act) : null,
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46), padding: const EdgeInsets.symmetric(horizontal: 6), foregroundColor: ink,
              side: ink == null ? null : BorderSide(color: ink, width: 1.3), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13))),
            icon: Icon(icon, size: 18), label: fitText(label, const TextStyle(fontWeight: FontWeight.w700)))
        : FilledButton.icon(key: ValueKey('quick-$key'), onPressed: enabled && on ? () => Navigator.pop(ctx, act) : null,
            style: FilledButton.styleFrom(minimumSize: const Size(0, 46), padding: const EdgeInsets.symmetric(horizontal: 6), backgroundColor: fill, foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13))),
            icon: Icon(icon, size: 18), label: fitText(label, const TextStyle(fontWeight: FontWeight.w800)))));
    Widget pair(List<Widget> of) => Padding(padding: const EdgeInsets.only(top: 9), child: Row(children: [for (final (i, w) in of.indexed) ...[if (i > 0) const SizedBox(width: 8), w]]));
    return QuickOrder(
      title: masa ? 'Masa ${o['table'] ?? '—'}' : 'Gel-Al${o['waitingOrder'] == true ? '' : ' #${o['dailyNumber'] ?? o['id'] ?? ''}'}',
      icon: masa ? Icons.table_restaurant_outlined : Icons.shopping_bag_outlined, color: NohutStyle.gold,
      person: orderPerson(o), role: 'Alan', minutes: o['createdAt'] == null ? null : boardMinutes(o, now), late: late, state: state,
      facts: guest.isEmpty ? '' : guest, total: total, due: due > 0 && due < total ? due : null,
      lines: [for (final l in billLines(o)) QuickLine(qty: l.qty, name: l.name, cents: l.total, removed: l.removed.join(', '),
        detail: [for (final p in l.parts) '› ${menuPartText(p)}', if (l.note.trim().isNotEmpty) l.note.trim()].join('\n'))],
      actions: !local ? const [] : [
        pair([if (!delivered) button('deliver', Icons.room_service_outlined, 'Teslim Edildi', LiveAct.deliver, ink: nc.success),
          button('add', Icons.add, 'Ürün Ekle', LiveAct.add)]),
        if (due > 0) pair([button('cash', Icons.payments_outlined, 'Nakit', LiveAct.cash),
          button('pay', Icons.point_of_sale_outlined, 'Ödeme Al', LiveAct.pay, fill: const Color(0xff1F6B45))])
        else if (masa && total > 0) pair([button('close', Icons.task_alt, 'Masayı Kapat', LiveAct.close, fill: NohutStyle.gold, on: !waits)]),
        TextButton(key: const ValueKey('quick-open'), onPressed: () => Navigator.pop(ctx, LiveAct.open), child: const Text('Tüm işlemler')),
      ]);
  });

/// One platform order in the same window; Kabul Et / Hazır where the POS
/// allows it.
Future<void> showPlatformOrder(BuildContext context, Json order, {bool canWrite = false, bool cloud = false, void Function(String action)? onAct}) {
  final status = '${order['status'] ?? ''}'.trim().toLowerCase(), source = '${order['source'] ?? 'Trendyol Go'}';
  final trendyol = source.startsWith('Trendyol');
  final act = trendyol && canWrite && onAct != null && '${order['packageId'] ?? ''}'.isNotEmpty;
  final lane = onlineLane(order), open = lane < 3, mins = boardMinutes(order, DateTime.now());
  final daily = order['dailyNumber'], number = order['orderNumber'];
  String join(Object? v) => v is List ? v.join(', ') : '';
  return showDialog<void>(context: context, builder: (ctx) {
    Widget button(String key, IconData icon, String label, String action) => Padding(padding: const EdgeInsets.only(top: 11), child: FilledButton.icon(
      key: ValueKey(key), onPressed: () { Navigator.pop(ctx); onAct!(action); }, icon: Icon(icon), label: Text(label)));
    return QuickOrder(
      title: '$source #${daily ?? number ?? ''}', icon: Icons.delivery_dining_outlined, color: platformColor(source),
      person: orderPerson({...order, 'source': source}), role: 'Müşteri', state: onlineStatusLabel(order),
      minutes: open && order['createdAt'] != null ? mins : null, late: lane == 0 && mins >= 5 || lane == 1 && mins >= lateAfterMinutes,
      note: '${order['customerNote'] ?? ''}'.trim(), struck: onlineCancelled(order),
      total: order['totalCents'] is num ? (order['totalCents'] as num).toInt() : 0,
      facts: [_clock(order['createdAt']), if (order['pickup'] == true) 'Gel-Al', tr(_payment(order['paymentType'])),
        if (number != null && daily != null) 'Platform no: $number'].where((f) => f.isNotEmpty).join(' · '),
      lines: [for (final l in rows(order['lines'])) QuickLine(qty: (l['qty'] as num?)?.toInt() ?? 1, name: '${l['name'] ?? 'Ürün'}',
        cents: ((l['unitPriceCents'] as num?)?.toInt() ?? 0) * ((l['qty'] as num?)?.toInt() ?? 1),
        detail: join(l['options']), removed: join(l['removed']), extras: join(l['extras']))],
      actions: [
        // Our own courier only: the server sends the place for no other order.
        if (open && hasDeliveryMap(order)) Padding(padding: const EdgeInsets.only(top: 11), child: OutlinedButton.icon(key: const ValueKey('quick-map'),
          onPressed: () => showDeliveryMap(ctx, order), icon: const Icon(Icons.map_outlined), label: const Text('Harita'))),
        if (!act && (!cloud || !trendyol) && const {'created', 'picking'}.contains(status)) Padding(padding: const EdgeInsets.only(top: 8),
          child: Text(trendyol ? 'Kabul Et / Hazır şu an laptopta kapalı.' : 'Kabul Et / Hazır platformun kendi ekranından yapılır.', style: TextStyle(fontSize: 13, color: ctx.nohut.muted))),
        if (act && status == 'created') button('tgo-accept', Icons.check, 'Kabul Et', 'accept'),
        if (act && status == 'picking') button('tgo-ready', Icons.done_all, 'Hazır', 'ready'),
      ]);
  });
}
