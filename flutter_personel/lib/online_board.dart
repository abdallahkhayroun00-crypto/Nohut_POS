
import 'tr.dart';
import 'pos_api.dart' show Json, money;
import 'style.dart';
import 'tables_board.dart' show boardDuration, boardMinutes;

/// Online Siparişler laid out like the Windows POS Sipariş Merkezi (owner
/// 2026-12-19): Yeni / Hazırlanıyor / Hazır lanes with counts and late
/// flags, the day's online total, and the finished orders folded below.
const onlineLanes = [
  ('Yeni', 'Onay bekliyor', Icons.notifications_active_outlined, Color(0xff325577)),
  ('Hazırlanıyor', 'Mutfakta', Icons.restaurant_outlined, Color(0xffB7791F)),
  ('Hazır', 'Kurye bekliyor', Icons.shopping_bag_outlined, Color(0xff2E7D4F)),
];

/// 0 Yeni, 1 Hazırlanıyor, 2 Hazır, 3 finished (delivered / cancelled).
int onlineLane(Json o) => switch ('${o['status'] ?? ''}'.trim().toLowerCase()) {
      'created' || 'new' || 'yeni' => 0,
      'picking' || 'accepted' || 'preparing' || 'hazırlanıyor' => 1,
      'invoiced' || 'ready' || 'hazır' => 2,
      _ => 3,
    };

bool onlineCancelled(Json o) =>
    o['cancelled'] == true || const {'cancelled', 'unsupplied'}.contains('${o['status'] ?? ''}'.trim().toLowerCase());

String onlineStatusLabel(Json o) => switch ('${o['status'] ?? ''}'.trim().toLowerCase()) {
      'created' => 'Yeni',
      'picking' => 'Hazırlanıyor',
      'invoiced' => 'Hazır',
      'shipped' => 'Yolda',
      'delivered' => 'Teslim edildi',
      'cancelled' => 'İptal',
      'unsupplied' => 'Tedarik edilemedi',
      final s => s.isEmpty ? '—' : '${o['status']}',
    };

Color platformColor(String source) => switch (source) {
      'Trendyol Go' || 'Trendyol' => const Color(0xffF27A1A),
      'Yemeksepeti' => const Color(0xffE91E63),
      'Migros Yemek' || 'Migros' => const Color(0xffEF642B),
      _ => NohutStyle.gold,
    };

int _cents(Json o) => o['totalCents'] is num ? (o['totalCents'] as num).toInt() : 0;

class OnlineBoard extends StatelessWidget {
  const OnlineBoard({super.key, required this.orders, required this.now, this.onTap, this.defaultSource = 'Trendyol Go'});
  final List<Json> orders;
  final DateTime now;
  final ValueChanged<Json>? onTap;
  final String defaultSource;

  bool _late(Json o, int lane) => lane == 0 ? boardMinutes(o, now) >= 5 : lane == 1 ? boardMinutes(o, now) >= 30 : false;

  @override
  Widget build(BuildContext context) {
    final lanes = List.generate(3, (i) => orders.where((o) => onlineLane(o) == i).toList());
    final done = orders.where((o) => onlineLane(o) == 3).toList();
    final sold = orders.where((o) => !onlineCancelled(o)).toList();
    final total = sold.fold<int>(0, (n, o) => n + _cents(o));
    final nc = context.nohut;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Dark theme: the POS colours are lightened so they stay readable.
    Color tone(Color c) => dark ? Color.lerp(c, Colors.white, .45)! : c;

    Widget tile(int? i, String label, String value, IconData icon, Color color, {String? note, bool alert = false}) => Container(
          key: ValueKey('online-tile-${i ?? 'total'}'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: alert ? color.withValues(alpha: .08) : nc.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: alert ? color.withValues(alpha: .5) : nc.outline),
          ),
          child: Row(children: [
            Container(width: 38, height: 38,
                decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, color: color, size: 21)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: nc.muted, fontWeight: FontWeight.w600)),
              Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: alert ? color : nc.ink)),
              if (note != null)
                Text(note, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w700)),
            ])),
          ]),
        );

    final tiles = [
      for (var i = 0; i < 3; i++)
        () {
          final late = lanes[i].where((o) => _late(o, i)).length;
          final m = onlineLanes[i];
          return tile(i, m.$1, '${lanes[i].length}', m.$3, tone(late > 0 ? const Color(0xffB3261E) : m.$4),
              note: late > 0 ? '$late gecikmede' : m.$2, alert: (i == 0 && lanes[i].isNotEmpty) || late > 0);
        }(),
      tile(null, 'Bugün · ${sold.length} sipariş', money(total), Icons.payments_outlined, tone(NohutStyle.green)),
    ];

    Widget lane(int i) {
      final m = (onlineLanes[i].$1, onlineLanes[i].$2, onlineLanes[i].$3, tone(onlineLanes[i].$4));
      return Container(
        key: ValueKey('online-lane-$i'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: nc.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: nc.outline)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(width: 4, height: 18, decoration: BoxDecoration(color: m.$4, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 8),
            Expanded(child: Text(m.$1, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: nc.ink))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: m.$4.withValues(alpha: .12), borderRadius: BorderRadius.circular(10)),
              child: Text('${lanes[i].length}', style: TextStyle(color: m.$4, fontWeight: FontWeight.w800)),
            ),
          ]),
          const SizedBox(height: 8),
          if (lanes[i].isEmpty)
            Padding(padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text('Bu aşamada sipariş yok', textAlign: TextAlign.center, style: TextStyle(color: nc.muted, fontSize: 13)))
          else
            for (final o in lanes[i]) OnlineOrderRow(order: o, now: now, late: _late(o, i), defaultSource: defaultSource,
                onTap: onTap == null ? null : () => onTap!(o)),
        ]),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (context, box) {
        final cols = box.maxWidth >= 900 ? 4 : 2;
        final w = (box.maxWidth - 10 * (cols - 1)) / cols;
        return Wrap(spacing: 10, runSpacing: 10, children: [for (final t in tiles) SizedBox(width: w, child: t)]);
      }),
      const SizedBox(height: 14),
      LayoutBuilder(builder: (context, box) {
        if (box.maxWidth < 830) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < 3; i++) ...[if (i > 0) const SizedBox(height: 12), lane(i)],
          ]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < 3; i++) ...[if (i > 0) const SizedBox(width: 12), Expanded(child: lane(i))],
        ]);
      }),
      if (done.isNotEmpty) ...[
        const SizedBox(height: 14),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            key: const ValueKey('online-done'),
            leading: Icon(Icons.task_alt, color: nc.heading),
            title: Text('Bugün · Tamamlanan ve iptal edilenler (${done.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
            childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            children: [
              for (final o in done) OnlineOrderRow(order: o, now: now, defaultSource: defaultSource,
                  onTap: onTap == null ? null : () => onTap!(o)),
            ],
          ),
        ),
      ],
    ]);
  }
}

class OnlineOrderRow extends StatelessWidget {
  const OnlineOrderRow({super.key, required this.order, required this.now, this.onTap, this.late = false, this.defaultSource = 'Trendyol Go'});
  final Json order;
  final DateTime now;
  final VoidCallback? onTap;
  final bool late;
  final String defaultSource;

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final o = order;
    final source = '${o['source'] ?? defaultSource}';
    final color = platformColor(source);
    final number = '${o['dailyNumber'] ?? o['orderNumber'] ?? o['id'] ?? ''}';
    final cancelled = onlineCancelled(o);
    final red = Theme.of(context).brightness == Brightness.dark ? const Color(0xffFF8A80) : const Color(0xffB3261E);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: nc.raised,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: ValueKey('online-order-$number'),
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(12),
                border: Border.all(color: late ? red.withValues(alpha: .6) : nc.outline)),
            clipBehavior: Clip.antiAlias,
            child: IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(width: 4, color: color),
                Expanded(child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
                  child: Row(children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('#$number', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: nc.ink,
                          decoration: cancelled ? TextDecoration.lineThrough : null)),
                      Text('$source · ${onlineStatusLabel(o)} · ${boardDuration(boardMinutes(o, now))}',
                          maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: late ? red : nc.muted)),
                    ])),
                    Text(money(_cents(o)), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5,
                        color: cancelled ? nc.muted : nc.ink)),
                    if (onTap != null) Icon(Icons.chevron_right, size: 18, color: nc.muted),
                  ]),
                )),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// One platform order: items, choices, note, total; Kabul Et / Hazır where the
/// POS allows it.
Future<void> showPlatformOrder(BuildContext context, Json order,
    {bool canWrite = false, bool cloud = false, void Function(String action)? onAct}) {
  final status = '${order['status'] ?? ''}'.trim().toLowerCase();
  final trendyol = '${order['source'] ?? 'Trendyol Go'}'.startsWith('Trendyol');
  final act = trendyol && canWrite && onAct != null && '${order['packageId'] ?? ''}'.isNotEmpty;
  final lines = [if (order['lines'] is List) for (final l in order['lines'] as List) if (l is Map) l];
  String join(Object? v) => v is List ? v.join(', ') : '';
  String choices(Map l) => [
        if (join(l['options']).isNotEmpty) join(l['options']),
        if (join(l['removed']).isNotEmpty) 'Çıkar: ${join(l['removed'])}',
        if (join(l['extras']).isNotEmpty) 'Ekstra: ${join(l['extras'])}',
      ].join(' · ');
  return showModalBottomSheet<void>(
    context: context, isScrollControlled: true, showDragHandle: true,
    builder: (ctx) => SafeArea(child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.78),
        child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${order['source'] ?? 'Trendyol Go'} #${order['dailyNumber'] ?? order['orderNumber'] ?? ''}',
              style: const TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 27)),
            Text([if (order['orderNumber'] != null) 'Platform no: ${order['orderNumber']}', onlineStatusLabel(order)].join(' · ')),
            const Divider(height: 22),
            for (final line in lines)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${line['qty'] ?? 1} × ${line['name'] ?? 'Ürün'}'),
                subtitle: choices(line).isEmpty ? null : Text(choices(line)),
              ),
            if (lines.isEmpty) Text('Ürünler Nohut POS’ta.', style: TextStyle(color: ctx.nohut.muted)),
            if ('${order['customerNote'] ?? ''}'.trim().isNotEmpty) Text('Not: ${order['customerNote']}'),
            const Divider(),
            Text('Toplam: ${money(_cents(order))}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            if (!act && const {'created', 'picking'}.contains(status))
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Text(!trendyol ? 'Kabul Et / Hazır platformun kendi ekranından yapılır.'
                    : cloud ? 'Kabul Et / Hazır Nohut POS’tan veya Trendyol ekranından yapılır.'
                    : 'Kabul Et / Hazır şu an laptopta kapalı.')),
            if (act && status == 'created')
              Padding(padding: const EdgeInsets.only(top: 18), child: FilledButton.icon(
                key: const ValueKey('tgo-accept'),
                onPressed: () { Navigator.pop(ctx); onAct('accept'); },
                icon: const Icon(Icons.check), label: const Text('Kabul Et'))),
            if (act && status == 'picking')
              Padding(padding: const EdgeInsets.only(top: 18), child: FilledButton.icon(
                key: const ValueKey('tgo-ready'),
                onPressed: () { Navigator.pop(ctx); onAct('ready'); },
                icon: const Icon(Icons.done_all), label: const Text('Hazır'))),
          ],
        )),
      ),
    )),
  );
}
