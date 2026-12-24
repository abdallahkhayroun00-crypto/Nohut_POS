import 'tr.dart';
import 'pos_api.dart' show Json, money, rows;
import 'online_board.dart' show onlineCancelled, onlineLane, onlineStatusLabel, platformColor;
import 'style.dart';
import 'tables_board.dart' show boardDuration, boardMinutes;
import 'week_look.dart' show fitText, weekDeep, weekGold, weekSoft;

/// The page behind a tap in "Şu Anki Siparişler" (owner 2026-12-24): the same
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

/// One platform order: way, customer, items, choices, note, total; Kabul Et /
/// Hazır where the POS allows it.
Future<void> showPlatformOrder(BuildContext context, Json order,
    {bool canWrite = false, bool cloud = false, void Function(String action)? onAct}) {
  final status = '${order['status'] ?? ''}'.trim().toLowerCase();
  final act = canWrite && onAct != null && '${order['packageId'] ?? ''}'.isNotEmpty;
  final lines = rows(order['lines']), source = '${order['source'] ?? 'Trendyol Go'}', note = '${order['customerNote'] ?? ''}'.trim();
  final lane = onlineLane(order), cancelled = onlineCancelled(order), open = lane < 3;
  final daily = order['dailyNumber'], number = order['orderNumber'], payment = _payment(order['paymentType']);
  final now = DateTime.now(), mins = boardMinutes(order, now);
  final total = order['totalCents'] is num ? (order['totalCents'] as num).toInt() : 0;
  String join(Object? v) => v is List ? v.join(', ') : '';
  return showModalBottomSheet<void>(
    context: context, isScrollControlled: true, showDragHandle: true,
    builder: (ctx) {
      final nc = ctx.nohut;
      Widget choice(IconData icon, Color color, String label, String names) => Padding(padding: const EdgeInsets.only(top: 3), child: Row(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 16, color: color), const SizedBox(width: 5),
          Expanded(child: Text('$label: $names', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: color))),
        ]));
      return SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 18), child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          OrderHead(
            title: '#${daily ?? number ?? ''}', kind: source, icon: Icons.delivery_dining_outlined, color: platformColor(source),
            minutes: open && order['createdAt'] != null ? mins : null, clock: _clock(order['createdAt']),
            late: lane == 0 && mins >= 5 || lane == 1 && mins >= 20,
            steps: open ? [('Yeni', true), ('Hazırlanıyor', lane >= 1), ('Hazır', lane >= 2)] : const [],
            person: '${order['customerName'] ?? ''}'.trim(), role: 'Müşteri',
            facts: [
              if (!open) onlineStatusLabel(order),
              if (!open && _clock(order['createdAt']).isNotEmpty) _clock(order['createdAt']),
              if (order['pickup'] == true) 'Gel-Al',
              if (payment.isNotEmpty) payment,
              if (number != null && daily != null) 'Platform no: $number',
            ]),
          const SizedBox(height: 12),
          if (note.isNotEmpty) Container(key: const ValueKey('order-note'), margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(color: nc.warningSoft, borderRadius: BorderRadius.circular(14)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.sticky_note_2_outlined, size: 20, color: nc.warning), const SizedBox(width: 9),
              // As the customer wrote it, in every language.
              Expanded(child: Text('$note¦', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: nc.warning))),
            ])),
          Container(padding: const EdgeInsets.symmetric(horizontal: 12), decoration: BoxDecoration(color: nc.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: nc.outline)),
            child: Column(children: [
              if (lines.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Text('Ürünler Nohut POS’ta.', style: TextStyle(color: nc.muted))),
              for (final (i, line) in lines.indexed) Container(
                decoration: i == 0 ? null : BoxDecoration(border: Border(top: BorderSide(color: nc.outline))),
                padding: const EdgeInsets.symmetric(vertical: 11), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(constraints: const BoxConstraints(minWidth: 34), alignment: Alignment.center, padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                    decoration: BoxDecoration(color: NohutStyle.goldSoft, borderRadius: BorderRadius.circular(9)),
                    child: Text('${line['qty'] ?? 1}×', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xff3d300b)))),
                  const SizedBox(width: 11),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${line['name'] ?? 'Ürün'}', style: TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w800, color: nc.ink)),
                    if (join(line['options']).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2),
                        child: Text(join(line['options']), style: TextStyle(fontSize: 13.5, color: nc.muted))),
                    if (join(line['removed']).isNotEmpty) choice(Icons.remove_circle_outline, nc.danger, 'Çıkar', join(line['removed'])),
                    if (join(line['extras']).isNotEmpty) choice(Icons.add_circle_outline, nc.success, 'Ekstra', join(line['extras'])),
                  ])),
                  if (line['unitPriceCents'] case final num unit when unit > 0) Padding(padding: const EdgeInsetsDirectional.only(start: 8, top: 2),
                    child: Text(money(unit.toInt() * ((line['qty'] as num?)?.toInt() ?? 1)), style: TextStyle(fontWeight: FontWeight.w700, color: nc.ink))),
                ])),
            ])),
          Padding(padding: const EdgeInsets.fromLTRB(4, 14, 4, 0), child: Row(children: [
            Expanded(child: Text('Toplam', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: nc.muted))),
            Text(money(total), key: const ValueKey('order-total'), style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: cancelled ? nc.muted : nc.heading,
                decoration: cancelled ? TextDecoration.lineThrough : null)),
          ])),
          if (!act && const {'created', 'picking'}.contains(status)) Padding(padding: const EdgeInsets.only(top: 12), child: Row(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.info_outline, size: 18, color: nc.muted), const SizedBox(width: 7),
              Expanded(child: Text(cloud ? 'Kabul Et / Hazır Nohut POS’tan veya Trendyol ekranından yapılır.'
                  : 'Kabul Et / Hazır şu an laptopta kapalı.', style: TextStyle(fontSize: 13, color: nc.muted))),
            ])),
          if (act && status == 'created') Padding(padding: const EdgeInsets.only(top: 16), child: FilledButton.icon(
            key: const ValueKey('tgo-accept'), onPressed: () { Navigator.pop(ctx); onAct('accept'); },
            icon: const Icon(Icons.check), label: const Text('Kabul Et'))),
          if (act && status == 'picking') Padding(padding: const EdgeInsets.only(top: 16), child: FilledButton.icon(
            key: const ValueKey('tgo-ready'), onPressed: () { Navigator.pop(ctx); onAct('ready'); },
            icon: const Icon(Icons.done_all), label: const Text('Hazır'))),
        ])))));
    });
}
