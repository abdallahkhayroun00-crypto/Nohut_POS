// Full-shell renders of every Windows sidebar section at the two desktop
// sizes the owner uses, for the Premium UI before/after review. Set
// NOHUT_RENDER_DIR to write PNGs; without it this is a smoke test that no
// section throws or overflows.
import 'package:flutter/material.dart';
import 'package:nohut_falafel_desktop/ui_zoom.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pos_flow_render_test.dart' show mount, shot;

const sections = <(String, String)>[
  ('genel', 'Genel Bakış'),
  ('online', 'Online Siparişler'),
  ('platform', 'Platform Yönetimi'),
  ('geri-bildirim', 'Geri Bildirimler'),
  ('google', 'Google İşletme Profili'),
  ('qr-menu', 'QR Menü Yönetimi'),
  ('acik-hesap', 'Açık Hesaplar'),
  ('finans', 'Finans & Raporlar'),
  ('personel', 'Personel'),
  ('market', 'Market Fiyat Takibi'),
  ('ayarlar', 'Ayarlar'),
];

/// Ayarlar pages, reached from its own navigation.
const settingsPages = <(String, String)>[
  ('durum', 'Genel'), ('yazici', 'Yazıcı'), ('bildirim', 'Bildirimler'), ('entegrasyon', 'Entegrasyonlar'),
  // Güvenlik exists only when the app asks for the Windows PIN.
  ('bulut', 'Bulut'), ('yedek', 'Yedekleme'),
];

/// Unmount and let page timers (polling, debounce) run out so none is left
/// pending when the test ends; Windows CI is strict about this.
Future<void> drain(WidgetTester t) async {
  await t.pumpWidget(const SizedBox.shrink());
  await t.pump(const Duration(minutes: 2));
}

void main() {
  for (final (name, size) in [
    ('1536', const Size(1536, 864)),
    ('1280', const Size(1280, 720)),
  ]) {
    testWidgets('every sidebar section renders at $name', (t) async {
      await mount(t, size);
      for (final (key, label) in sections) {
        // Some sections poll or animate forever, so settle for a bounded time.
        await t.ensureVisible(find.text(label).first);
        await t.tap(find.text(label).first);
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 250));
        }
        expect(t.takeException(), isNull, reason: '$label at $name');
        await shot(t, 'section-$name-$key');
      }
      await drain(t);
    });
  }

  // Ayarlar › Ekran boyutu: smallest and largest size on a small screen.
  for (final percent in const [60, 130]) {
    testWidgets('every sidebar section fits at zoom $percent', (t) async {
      addTearDown(() => uiZoom.value = 100);
      await mount(t, const Size(1280, 720));
      uiZoom.value = percent;
      await t.pump();
      for (final (key, label) in sections) {
        // A large size leaves less room: the side bar moves behind the menu button.
        final menu = find.byIcon(Icons.menu);
        if (menu.evaluate().isNotEmpty) {
          await t.tap(menu.first);
          await t.pump();
          await t.pump(const Duration(milliseconds: 400));
        }
        final bar = menu.evaluate().isEmpty ? find.byType(Scaffold) : find.byType(Drawer);
        final line = find.descendant(of: bar, matching: find.text(label));
        for (var i = 0; i < 12 && line.evaluate().isEmpty; i++) {
          await t.drag(find.descendant(of: bar, matching: find.byType(Scrollable)).first, const Offset(0, -80));
          await t.pump(const Duration(milliseconds: 250));
        }
        await t.ensureVisible(line.first);
        await t.tap(line.first);
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 250));
        }
        expect(t.takeException(), isNull, reason: '$label at %$percent');
        await shot(t, 'zoom-$percent-$key');
      }
      await drain(t);
    });
  }

  // Ayarlar has a long navigation; the 1280 layout lazily builds it, so the
  // pages are rendered at the main desktop size.
  for (final (name, size) in [('1536', const Size(1536, 864))]) {
    testWidgets('every Ayarlar page renders at $name', (t) async {
      await mount(t, size);
      await t.tap(find.text('Ayarlar').first);
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
      for (final (key, id) in settingsPages) {
        final label = 'Ayarlar › $id', nav = find.byKey(ValueKey('settings-nav-$id'));
        await t.ensureVisible(nav);
        await t.tap(nav);
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 250));
        }
        expect(find.byKey(ValueKey('settings-page-$id')), findsOneWidget);
        expect(t.takeException(), isNull, reason: '$label at $name');
        await shot(t, 'ayarlar-$name-$key');
      }
      await drain(t);
    });
  }

  for (final (name, size) in [
    ('1536', const Size(1536, 864)),
    ('1280', const Size(1280, 720)),
  ]) {
    testWidgets('every Finans tab renders at $name', (t) async {
      await mount(t, size);
      await t.tap(find.text('Finans & Raporlar').first);
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
      for (final (key, label) in const [
        ('satis', 'Satış Raporu'),
        ('malzeme', 'Günlük Malzeme'),
        ('sabit', 'Sabit Giderler'),
        ('diger', 'Diğer Giderler'),
      ]) {
        await t.tap(find.text(label).first);
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 250));
        }
        expect(t.takeException(), isNull, reason: '$label at $name');
        await shot(t, 'finans-$name-$key');
      }
      await drain(t);
    });
  }
}
