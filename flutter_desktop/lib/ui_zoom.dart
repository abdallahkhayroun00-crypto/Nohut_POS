import 'package:flutter/material.dart';

import 'ledger_ui.dart';

/// Size of the whole POS on this screen, in percent. Below 100 more fits on
/// the page, like Ctrl and minus in a browser.
const uiZoomKey = 'uiZoom';
const uiZoomSteps = [60, 70, 80, 90, 100, 110, 120, 130];
final uiZoom = ValueNotifier<int>(100);

int uiZoomOf(Object? settings) {
  final v = settings is Map ? settings[uiZoomKey] : null;
  return uiZoomSteps.contains(v) ? v as int : 100;
}

/// Around the Navigator, so pages, dialogs and menus all follow.
class UiZoom extends StatelessWidget {
  const UiZoom({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: uiZoom,
    // The tree keeps its shape at 100 % too, so a change never resets a page.
    builder: (context, percent, _) => LayoutBuilder(builder: (context, box) {
      final z = percent / 100, media = MediaQuery.of(context);
      final size = Size(box.maxWidth / z, box.maxHeight / z);
      return FittedBox(fit: BoxFit.fill, child: SizedBox.fromSize(size: size,
        child: MediaQuery(data: media.copyWith(size: size, devicePixelRatio: media.devicePixelRatio * z,
          padding: media.padding / z, viewPadding: media.viewPadding / z, viewInsets: media.viewInsets / z),
          child: child)));
    }),
  );
}

/// The row in Ayarlar › Durum.
class UiZoomSetting extends StatelessWidget {
  const UiZoomSetting({super.key, required this.save});
  final ValueChanged<int> save;

  void _to(int percent) {
    uiZoom.value = percent;
    save(percent);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(valueListenable: uiZoom,
    builder: (context, now, _) {
      final i = uiZoomSteps.indexOf(now);
      return LedgerLine(label: 'Ekran boyutu', rule: false,
        note: 'Küçültünce ekrana daha çok şey sığar. Bütün sayfalar ve pencereler birlikte değişir.',
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (now != 100) TextButton(key: const ValueKey('ui-zoom-reset'),
            onPressed: () => _to(100), child: const Text('%100’e dön')),
          IconButton.outlined(key: const ValueKey('ui-zoom-out'), tooltip: 'Küçült',
            onPressed: i <= 0 ? null : () => _to(uiZoomSteps[i - 1]), icon: const Icon(Icons.zoom_out)),
          SizedBox(width: 62, child: Text('%$now', key: const ValueKey('ui-zoom-value'),
            textAlign: TextAlign.center, style: Ledger.figure(16))),
          IconButton.outlined(key: const ValueKey('ui-zoom-in'), tooltip: 'Büyüt',
            onPressed: i == uiZoomSteps.length - 1 ? null : () => _to(uiZoomSteps[i + 1]), icon: const Icon(Icons.zoom_in)),
        ]));
    });
}
