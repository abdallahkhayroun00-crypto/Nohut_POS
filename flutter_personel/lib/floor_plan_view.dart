/// Masalar on the phone: the same drawn restaurant plan as the Windows POS
/// (door, seating area, chairs, table positions from the laptop's own
/// layout, same free / busy / paid colours and legend). The plan keeps the
/// Windows proportions horizontally and is a little taller so tables stay
/// large enough to tap; very small tables get a minimum touch size.
library;


import 'tr.dart';
import 'models.dart';
import 'pos_api.dart' show Json, money;
import 'style.dart';

/// Windows defaults (`floorDefaults`), used until the laptop sends its layout.
const _defaults = <int, Rect>{
  1: Rect.fromLTWH(.456, .130, .143, .135),
  2: Rect.fromLTWH(.255, .165, .130, .113),
  3: Rect.fromLTWH(.265, .424, .343, .174),
  4: Rect.fromLTWH(.261, .710, .346, .178),
  5: Rect.fromLTWH(.032, .676, .076, .148),
};

/// Parses the laptop's `floorPlan` ({"1":{x,y,width,height}, …}); anything
/// invalid falls back to the Windows default for that table.
Map<int, Rect> floorRects(Object? plan) {
  final out = {..._defaults};
  if (plan is! Map) return out;
  for (final n in _defaults.keys) {
    final p = plan['$n'];
    if (p is! Map) continue;
    final x = p['x'], y = p['y'], w = p['width'], h = p['height'];
    if (x is num && y is num && w is num && h is num &&
        x >= 0 && y >= 0 && w > 0 && h > 0 && x + w <= 1 && y + h <= 1) {
      out[n] = Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble());
    }
  }
  return out;
}

class FloorTone {
  const FloorTone(this.fill, this.accent, this.ink);
  final Color fill, accent, ink;
  static const free = FloorTone(Color(0xffF1F7F2), Color(0xff7FB08F), Color(0xff23553a));
  static const busy = FloorTone(Color(0xffFFF1D6), Color(0xffD9A24E), Color(0xff6E4614));
  static const paid = FloorTone(Color(0xffE3F1F5), Color(0xff5E9CB0), Color(0xff1F5566));

  static FloorTone of(Json? order) => order == null
      ? free
      : _due(order) == 0 ? paid : busy;
}

int _due(Json o) {
  final due = o['dueCents'];
  if (due is int) return due;
  final total = orderTotal(o), paid = o['paidCents'];
  final left = total - (paid is int ? paid : 0);
  return left > 0 ? left : 0;
}

/// Right edge of the drawn room (0..1): right-most table + its chairs.
double _xMax(Map<int, Rect> rects) {
  var right = .0;
  for (final r in rects.values) {
    if (r.right > right) right = r.right;
  }
  return (right + .07).clamp(.55, 1.0);
}

class FloorPlanView extends StatelessWidget {
  const FloorPlanView({
    super.key,
    required this.orders,
    required this.plan,
    required this.onTable,
    this.now,
  });
  final List<Json> orders;
  final Object? plan;
  final ValueChanged<int> onTable;
  final DateTime? now;

  Json? _order(int n) => orders
      .where((o) => o['source'] == 'Masa' && o['table'] == n).firstOrNull;

  int _minutes(Json o) {
    final created = DateTime.tryParse('${o['createdAt']}');
    if (created == null) return 0;
    final m = (now ?? DateTime.now()).toUtc().difference(created.toUtc()).inMinutes;
    return m < 0 ? 0 : m;
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final rects = floorRects(plan);
    final busy = [for (var n = 1; n <= 5; n++) if (_order(n) != null) n];
    final paidCount = busy.where((n) => FloorTone.of(_order(n)) == FloorTone.paid).length;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: nc.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: nc.outline),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.chair_outlined, size: 20, color: nc.heading),
          const SizedBox(width: 8),
          Expanded(child: Text('Restoran Yerleşimi',
            style: TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 17, color: nc.heading))),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          _pill('Boş ${5 - busy.length}', FloorTone.free),
          _pill('Dolu ${busy.length - paidCount}', FloorTone.busy),
          _pill('Ödendi $paidCount', FloorTone.paid),
        ]),
        const SizedBox(height: 10),
        LayoutBuilder(builder: (context, c) {
          // Crop the empty right side of the room: the canvas ends just
          // after the right-most table and its chairs.
          final xMax = _xMax(rects);
          final w = c.maxWidth, h = w * .9;
          return SizedBox(
            key: const ValueKey('floor-canvas'),
            width: w, height: h,
            child: Stack(children: [
              Positioned.fill(child: CustomPaint(painter: _FloorPainter(rects, w, nc.outline, xMax))),
              Positioned(left: w * .133 / xMax, top: h * .333 + 6,
                child: const Text('KAPI', style: TextStyle(color: Color(0xffbd6b5c),
                  fontSize: 11, letterSpacing: 1.6, fontWeight: FontWeight.w900))),
              Positioned(right: 14, bottom: 12,
                child: const Text('OTURMA ALANI', style: TextStyle(color: Color(0xffa0b5a0),
                  fontSize: 8.5, letterSpacing: 1.4, fontWeight: FontWeight.bold))),
              for (final n in [2, 1, 3, 4, 5]) _table(n, rects[n]!, w, h, xMax),
            ]),
          );
        }),
      ]),
    );
  }

  Widget _pill(String label, FloorTone t) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(20),
      border: Border.all(color: t.accent.withValues(alpha: .55))),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      CircleAvatar(radius: 4, backgroundColor: t.accent),
      const SizedBox(width: 6),
      Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: t.ink)),
    ]),
  );

  Widget _table(int n, Rect r, double w, double h, double xMax) {
    final o = _order(n);
    final tone = FloorTone.of(o);
    // Touch-sized: never narrower than 52 dp or lower than 44 dp.
    var width = r.width * w / xMax, height = r.height * h;
    var left = r.left * w / xMax, top = r.top * h;
    if (width < 52) { left -= (52 - width) / 2; width = 52; }
    if (height < 44) { top -= (44 - height) / 2; height = 44; }
    left = left.clamp(0.0, w - width);
    top = top.clamp(0.0, h - height);
    final small = width < 70;
    final minutes = o == null ? 0 : _minutes(o);
    final long = minutes >= 90;
    final status = o == null ? 'Boş'
        : _due(o) == 0 ? 'Ödendi' : money(_due(o));
    return Positioned(
      left: left, top: top, width: width, height: height,
      child: Semantics(
        button: true,
        label: o == null ? 'Masa $n, boş, yeni sipariş' : 'Masa $n, $status, $minutes dakika',
        child: GestureDetector(
          key: ValueKey('floor-table-$n'),
          onTap: () => onTable(n),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: tone.fill,
              borderRadius: BorderRadius.circular(small ? 10 : 14),
              border: Border.all(color: tone.accent, width: 1.6),
              boxShadow: const [BoxShadow(color: Color(0x1A0c4229), blurRadius: 10, offset: Offset(0, 4))],
            ),
            child: Center(child: FittedBox(fit: BoxFit.scaleDown, child: Padding(
              padding: const EdgeInsets.all(4),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('Masa $n', style: TextStyle(color: tone.ink,
                  fontWeight: FontWeight.w900, fontSize: small ? 13 : 16)),
                const SizedBox(height: 2),
                if (o == null)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.add_circle_outline, size: small ? 11 : 13, color: tone.accent),
                    const SizedBox(width: 3),
                    Text(small ? 'Boş' : 'Boş · Yeni Sipariş', style: TextStyle(
                      fontSize: small ? 10 : 11.5, fontWeight: FontWeight.w600, color: tone.ink)),
                  ])
                else ...[
                  Text(status, style: TextStyle(fontSize: small ? 12 : 15,
                    fontWeight: FontWeight.w900, color: tone.ink)),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.timer_outlined, size: 11,
                      color: long ? const Color(0xffB3261E) : tone.ink),
                    const SizedBox(width: 2),
                    Text(minutes < 60 ? '$minutes dk' : '${minutes ~/ 60} sa ${minutes % 60} dk',
                      style: TextStyle(fontSize: 10.5,
                        color: long ? const Color(0xffB3261E) : tone.ink)),
                  ]),
                ],
              ]),
            ))),
          ),
        ),
      ),
    );
  }
}

class _FloorPainter extends CustomPainter {
  const _FloorPainter(this.tables, this.width, this.border, this.xMax);
  final Map<int, Rect> tables;
  final double width;
  final Color border;
  final double xMax;

  @override
  void paint(Canvas canvas, Size size) {
    final wall = Paint()..color = const Color(0xffdf968c)..strokeWidth = 3;
    canvas.drawLine(Offset(0, size.height * .333), Offset(size.width * .118 / xMax, size.height * .333), wall);
    canvas.drawLine(Offset(size.width * .221 / xMax, size.height * .333), Offset(size.width, size.height * .333), wall);
    final outer = Paint()..color = const Color(0xffddb25a);
    final inner = Paint()..color = const Color(0xffffe5a2);
    final radius = (width / 48).clamp(5.5, 8.0);
    void chair(double x, double y) {
      final p = Offset(size.width * x / xMax, size.height * y);
      canvas.drawCircle(p, radius, outer);
      canvas.drawCircle(p, radius * .7, inner);
      canvas.drawCircle(p, radius * .33, outer);
    }
    // Chair offsets are in dp-equivalent fractions so they hug the tables on
    // the taller phone canvas.
    final dx = radius * 1.6 * xMax / size.width, dyT = radius * 1.7 / size.height, dyB = radius * 2.3 / size.height;
    for (final n in tables.keys) {
      final r = tables[n]!;
      if (n == 1 || n == 2) {
        // The two chairs between Masa 2 and Masa 1 would collide on a phone.
        if (n == 2) chair(r.left - dx, r.center.dy);
        if (n == 1) chair(r.right + dx, r.center.dy);
      } else if (n == 5) {
        chair(r.center.dx, r.top - dyT);
        chair(r.center.dx, r.bottom + dyB);
      } else {
        // Masa 3's lower chairs already sit just above Masa 4 on a phone.
        if (n != 4) {
          chair(r.left + r.width * .19, r.top - dyT);
          chair(r.left + r.width * .76, r.top - dyT);
        }
        chair(r.right + dx * 1.6, r.center.dy);
        chair(r.left + r.width * .19, r.bottom + dyB);
        chair(r.left + r.width * .76, r.bottom + dyB);
      }
    }
    final dash = Paint()..color = border..strokeWidth = 1..style = PaintingStyle.stroke;
    canvas.drawRRect(RRect.fromRectAndRadius(
      Rect.fromLTWH(4, 4, size.width - 8, size.height - 8), const Radius.circular(12)), dash);
  }

  @override
  bool shouldRepaint(covariant _FloorPainter old) => old.tables != tables || old.width != width || old.xMax != xMax;
}
