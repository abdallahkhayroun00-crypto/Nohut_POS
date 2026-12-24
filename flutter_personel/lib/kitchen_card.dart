/// "Bugün kaç falafel, kaç dürüm" on both home pages (owner 2026-12-24):
/// counted by Nohut POS, online included, one card in two halves.
library;

import 'cloud_link.dart';
import 'cloud_overview.dart' show DayDeltas;
import 'style.dart';
import 'tr.dart';
import 'work_page.dart' show WorkFormat;

class KitchenCard extends StatefulWidget {
  const KitchenCard({super.key, required this.link, this.now});
  final CloudLink link;
  final DateTime? now;
  @override
  State<KitchenCard> createState() => _KitchenCardState();
}

class _KitchenCardState extends State<KitchenCard> {
  @override
  void initState() { super.initState(); widget.link.loadKitchen(); }

  @override
  void didUpdateWidget(KitchenCard old) { super.didUpdateWidget(old); widget.link.loadKitchen(); }

  static double? _change(int now, int before) => before <= 0 ? null : (now - before) * 100 / before;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(valueListenable: widget.link.kitchen, builder: (context, k, _) {
    // An older Nohut POS does not count yet.
    if (k == null) return const SizedBox.shrink();
    final nc = context.nohut, at = (widget.now ?? DateTime.now()).toUtc().add(const Duration(hours: 3));
    final fresh = k.day == WorkFormat.iso(at), minute = at.hour * 60 + at.minute;
    final y = k.yesterday(minute), w = k.weekAgo(minute);
    Widget half(IconData icon, String label, int n, Color color, String key, int day, int week) => Expanded(child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 0), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(icon, size: 20, color: color), const SizedBox(width: 8),
          Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: nc.muted)))]),
        const SizedBox(height: 4),
        Text(fresh ? '$n' : '—', key: ValueKey(key), style: TextStyle(fontSize: 32, height: 1.15, fontWeight: FontWeight.w900, color: color)),
        const SizedBox(height: 4),
        if (fresh) DayDeltas(_change(n, day), _change(n, week)),
      ])));
    final note = !fresh ? 'Nohut POS açılınca güncellenir.' : [
      k.onlineFalafel + k.onlineWraps == 0 ? 'Bugün hazırlanan · online dahil' : 'Online: ${k.onlineFalafel} falafel, ${k.onlineWraps} dürüm',
      if (k.unlinked > 0) '${k.unlinked} online ürün eşleşmedi',
    ].join(' · ');
    return Padding(padding: const EdgeInsets.only(bottom: 12), child: Container(key: const ValueKey('kitchen-card'),
      decoration: BoxDecoration(color: nc.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: nc.outline)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          half(Icons.bubble_chart_outlined, 'Falafel¦kart', k.falafel, nc.heading, 'kitchen-falafel', y.falafel, w.falafel),
          VerticalDivider(width: 1, color: nc.outline, indent: 14),
          half(Icons.kebab_dining_outlined, 'Dürüm¦kart', k.wraps, Theme.of(context).brightness == Brightness.dark ? NohutStyle.gold : const Color(0xff9B6F24), 'kitchen-wraps', y.wraps, w.wraps),
        ])),
        Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: Text(note, maxLines: 2, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, color: nc.muted))),
      ])));
  });
}
