import 'package:nohut_core/photo_crop.dart';

import 'tr.dart';
import 'profile_pages.dart' show StaffPhoto;
import 'style.dart';

/// "Yüzü Ortala" (owner 2026-12-22: everyone can do it): move and enlarge the
/// linked photo until only the face is in the circle. Returns the same link
/// with the chosen part; the picture itself stays where it is.
Future<String?> cropPhoto(BuildContext context, String link, String name) {
  final start = photoCrop(link);
  var x = start.x, y = start.y, zoom = start.zoom;
  var from = zoom;
  String result() => zoom <= 1.001 && (x - .5).abs() < .001 && (y - .5).abs() < .001 ? start.url
      : '${start.url}#yuz=${x.toStringAsFixed(3)},${y.toStringAsFixed(3)},${zoom.toStringAsFixed(2)}';
  const size = 240.0;
  return showModalBottomSheet<String>(context: context, isScrollControlled: true, showDragHandle: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      Widget bar(String key, String label, IconData icon, double value, double max, double min, ValueChanged<double> change) => Row(children: [
        Icon(icon, color: NohutStyle.gold), const SizedBox(width: 8),
        SizedBox(width: 92, child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600))),
        Expanded(child: Slider(key: ValueKey(key), value: value, min: min, max: max, onChanged: (v) => set(() => change(v)))),
      ]);
      return SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Yüzü Ortala', style: TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 22)),
          Text('Resmi kaydırın ve yakınlaştırın.', style: TextStyle(color: ctx.nohut.muted)),
          const SizedBox(height: 14),
          GestureDetector(
            key: const ValueKey('crop-preview'),
            behavior: HitTestBehavior.opaque,
            onScaleStart: (_) => from = zoom,
            onScaleUpdate: (d) => set(() {
              final step = size * (zoom - 1 < .5 ? .5 : zoom - 1);
              x = (x - d.focalPointDelta.dx / step).clamp(0, 1).toDouble();
              y = (y - d.focalPointDelta.dy / step).clamp(0, 1).toDouble();
              if (d.pointerCount > 1) zoom = (from * d.scale).clamp(1, 8).toDouble();
            }),
            child: Container(padding: const EdgeInsets.all(3), decoration: const BoxDecoration(shape: BoxShape.circle, color: NohutStyle.gold),
              // The finger moves the circle, never the browser's own image.
              child: IgnorePointer(child: StaffPhoto(url: result(), name: name, radius: size / 2)))),
          const SizedBox(height: 14),
          bar('crop-zoom', 'Yakınlaştır', Icons.zoom_in, zoom, 8, 1, (v) => zoom = v),
          bar('crop-x', 'Sol – Sağ', Icons.swap_horiz, x, 1, 0, (v) => x = v),
          bar('crop-y', 'Yukarı – Aşağı', Icons.swap_vert, y, 1, 0, (v) => y = v),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: OutlinedButton(key: const ValueKey('crop-reset'),
              onPressed: () => set(() { x = .5; y = .5; zoom = 1; }), child: const Text('Sıfırla'))),
            const SizedBox(width: 10),
            Expanded(flex: 2, child: FilledButton.icon(key: const ValueKey('crop-done'),
              onPressed: () => Navigator.pop(ctx, result()), icon: const Icon(Icons.check), label: const Text('Tamam'))),
          ]),
        ])));
    }));
}
