import 'package:flutter/material.dart';
import 'package:nohut_core/rating_trend.dart';

import 'brand.dart';
import 'ledger_ui.dart';

/// "0,05" with an arrow: green up, red down.
class StarChange extends StatelessWidget {
  const StarChange(this.change, {super.key, this.onDark = false, this.size = 13});
  final double? change;
  final bool onDark;
  final double size;
  @override
  Widget build(BuildContext context) {
    final way = starDirection(change);
    final color = way > 0 ? (onDark ? const Color(0xff9FE0B5) : NohutBrand.success) : way < 0 ? (onDark ? const Color(0xffFFB4A8) : NohutBrand.danger)
        : onDark ? const Color(0xffBFD6C8) : NohutBrand.muted;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (way != 0) Icon(way > 0 ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: size + 3, color: color),
      Text(change == null ? '—' : way == 0 ? 'Aynı' : starText(change!.abs()), style: TextStyle(fontSize: size, fontWeight: FontWeight.w800, color: color)),
    ]);
  }
}

/// The three scores of one review: delivery, packaging, taste.
class ReviewScores extends StatelessWidget {
  const ReviewScores({super.key, this.delivery, this.packaging, this.taste});
  final double? delivery, packaging, taste;
  @override
  Widget build(BuildContext context) => Wrap(spacing: 22, runSpacing: 6, children: [
    for (final (key, label, v) in [('delivery', 'Teslimat', delivery), ('service', 'Paketleme', packaging), ('flavor', 'Lezzet', taste)])
      Row(mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: NohutBrand.muted)),
        const SizedBox(width: 6), LedgerStars(v, size: 15), const SizedBox(width: 5),
        Text(starText(v, v != null && v == v.roundToDouble() ? 0 : 1), key: ValueKey('score-$key'),
          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: v != null && v < 4 ? NohutBrand.danger : NohutBrand.green)),
      ]),
  ]);
}

/// "Genel Puan" on Genel Bakış (owner 2026-12-24): how much now, how much up
/// or down, and the last six months. One row on a wide screen.
class RatingCard extends StatelessWidget {
  const RatingCard({super.key, required this.trend, this.onTap});
  final RatingTrend trend;
  final VoidCallback? onTap;

  static const _months = ['Oca', 'Şub', 'Mar', 'Nis', 'May', 'Haz', 'Tem', 'Ağu', 'Eyl', 'Eki', 'Kas', 'Ara'];
  static const _quiet = TextStyle(fontSize: 12.5, color: NohutBrand.muted);

  @override
  Widget build(BuildContext context) {
    final t = trend;
    Widget part(IconData icon, String label, double? Function(RatingSums) of) => Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 17, color: NohutBrand.muted), const SizedBox(width: 5),
        Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: NohutBrand.muted)))]),
      Text(starText(of(t.now)), style: Ledger.figure(25, color: NohutBrand.green)),
      const SizedBox(height: 2),
      StarChange(t.change(of)),
    ]));
    Widget span(String label, RatingSums? s) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, maxLines: 1, style: _quiet),
      Row(mainAxisSize: MainAxisSize.min, children: [
        Text(starText(s?.stars), style: Ledger.figure(18)), const Icon(Icons.star, size: 16, color: NohutBrand.gold), const SizedBox(width: 6),
        Text('${s?.n ?? 0} yorum', style: _quiet),
      ]),
    ]);
    Widget bar((String, RatingSums) m) {
      final v = m.$2.stars, last = m == t.months.last;
      return Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(v == null ? '' : starText(v, 1), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: last ? NohutBrand.green : NohutBrand.muted)),
        const SizedBox(height: 3),
        // From 3 stars up, so a small move can be seen.
        Container(width: 22, height: v == null ? 3 : 6 + 34 * ((v - 3) / 2).clamp(0, 1), decoration: BoxDecoration(
          color: v == null ? NohutBrand.line : last ? NohutBrand.success : NohutBrand.gold, borderRadius: BorderRadius.circular(6))),
        const SizedBox(height: 4),
        Text(_months[int.parse(m.$1.substring(5)) - 1], style: const TextStyle(fontSize: 12, color: NohutBrand.muted)),
      ]));
    }
    final head = Container(color: NohutBrand.green, padding: const EdgeInsets.fromLTRB(20, 14, 20, 14), child: Row(children: [
      ConstrainedBox(constraints: const BoxConstraints(maxWidth: 110), child: FittedBox(fit: BoxFit.scaleDown, child:
        Text(starText(t.now.stars), key: const ValueKey('rating-now'), style: const TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 42, height: 1.1, color: Colors.white)))),
      const SizedBox(width: 14),
      Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('GENEL PUAN', style: TextStyle(fontSize: 12, letterSpacing: 1.3, fontWeight: FontWeight.w800, color: Color(0xffE2C47E))),
        const SizedBox(height: 2),
        FittedBox(fit: BoxFit.scaleDown, child: LedgerStars(t.now.stars, size: 19)),
        Text('${t.now.n} yorum', style: const TextStyle(fontSize: 13, color: Color(0xffBFD6C8))),
      ])),
      const SizedBox(width: 10),
      Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
        StarChange(t.change((s) => s.stars), key: const ValueKey('rating-change'), onDark: true, size: 20),
        const Text('30 günde', style: TextStyle(fontSize: 13, color: Color(0xffBFD6C8))),
      ]),
    ]));
    final parts = Row(children: [
      part(Icons.delivery_dining_outlined, 'Teslimat', (s) => s.deliveryStars),
      part(Icons.inventory_2_outlined, 'Paketleme', (s) => s.serviceStars),
      part(Icons.restaurant_outlined, 'Lezzet', (s) => s.flavorStars),
    ]);
    final recent = span('Son 30 gün', t.recent), previous = span('Önceki 30 gün', t.previous);
    final months = Row(crossAxisAlignment: CrossAxisAlignment.end, children: [for (final m in t.months) bar(m)]);
    return Material(color: Colors.white, clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: NohutBrand.line)),
      child: InkWell(key: const ValueKey('rating-card'), onTap: onTap, child: LayoutBuilder(builder: (context, box) => box.maxWidth >= 980
        ? IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(width: 330, child: head),
            Expanded(flex: 5, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12), child: Center(child: parts))),
            const VerticalDivider(width: 1, indent: 14, endIndent: 14, color: NohutBrand.line),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12), child: Column(mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start, children: [recent, const SizedBox(height: 8), previous])),
            const VerticalDivider(width: 1, indent: 14, endIndent: 14, color: NohutBrand.line),
            Expanded(flex: 4, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12), child: Align(alignment: Alignment.bottomCenter, child: months))),
          ]))
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            head,
            Padding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 10), child: parts),
            const Divider(height: 1, indent: 18, endIndent: 18, color: NohutBrand.line),
            Padding(padding: const EdgeInsets.fromLTRB(18, 10, 12, 12), child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(flex: 4, child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [recent, const SizedBox(height: 8), previous]))),
              const SizedBox(width: 10),
              Expanded(flex: 6, child: months),
            ])),
          ]))));
  }
}
