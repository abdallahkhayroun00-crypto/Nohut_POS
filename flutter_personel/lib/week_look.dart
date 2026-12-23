/// The look the owner chose for plans and hours (2026-12-23): a dark green
/// panel with gold capitals, one colour per person, and the seven days as
/// bars: a full bar was worked, a dashed one is planned. Used by Ekip,
/// Mesai and Vardiya.
library;

import 'dart:ui' show PathMetric;

import 'style.dart';
import 'tr.dart';
import 'work_page.dart' show WorkFormat;

const weekSoft = Color(0xffa9c6b8), weekGold = Color(0xffe2c47e), weekLive = Color(0xff7ed6a5), weekDeep = Color(0xff0c2e22);

/// One colour per person, on the green panel and on a card.
const weekBright = [Color(0xff2E9466), Color(0xffc79a3f), Color(0xff4b93bd), Color(0xffb06a9f), Color(0xffd07a4f), Color(0xff7f8f3a)];
const weekSolid = [Color(0xff1F7A52), Color(0xffa5722a), Color(0xff2E6F95), Color(0xff8A4F7D), Color(0xffB5643A), Color(0xff66742c)];

/// Clock times read from left to right in Arabic too.
String ltrText(String s) => rtl ? '\u2066$s\u2069' : s;

/// "21 – 27 Ara", or "28 Ara – 3 Oca".
String weekRange(String monday) {
  final a = WorkFormat.day(monday).split(' '), b = WorkFormat.day(WorkFormat.addDays(monday, 6)).split(' ');
  return a[2] == b[2] ? '${a[1]} – ${b[1]} ${b[2]}' : '${a[1]} ${a[2]} – ${b[1]} ${b[2]}';
}

/// "Bu hafta", "Geçen hafta", "Gelecek hafta", or nothing.
String weekName(String monday, String current) => switch (WorkFormat.parse(monday).difference(WorkFormat.parse(current)).inDays) {
  0 => 'Bu hafta', 7 => 'Gelecek hafta', -7 => 'Geçen hafta', _ => ''};

Widget fitText(String text, TextStyle style) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1, style: style));

/// One day of [WeekBars].
class WeekDay {
  const WeekDay(this.date, {this.worked = 0, this.planned = 0, this.from, this.off = false});
  final String date;
  /// Minutes.
  final int worked, planned;
  /// When the day starts, "10:00".
  final String? from;
  final bool off;
}

/// Seven bars, as high as the hours of the day.
class WeekBars extends StatelessWidget {
  const WeekBars({super.key, required this.days, required this.today, required this.color, this.onDark = false, this.onTap, this.keyFor});
  final List<WeekDay> days;
  final String today;
  final Color color;
  final bool onDark;
  final void Function(String date)? onTap;
  final Key? Function(String date)? keyFor;
  static const _height = 54.0;

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, dark = Theme.of(context).brightness == Brightness.dark;
    // Twelve hours fill the height, a longer day sets its own scale.
    final top = [720, for (final d in days) ...[d.worked, d.planned]].reduce((a, b) => a > b ? a : b);
    final ink = onDark ? Colors.white : nc.ink, soft = onDark ? weekSoft : nc.muted;
    final line = !onDark && dark ? Color.lerp(color, Colors.white, .35)! : color;
    double high(int m) => m <= 0 ? 0 : (m / top * _height).clamp(8, _height).toDouble();
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final d in days) Expanded(child: InkWell(
      key: keyFor?.call(d.date), onTap: onTap == null ? null : () => onTap!(d.date), borderRadius: BorderRadius.circular(12),
      child: Container(margin: const EdgeInsets.symmetric(horizontal: 1), padding: const EdgeInsets.fromLTRB(3, 6, 3, 6),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(12),
            color: d.date != today ? null : onDark ? Colors.white.withValues(alpha: .1) : NohutStyle.gold.withValues(alpha: .18)),
        child: Column(children: [
          SizedBox(height: _height, child: Stack(alignment: Alignment.bottomCenter, children: [
            if (d.planned > 0) CustomPaint(painter: _Dashed(line, onDark ? .22 : dark ? .3 : .16),
                child: SizedBox(width: 28, height: high(d.planned))),
            if (d.worked > 0) Container(width: 28, height: high(d.worked),
                decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.vertical(top: Radius.circular(7)))),
          ])),
          Container(height: 1.5, color: onDark ? Colors.white24 : nc.outline),
          const SizedBox(height: 4),
          fitText(d.off ? 'İzinli' : d.from ?? '–', TextStyle(fontSize: 13, height: 1.25, fontWeight: FontWeight.w800, color: d.off || d.from == null ? soft : ink)),
          fitText(WorkFormat.day(d.date).split(' ').first, TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600,
              color: d.date != today ? soft : onDark ? weekGold : nc.ink)),
        ]))))]);
  }
}

class _Dashed extends CustomPainter {
  _Dashed(this.color, this.fill);
  final Color color;
  final double fill;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndCorners((Offset.zero & size).deflate(.75), topLeft: const Radius.circular(7), topRight: const Radius.circular(7)));
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: fill));
    final pen = Paint()..color = color.withValues(alpha: .8)..style = PaintingStyle.stroke..strokeWidth = 1.4;
    for (final PathMetric m in path.computeMetrics()) {
      for (var at = 0.0; at < m.length; at += 7) { canvas.drawPath(m.extractPath(at, at + 4), pen); }
    }
  }
  @override
  bool shouldRepaint(_Dashed old) => old.color != color || old.fill != fill;
}

/// The day number over the weekday; today on green.
class DateSquare extends StatelessWidget {
  const DateSquare(this.date, {super.key, required this.today});
  final String date;
  final bool today;
  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, parts = WorkFormat.day(date).split(' ');
    return Container(width: 48, padding: const EdgeInsets.symmetric(vertical: 4), decoration: BoxDecoration(color: today ? nc.brandPanel : null, borderRadius: BorderRadius.circular(11)),
      child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
        Text(parts[1], style: TextStyle(fontSize: 18, height: 1.1, fontWeight: FontWeight.w800, color: today ? Colors.white : nc.ink)),
        fitText(parts[0], TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: today ? weekGold : nc.muted)),
      ]));
  }
}

/// The green panel over a week: a title in gold, one large number, the hours
/// against the plan, and the seven bars.
class WeekPanel extends StatelessWidget {
  const WeekPanel({super.key, required this.title, required this.value, this.badge, this.side = const [], this.progress, this.note,
      required this.bars, this.footer});
  final String title, value;
  final Widget? badge;
  /// Short lines beside the large number.
  final List<String> side;
  final double? progress;
  final String? note;
  final Widget bars;
  final Widget? footer;
  @override
  Widget build(BuildContext context) => Material(color: context.nohut.brandPanel, borderRadius: BorderRadius.circular(18), clipBehavior: Clip.antiAlias,
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(upperTr(title), maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: weekGold))),
          if (badge != null) badge!,
        ]),
        const SizedBox(height: 6),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: Align(alignment: AlignmentDirectional.centerStart,
              child: fitText(value, const TextStyle(fontSize: 34, height: 1.15, fontWeight: FontWeight.w800, color: Colors.white)))),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final s in side) Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: weekSoft))])),
        ]),
        if (progress != null) Padding(padding: const EdgeInsets.only(top: 10), child: ClipRRect(borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(minHeight: 7, value: progress!.clamp(0, 1).toDouble(), color: weekGold, backgroundColor: Colors.white.withValues(alpha: .15)))),
        if (note != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(note!, style: const TextStyle(fontSize: 13, color: weekSoft))),
      ])),
      Container(color: weekDeep, padding: const EdgeInsets.fromLTRB(8, 8, 8, 6), child: bars),
      if (footer != null) DecoratedBox(decoration: const BoxDecoration(color: weekDeep, border: Border(top: BorderSide(color: Colors.white12))), child: footer!),
    ]));
}

/// One day of a list under the panel: the date, what was done, a coloured
/// edge when there is something.
class WeekRow extends StatelessWidget {
  const WeekRow({super.key, required this.date, required this.today, required this.title, this.sub, this.value, this.edge, this.quiet = false,
      this.struck = false, this.soft = false, this.trailing, this.onTap, this.first = false});
  final String date, title;
  /// [soft]: planned, not worked yet.
  final bool today, quiet, struck, first, soft;
  final String? sub, value;
  final Color? edge;
  final Widget? trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, dark = Theme.of(context).brightness == Brightness.dark;
    final strong = soft ? nc.muted : edge == null ? nc.ink : dark ? Color.lerp(edge, Colors.white, .45)! : edge!;
    return InkWell(onTap: onTap, child: Container(constraints: const BoxConstraints(minHeight: 58),
      decoration: BoxDecoration(border: BorderDirectional(start: BorderSide(color: edge ?? Colors.transparent, width: 5),
          top: first ? BorderSide.none : BorderSide(color: nc.outline))),
      padding: const EdgeInsetsDirectional.fromSTEB(8, 5, 6, 5),
      child: Row(children: [
        DateSquare(date, today: today), const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(fontSize: quiet ? 14.5 : 16.5, fontWeight: quiet ? FontWeight.w500 : FontWeight.w800, color: quiet ? nc.muted : nc.ink,
              decoration: struck ? TextDecoration.lineThrough : null)),
          if ((sub ?? '').isNotEmpty) Text(sub!, style: TextStyle(fontSize: 13, color: nc.muted)),
        ])),
        if (value != null) Padding(padding: const EdgeInsetsDirectional.only(start: 8, end: 6), child: Text(value!, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: strong))),
        if (trailing != null) trailing!,
      ])));
  }
}
