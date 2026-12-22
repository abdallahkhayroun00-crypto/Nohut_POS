/// How one market price moved: a thin step line; the nearest point and its
/// date show under the mouse (owner 2026-12-22).
library;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'pos_logic.dart';

typedef PricePoint = ({DateTime at, int cents});

class PriceLine extends StatefulWidget {
  const PriceLine({super.key, required this.points});
  final List<PricePoint> points;
  @override
  State<PriceLine> createState() => _PriceLineState();
}

class _PriceLineState extends State<PriceLine> {
  int? near;

  static String _day(DateTime at) => at.toUtc().add(const Duration(hours: 3)).toIso8601String().substring(0, 10).split('-').reversed.join('.');

  @override
  Widget build(BuildContext context) {
    final p = widget.points;
    if (p.length < 2 || !p.last.at.isAfter(p.first.at)) {
      return const Padding(padding: EdgeInsets.fromLTRB(10, 0, 10, 8),
        child: Text('Fiyat geçmişi ilk değişimlerle dolacak', style: TextStyle(fontSize: 10.5, color: NohutBrand.muted)));
    }
    final low = p.map((x) => x.cents).reduce((a, b) => a < b ? a : b), high = p.map((x) => x.cents).reduce((a, b) => a > b ? a : b);
    final at = near == null || near! >= p.length ? null : p[near!];
    return Padding(padding: const EdgeInsets.fromLTRB(10, 0, 10, 8), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(at != null ? '${_day(at.at)} · ${formatTry(at.cents)}'
          : low == high ? '${_day(p.first.at)} tarihinden beri aynı' : '${_day(p.first.at)}’den beri: en az ${formatTry(low)} · en çok ${formatTry(high)}',
        key: const ValueKey('price-line-note'), maxLines: 1, overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 10.5, color: at == null ? NohutBrand.muted : NohutBrand.ink, fontWeight: at == null ? null : FontWeight.w700)),
      const SizedBox(height: 4),
      LayoutBuilder(builder: (context, box) => MouseRegion(
        onExit: (_) => setState(() => near = null),
        onHover: (e) {
          final span = p.last.at.difference(p.first.at).inSeconds;
          final x = e.localPosition.dx / box.maxWidth * span;
          var best = 0;
          for (var i = 1; i < p.length; i++) {
            if ((p[i].at.difference(p.first.at).inSeconds - x).abs() < (p[best].at.difference(p.first.at).inSeconds - x).abs()) best = i;
          }
          if (best != near) setState(() => near = best);
        },
        child: SizedBox(height: 38, width: double.infinity, child: CustomPaint(painter: _LinePainter(p, low, high, near))))),
    ]));
  }
}

class _LinePainter extends CustomPainter {
  const _LinePainter(this.points, this.low, this.high, this.near);
  final List<PricePoint> points;
  final int low, high;
  final int? near;

  @override
  void paint(Canvas canvas, Size size) {
    const pad = 5.0;
    final from = points.first.at, span = points.last.at.difference(from).inSeconds;
    double x(PricePoint p) => pad + p.at.difference(from).inSeconds / span * (size.width - 2 * pad);
    double y(PricePoint p) => high == low ? size.height / 2 : pad + (high - p.cents) / (high - low) * (size.height - 2 * pad);
    canvas.drawLine(Offset(0, size.height - .5), Offset(size.width, size.height - .5), Paint()..color = Ledger.rule);
    // A price holds until the next one: steps, not slopes.
    final line = Path()..moveTo(x(points.first), y(points.first));
    for (var i = 1; i < points.length; i++) {
      line..lineTo(x(points[i]), y(points[i - 1]))..lineTo(x(points[i]), y(points[i]));
    }
    canvas.drawPath(line, Paint()..color = NohutBrand.green..style = PaintingStyle.stroke..strokeWidth = 2..strokeJoin = StrokeJoin.round);
    final mark = near != null && near! < points.length ? points[near!] : points.last;
    if (near != null) canvas.drawLine(Offset(x(mark), 0), Offset(x(mark), size.height), Paint()..color = Ledger.rule);
    canvas.drawCircle(Offset(x(mark), y(mark)), 5.5, Paint()..color = Colors.white);
    canvas.drawCircle(Offset(x(mark), y(mark)), 4, Paint()..color = NohutBrand.green);
  }

  @override
  bool shouldRepaint(_LinePainter old) => old.near != near || old.points.length != points.length || old.points.last != points.last;
}
