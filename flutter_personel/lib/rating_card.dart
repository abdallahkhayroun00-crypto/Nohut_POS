/// Our stars (owner 2026-12-24): how much now and how much up or down, and on
/// every review who wrote it with its three scores.
library;

import 'package:nohut_core/rating_trend.dart';

import 'pos_api.dart' show Json;
import 'style.dart';
import 'tr.dart';
import 'trendyol_live.dart' show reviewPlatformName;
import 'week_look.dart' show fitText;

Widget starRow(double? stars, {double size = 16, Color off = const Color(0x33a98a3a)}) => Row(mainAxisSize: MainAxisSize.min, children: [
  for (var i = 1; i <= 5; i++) Icon(stars != null && stars >= i - .25 ? Icons.star_rounded : stars != null && stars >= i - .75 ? Icons.star_half_rounded : Icons.star_rounded,
    size: size, color: stars != null && stars >= i - .75 ? NohutStyle.gold : off)]);

/// "▼ 0,05" in green, red or quiet.
class StarChange extends StatelessWidget {
  const StarChange(this.change, {super.key, this.onDark = false, this.size = 13});
  final double? change;
  final bool onDark;
  final double size;
  @override
  Widget build(BuildContext context) {
    final way = starDirection(change), nc = context.nohut;
    final color = way > 0 ? (onDark ? const Color(0xff9FE0B5) : nc.success) : way < 0 ? (onDark ? const Color(0xffFFB4A8) : nc.danger)
        : onDark ? const Color(0xffBFD6C8) : nc.muted;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (way != 0) Icon(way > 0 ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: size + 3, color: color),
      Text(change == null ? '—' : way == 0 ? 'Aynı' : starText(change!.abs()), style: TextStyle(fontSize: size, fontWeight: FontWeight.w800, color: color)),
    ]);
  }
}

/// "Genel Puan" on the Yönetici home page.
class RatingCard extends StatelessWidget {
  const RatingCard({super.key, required this.trend, this.onTap});
  final RatingTrend trend;
  final VoidCallback? onTap;

  static const _months = ['Oca', 'Şub', 'Mar', 'Nis', 'May', 'Haz', 'Tem', 'Ağu', 'Eyl', 'Eki', 'Kas', 'Ara'];

  @override
  Widget build(BuildContext context) {
    final t = trend;
    if (t.now.stars == null) return const SizedBox.shrink();
    final nc = context.nohut;
    Widget part(IconData icon, String label, double? Function(RatingSums) of) => Expanded(child: Column(children: [
      Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 16, color: nc.muted), const SizedBox(width: 5),
        Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: nc.muted)))]),
      Text(starText(of(t.now)), style: TextStyle(fontSize: 24, height: 1.3, fontWeight: FontWeight.w900, color: nc.heading)),
      StarChange(t.change(of)),
    ]));
    Widget span(String label, RatingSums? s) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: nc.muted)),
      const SizedBox(height: 2),
      Row(children: [
        Text(starText(s?.stars), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: nc.ink)),
        const Icon(Icons.star_rounded, size: 17, color: NohutStyle.gold), const SizedBox(width: 6),
        Flexible(child: Text('${s?.n ?? 0} yorum', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: nc.muted))),
      ]),
    ]);
    Widget bar((String, RatingSums) m) {
      final v = m.$2.stars, last = m == t.months.last;
      return Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(v == null ? '' : starText(v, 1), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: last ? nc.heading : nc.muted)),
        const SizedBox(height: 3),
        // From 3 stars up, so a small move can be seen.
        Container(width: 20, height: v == null ? 3 : 6 + 34 * ((v - 3) / 2).clamp(0, 1), decoration: BoxDecoration(
          color: v == null ? nc.outline : last ? nc.success : NohutStyle.gold, borderRadius: BorderRadius.circular(6))),
        const SizedBox(height: 4),
        Container(height: 18, alignment: Alignment.center, padding: const EdgeInsets.symmetric(horizontal: 2),
          child: fitText('${tr(_months[int.parse(m.$1.substring(5)) - 1])}¦', TextStyle(fontSize: 12, color: nc.muted))),
      ]));
    }
    return Material(color: nc.card, clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: nc.outline)),
      child: InkWell(key: const ValueKey('rating-card'), onTap: onTap, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(color: nc.brandPanel, padding: const EdgeInsetsDirectional.fromSTEB(16, 13, 16, 14), child: Row(children: [
          Text(starText(t.now.stars), key: const ValueKey('rating-now'),
            style: const TextStyle(fontFamily: 'Bree', fontSize: 40, height: 1.1, color: Colors.white)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('GENEL PUAN', maxLines: 1, style: TextStyle(fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: Color(0xffE2C47E))),
            FittedBox(fit: BoxFit.scaleDown, child: starRow(t.now.stars, size: 19, off: const Color(0x44ffffff))),
            Text('${t.now.n} yorum', maxLines: 1, style: const TextStyle(fontSize: 12.5, color: Color(0xffBFD6C8))),
          ])),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            StarChange(t.change((s) => s.stars), key: const ValueKey('rating-change'), onDark: true, size: 19),
            const Text('30 günde', style: TextStyle(fontSize: 12.5, color: Color(0xffBFD6C8))),
          ]),
        ])),
        if (t.now.parts > 0) Padding(padding: const EdgeInsets.fromLTRB(10, 12, 10, 10), child: Row(children: [
          part(Icons.delivery_dining_outlined, 'Teslimat', (s) => s.deliveryStars),
          part(Icons.inventory_2_outlined, 'Paketleme', (s) => s.serviceStars),
          part(Icons.restaurant_outlined, 'Lezzet', (s) => s.flavorStars),
        ])),
        Divider(height: 1, indent: 16, endIndent: 16, color: nc.outline),
        // Both shapes in one (owner 2026-12-24): the 30 days and beside them
        // the months.
        Padding(padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 10, 12), child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(flex: 4, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            span('Son 30 gün', t.recent), const SizedBox(height: 8), span('Önceki 30 gün', t.previous)])),
          if (t.months.length > 1) ...[const SizedBox(width: 10),
            Expanded(flex: 6, child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [for (final m in t.months) bar(m)]))],
        ])),
      ])));
  }
}

/// One review, the same for Yönetici and Personel.
class ReviewTile extends StatelessWidget {
  const ReviewTile({super.key, required this.review, required this.date});
  final Json review;
  final String date;

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, r = review;
    double? stars(Object? v) => v is num ? v / 10 : null;
    final name = '${r['customerName'] ?? ''}'.trim(), comment = '${r['comment'] ?? ''}'.trim(), reply = '${r['replyText'] ?? ''}'.trim();
    final average = RatingSums.of(r).stars;
    final (word, color) = switch ('${r['replyStatus']}') {
      'answered' => ('Yanıtlandı', nc.success), 'pendingApproval' => ('Onay bekliyor', nc.warning), 'rejected' => ('Reddedildi', nc.danger),
      'external' => ('Panelden yanıtlanır', nc.muted), _ => ('Yanıt bekliyor', nc.muted)};
    Widget part(String key, String label) {
      final v = stars(r[key]);
      return Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: nc.muted))),
          const SizedBox(width: 5),
          Text(v == null ? '—' : starText(v, v == v.roundToDouble() ? 0 : 1), key: ValueKey('score-$key'),
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: v != null && v < 4 ? nc.danger : nc.heading)),
        ]),
        const SizedBox(height: 2),
        FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: starRow(v)),
      ]));
    }
    return Card(child: Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (average != null) Container(width: 46, height: 46, alignment: Alignment.center, margin: const EdgeInsetsDirectional.only(end: 11),
          decoration: BoxDecoration(color: average < 4 ? nc.dangerSoft : nc.successSoft, borderRadius: BorderRadius.circular(13)),
          child: Text(starText(average, 1), style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: average < 4 ? nc.danger : nc.success))),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(name.isEmpty ? '${reviewPlatformName(r['platform'])}¦' : '$name¦', key: const ValueKey('review-customer'), maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: nc.ink))),
            const SizedBox(width: 8),
            Text(word, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
          ]),
          Text([if (name.isNotEmpty) reviewPlatformName(r['platform']), date, if (r['orderNumber'] != null) '#${r['orderNumber']}'].join(' · '),
            maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: nc.muted)),
        ])),
      ]),
      if (r['flavor'] != null || r['service'] != null || r['delivery'] != null) Container(margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9), decoration: BoxDecoration(color: nc.background, borderRadius: BorderRadius.circular(12)),
        child: Row(children: [part('delivery', 'Teslimat'), const SizedBox(width: 8), part('service', 'Paketleme'), const SizedBox(width: 8), part('flavor', 'Lezzet')])),
      if (r['platform'] == 'trendyol_go') Padding(padding: const EdgeInsets.only(top: 7),
        child: Text(r['deliveryMinutesEstimate'] is int
            ? 'Tahmini teslimat süresi: ${r['deliveryMinutesEstimate']} dk' : 'Teslimat süresi: —',
          key: const ValueKey('review-delivery-duration'), style: TextStyle(fontSize: 12.5, color: nc.muted))),
      if (comment.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 9), child: Text('$comment¦', style: const TextStyle(fontSize: 15, height: 1.3))),
      if (r['products'] is List && (r['products'] as List).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 7),
        child: Text((r['products'] as List).join(' · '), style: TextStyle(color: nc.muted, fontSize: 12.5))),
      if (reply.isNotEmpty) Container(width: double.infinity, margin: const EdgeInsets.only(top: 9), padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: nc.successSoft, borderRadius: BorderRadius.circular(10)),
        child: Text('${tr('Yanıtınız')}: $reply¦', style: const TextStyle(fontSize: 13.5))),
    ])));
  }
}
