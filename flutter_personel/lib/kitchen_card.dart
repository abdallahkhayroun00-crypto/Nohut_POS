/// "Bugün kaç falafel, kaç dürüm" on both home pages (owner 2026-12-24):
/// counted by Nohut POS, online included, one card in two halves.
library;

import 'package:nohut_core/kitchen_count.dart' show KitchenDay;

import 'cloud_link.dart';
import 'cloud_overview.dart' show DayDeltas;
import 'style.dart';
import 'team_week.dart' show SideSwipe;
import 'tr.dart';
import 'work_page.dart' show WorkFormat;

class KitchenCard extends StatefulWidget {
  const KitchenCard({super.key, required this.link, this.now, this.day});
  final CloudLink link;
  final DateTime? now;
  /// The day chosen on the page; today when null.
  final String? day;
  @override
  State<KitchenCard> createState() => _KitchenCardState();
}

class _KitchenCardState extends State<KitchenCard> {
  @override
  void initState() { super.initState(); widget.link.loadKitchen(); }

  @override
  void didUpdateWidget(KitchenCard old) { super.didUpdateWidget(old); widget.link.loadKitchen(); }

  /// Days before the chosen one (owner 2026-12-24: "swipe and see dün").
  int back = 0;

  static double? _change(int now, int? before) => before == null || before <= 0 ? null : (now - before) * 100 / before;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(valueListenable: widget.link.kitchen, builder: (context, k, _) {
    // An older Nohut POS does not count yet.
    if (k == null) return const SizedBox.shrink();
    final nc = context.nohut, at = (widget.now ?? DateTime.now()).toUtc().add(const Duration(hours: 3));
    final today = WorkFormat.iso(at), minute = at.hour * 60 + at.minute;
    final base = widget.day ?? today, day = KitchenDay.shift(base, -back), n = k.on(day), live = day == today;
    if (widget.day != null && widget.day != today && k.on(base) == null) return const SizedBox.shrink();
    final before = KitchenDay.shift(day, -1), week = KitchenDay.shift(day, -7);
    // Today until this minute, an earlier day as a whole.
    final (yf, yw) = live ? (k.yesterday(minute).falafel, k.yesterday(minute).wraps) : (k.on(before)?.falafel ?? 0, k.on(before)?.wraps ?? 0);
    final (wf, ww) = live ? (k.weekAgo(minute).falafel, k.weekAgo(minute).wraps) : (k.on(week)?.falafel ?? 0, k.on(week)?.wraps ?? 0);
    final canBack = back < KitchenDay.daysBack && k.on(before) != null;
    void move(int by) { if (by < 0 ? canBack : back > 0) setState(() => back -= by); }
    Widget arrow(String key, String tip, IconData icon, VoidCallback? go) => IconButton(key: ValueKey(key), tooltip: tip, visualDensity: VisualDensity.compact,
        color: nc.heading, onPressed: go, icon: Icon(icon));
    Widget half(IconData icon, String label, int? n, Color color, String key, int? day, int? week) => Expanded(child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 0), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(icon, size: 20, color: color), const SizedBox(width: 8),
          Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: nc.muted)))]),
        const SizedBox(height: 4),
        Text(n == null ? '—' : '$n', key: ValueKey(key), style: TextStyle(fontSize: 32, height: 1.15, fontWeight: FontWeight.w900, color: color)),
        const SizedBox(height: 4),
        if (n != null) DayDeltas(_change(n, day), _change(n, week), before: live ? 'Dün' : 'Önceki gün'),
      ])));
    final dishes = k.dishes, dn = dishes?.on(day);
    final dy = dishes?.on(before), dw = dishes?.on(week);
    final db = live ? dishes?.yesterday(minute) : null, dl = live ? dishes?.weekAgo(minute) : null;
    final op = dn?.onlinePortions ?? 0, ot = dn?.onlineFatte ?? 0;
    final online = (n?.onlineFalafel ?? 0) + (n?.onlineWraps ?? 0) + op + ot;
    final gold = Theme.of(context).brightness == Brightness.dark ? NohutStyle.gold : const Color(0xff9B6F24);
    final note = n == null ? 'Nohut POS açılınca güncellenir.' : [
      online == 0 ? '${live ? 'Bugün hazırlanan' : 'Hazırlanan'} · online dahil' : 'Online: ${n.onlineFalafel} falafel, ${n.onlineWraps} dürüm',
      if (dn != null && op + ot > 0) 'Online: $op porsiyon, $ot fatte',
      if (live && k.unlinked > 0) '${k.unlinked} online ürün eşleşmedi',
    ].join(' · ');
    return SideSwipe(key: const ValueKey('kitchen-swipe'), onMove: move, child: Container(key: const ValueKey('kitchen-card'),
      decoration: BoxDecoration(color: nc.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: nc.outline)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 6, 0), child: Row(children: [
          Expanded(child: Text(live ? 'Bugün' : day == KitchenDay.shift(today, -1) ? 'Dün' : WorkFormat.day(day), key: const ValueKey('kitchen-day'),
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: nc.heading))),
          arrow('kitchen-prev', 'Önceki gün', Icons.chevron_left, canBack ? () => move(-1) : null),
          arrow('kitchen-next', 'Sonraki gün', Icons.chevron_right, back > 0 ? () => move(1) : null),
        ])),
        IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          half(Icons.bubble_chart_outlined, 'Falafel¦kart', n?.falafel, nc.heading, 'kitchen-falafel', yf, wf),
          VerticalDivider(width: 1, color: nc.outline, indent: 14),
          half(Icons.kebab_dining_outlined, 'Dürüm¦kart', n?.wraps, Theme.of(context).brightness == Brightness.dark ? NohutStyle.gold : const Color(0xff9B6F24), 'kitchen-wraps', yw, ww),
        ])),
        Divider(height: 14, color: nc.outline, indent: 16, endIndent: 16),
        IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          half(Icons.restaurant_outlined, 'Porsiyon¦kart', dn?.portions, nc.heading, 'kitchen-portions', db?.portions ?? dy?.portions, dl?.portions ?? dw?.portions),
          VerticalDivider(width: 1, color: nc.outline, indent: 14),
          half(Icons.rice_bowl_outlined, 'Fatte', dn?.fatte, gold, 'kitchen-fatte', db?.fatte ?? dy?.fatte, dl?.fatte ?? dw?.fatte),
        ])),
        Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: Text(note, maxLines: 2, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, color: nc.muted))),
      ])));
  });
}
