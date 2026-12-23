// Ayarlar, the bell and the sync notice (owner 2026-12-22): every page opens,
// each control saves what it says, and problems are named on Genel Bakış.
// PNGs only when NOHUT_RENDER_DIR is set.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/payroll_reminders.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/simple_settings.dart';
import 'package:nohut_falafel_desktop/sync_alert.dart';

import 'visual/pos_flow_render_test.dart' show mount, shot;

void main() {
  Finder key(String k) => find.byKey(ValueKey(k));
  Future<void> tap(WidgetTester t, Finder f) async {
    // On a low screen the side menu scrolls.
    if (f.evaluate().isEmpty && key('navigation-dashboard').evaluate().isNotEmpty) {
      await t.scrollUntilVisible(f, 80, scrollable: find.ancestor(of: key('navigation-dashboard'), matching: find.byType(Scrollable)).first);
    }
    await t.ensureVisible(f);
    await t.tap(f);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  for (final (name, size) in [('1536', const Size(1536, 864)), ('1280', const Size(1280, 720))]) {
    testWidgets('every settings page works at $name', (t) async {
      await mount(t, size);
      await tap(t, key('navigation-settings'));
      await shot(t, 'ayarlar-$name-1-durum');
      expect(find.text('Henüz yedek alınmadı'), findsOneWidget);
      // A status line opens the page that fixes it.
      await tap(t, key('settings-status-backup'));
      expect(key('settings-page-Yedekleme'), findsOneWidget);
      await shot(t, 'ayarlar-$name-6-yedek');
      await tap(t, key('settings-nav-Yazıcı'));
      await shot(t, 'ayarlar-$name-2-yazici');
      expect(key('receipt-part-length'), findsOneWidget);
      await tap(t, key('receipt-split-long'));
      expect(key('receipt-part-length'), findsNothing);
      await tap(t, key('settings-nav-Bildirimler'));
      await shot(t, 'ayarlar-$name-3-ses');
      Switch sound() => t.widget<Switch>(key('sound-review'));
      expect(sound().value, isTrue);
      await tap(t, key('sound-review'));
      expect(sound().value, isFalse);
      await t.ensureVisible(key('payday-offset'));
      await t.pumpAndSettle();
      await shot(t, 'ayarlar-$name-4-maas');
      await tap(t, key('payday-offset'));
      await t.tap(find.text('Çarşamba').last);
      await t.pumpAndSettle();
      expect(t.widget<DropdownButton<int>>(key('payday-offset')).value, 9);
      // One reminder time always stays.
      await tap(t, find.descendant(of: key('remind-sunday-18:00'), matching: find.byTooltip('Kaldır')).first);
      expect(key('remind-sunday-18:00'), findsNothing);
      expect(t.widget<InputChip>(key('remind-sunday-21:30')).onDeleted, isNull);
      await tap(t, key('payroll-reminders'));
      expect(key('remind-sunday-21:30'), findsNothing);
      await tap(t, key('settings-nav-Entegrasyonlar'));
      await tap(t, key('connection-trendyol'));
      await shot(t, 'ayarlar-$name-5-baglanti');
      // The platform cut is kept in one place: Satış Raporu.
      await tap(t, key('rate-trendyol'));
      expect(key('finance-tab-Satış Raporu'), findsOneWidget);
      await tap(t, key('navigation-settings'));
      expect(find.text('Migros API Kurulum Kontrol Listesi'), findsNothing);
      // Search works without Turkish letters; Enter opens the match.
      await t.enterText(key('settings-search'), 'kesinti');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(key('settings-page-Entegrasyonlar'), findsOneWidget);
      await t.enterText(key('settings-search'), 'odeme gunu');
      await t.pumpAndSettle();
      expect(key('settings-nav-Bildirimler'), findsOneWidget);
      expect(key('settings-nav-Yazıcı'), findsNothing);
    });
  }

  testWidgets('Yemeksepeti and Migros ask for their own ids and claim nothing', (t) async {
    await mount(t, const Size(1536, 864));
    await tap(t, key('navigation-settings'));
    await tap(t, key('settings-nav-Entegrasyonlar'));
    for (final (id, name, fields) in [
      ('yemeksepeti', 'Yemeksepeti', ['Chain Code', 'Platform Vendor ID', 'POS Kullanıcı Adı', 'POS Parolası']),
      ('migros', 'Migros Yemek', ['Zincir ID', 'Restoran ID', 'API Key']),
    ]) {
      await tap(t, key('connection-$id'));
      // The vault is read outside the fake clock.
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await t.pumpAndSettle();
      Finder inside(String text) => find.descendant(of: key('connection-$id'), matching: find.text(text));
      expect(inside('Doğrulanmadı'), findsNWidgets(4));
      expect(inside('Doğrulandı'), findsNothing);
      await t.ensureVisible(inside('Bağlantıyı Test Et'));
      await t.pumpAndSettle();
      await shot(t, 'platform-$id-kart');
      await tap(t, inside('API Bilgilerini Kaydet'));
      expect(find.text('$name · API Bilgileri'), findsOneWidget);
      for (final f in fields) {
        expect(find.text(f), findsOneWidget, reason: f);
      }
      await shot(t, 'platform-$id-form');
      await tap(t, find.text('Vazgeç'));
    }
  });

  testWidgets('the bell counts, opens the list and leads to the place', (t) async {
    await mount(t, const Size(1536, 864));
    final before = t.widget<IconButton>(key('notification-bell')).tooltip;
    await tap(t, key('notification-bell'));
    expect(key('notification-panel'), findsOneWidget);
    await shot(t, 'bildirim-paneli');
    final rows = find.byWidgetPredicate((w) => w is InkWell && '${w.key}'.contains("'notification-"));
    if (rows.evaluate().isEmpty) {
      expect(before, 'Bildirimler');
      await tap(t, find.byTooltip('Kapat'));
    } else {
      await tap(t, rows.first);
    }
    expect(key('notification-panel'), findsNothing);
  });

  test('sync notice: silent when fine, named when stopped or offline', () {
    final now = DateTime.utc(2026, 12, 22, 12);
    String at(int minutes) => now.subtract(Duration(minutes: minutes)).toIso8601String();
    expect(syncProblem(active: false, stopped: true, pending: 4), isNull);
    expect(syncProblem(active: true, stopped: false, pending: 9, lastSuccessAt: at(1), now: now), isNull);
    expect(syncProblem(active: true, stopped: false, pending: 1, lastError: 'Ağ: x', lastSuccessAt: at(2), now: now), isNull,
      reason: 'a short break fixes itself');
    final offline = syncProblem(active: true, stopped: false, pending: 3, lastError: 'Ağ: x', lastSuccessAt: at(130), now: now)!;
    expect(offline.title, contains('İnternet yok'));
    expect(offline.text, allOf(contains('3 kayıt bekliyor'), contains('2 saat önce')));
    expect(syncProblem(active: true, stopped: true, pending: 5, lastError: 'transport: rpc_refused')!.title,
      'Bulut eşitlemesi durdu');
  });

  test('backup health and payroll reminder settings', () {
    final now = DateTime.utc(2026, 12, 22, 12);
    String at(int days) => now.subtract(Duration(days: days)).toIso8601String();
    expect(backupStatus({'backupAuto': true, 'backupLastSuccessAt': at(0)}, now).ok, isTrue);
    expect(backupStatus({'backupAuto': true, 'backupLastSuccessAt': at(5)}, now).ok, isFalse);
    expect(backupStatus({'backupLastSuccessAt': at(0)}, now).text, contains('otomatik yedek kapalı'));
    final Json s = {};
    savePayrollReminderSettings(s, paydayOffset: 9, sundayTimes: ['20:00', '18:00', '20:00']);
    final saved = PayrollReminderSettings.of(s);
    expect(saved.paydayOffset, 9);
    expect(saved.sundayTimes, ['18:00', '20:00']);
    expect(saved.paydayTimes, const ['09:00', '14:00', '20:00'], reason: 'untouched');
    expect(() => savePayrollReminderSettings(s, paydayOffset: 14), throwsFormatException);
    expect(() => savePayrollReminderSettings(s, sundayTimes: []), throwsFormatException);
  });
}
