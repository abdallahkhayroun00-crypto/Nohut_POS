import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'manager_audit_test.dart' as helpers;

void main() {
  testWidgets(
    'removed dashboard and shift/queue controls stay absent; report and settings tabs are usable',
    (t) async {
      await helpers.mountManager(t, helpers.seed());
      for (final label in [
        'Günlük Son Fiş',
        'Yazdırma Bekleyen',
        'Yazdırma Kuyruğu',
      ])
        expect(find.textContaining(label), findsNothing);
      await helpers.click(t, 'Masalar & Siparişler');
      await helpers.click(t, 'Ödeme Bekleyen');
      expect(find.text('Kasayı Aç'), findsNothing);
      expect(find.text('Kasayı Kapat'), findsNothing);
      await helpers.click(t, 'Finans & Raporlar');
      await helpers.click(t, 'Satış Raporu');
      for (final tab in [
        'Satışlar',
        'Ürünler',
        'Mutabakat',
        'Hazırlık Süresi',
        'İptaller',
        'Yoğunluk',
        'Genel Bakış',
      ]) {
        final chip = find.byKey(ValueKey('report-tab-$tab'));
        await t.ensureVisible(chip);
        await t.tap(chip);
        await t.pumpAndSettle();
        if (tab == 'Yoğunluk') {
          expect(find.text('30 dakikalık sipariş yoğunluğu'), findsOneWidget);
          expect(
            find.text('Haftanın günü ve saate göre yoğunluk'),
            findsOneWidget,
          );
        }
        expect(t.takeException(), isNull);
      }
      await helpers.click(t, 'Ayarlar');
      // QR settings now live exclusively in QR Menü Yönetimi.
      expect(find.text('Menü & QR'), findsNothing);
      expect(find.byKey(const ValueKey('settings-nav-Menü')), findsNothing);
      for (final tab in [
        'Yazıcı & Fiş',
        'Entegrasyonlar',
        'Yedekleme & Geri Yükleme',
        'Durum',
      ]) {
        await helpers.click(t, tab);
        expect(t.takeException(), isNull);
      }
      expect(find.text('inPOS'), findsNothing);
      // Audio controls were intentionally consolidated under Bildirimler.
      await helpers.click(t, 'Bildirimler & Sesler');
      expect(find.text('Masa / Gel-Al siparişi'), findsOneWidget);
      // Settings search narrows the navigation to matching pages.
      final search = find.byKey(const ValueKey('settings-search'));
      if (search.evaluate().isNotEmpty) {
        await t.enterText(search.first, 'yedek');
        await t.pumpAndSettle();
        expect(find.text('Yedekleme & Geri Yükleme'), findsWidgets);
        expect(find.text('Yazıcı & Fiş'), findsNothing);
      }
    },
  );
  testWidgets(
    'saved table opens a compact account dialog with edit and move actions; new orders do not print',
    (t) async {
      final s = helpers.seed();
      newLocalOrder(
        state: s,
        source: 'Masa',
        table: 1,
        productLines: [
          {
            'productId': 0,
            'name': 'Falafel',
            'price': 140,
            'qty': 1,
            'note': '',
            'removed': <String>[],
          },
        ],
      );
      final file = await helpers.mountManager(t, s);
      await helpers.click(t, 'Masalar & Siparişler');
      await helpers.click(t, 'Ödeme Bekleyen');
      await helpers.click(t, 'Kalan 140,00 ₺');
      expect(find.text('Hesap ve Sipariş'), findsOneWidget);
      expect(find.text('Ürünleri Düzenle'), findsOneWidget);
      expect(find.text('Masayı Taşı'), findsOneWidget);
      await helpers.click(t, 'Masayı Taşı');
      await t.tap(find.byType(DropdownButtonFormField<String>).last);
      await t.pumpAndSettle();
      await t.tap(find.text('4').last);
      await t.pumpAndSettle();
      await helpers.click(t, 'Kaydet');
      final db = PosStore(databaseFile: file);
      expect(mutableOrder(db.read().data, 1200)!['table'], 4);
      // The old forced payment-only policy is migrated away once.
      expect(db.read().data['settings']['receiptPolicy'], isNull);
      expect(db.read().data['settings']['autoPrint'], false, reason: 'manual printing only');
      expect(db.read().data['settings']['receiptPolicyVersion'], 2);
      db.dispose();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('the open bill has − and + on every product', (t) async {
    final s = helpers.seed();
    newLocalOrder(state: s, source: 'Masa', table: 1, productLines: [
      {'productId': 0, 'name': 'Falafel', 'price': 140, 'qty': 1, 'note': 'acısız', 'removed': <String>['Soğan']},
      {'productId': 1, 'name': 'Ayran', 'price': 30, 'qty': 1, 'note': '', 'removed': <String>[]},
    ]);
    final file = await helpers.mountManager(t, s);
    Json order() {
      final db = PosStore(databaseFile: file);
      final o = mutableOrder(db.read().data, 1200)!;
      db.dispose();
      return o;
    }
    await helpers.click(t, 'Masalar & Siparişler');
    await helpers.click(t, 'Ödeme Bekleyen');
    await helpers.click(t, 'Kalan 170,00 ₺');
    final key = '${(order()['batches'] as List).first['id']}';
    Future<void> tap(String k) async {
      await t.tap(find.byKey(ValueKey(k)));
      await t.pumpAndSettle();
    }
    await tap('line-plus-$key:0');
    await tap('line-plus-$key:0');
    expect(orderTotalCents(order()), 45000);
    await tap('line-minus-$key:0');
    final line = activeLines(order()).first;
    expect(line['qty'], 2);
    expect(line['note'], 'acısız', reason: 'only the amount changes');
    expect(line['removed'], ['Soğan']);
    // The last one is never removed without a question.
    await tap('line-minus-$key:1');
    await helpers.click(t, 'Vazgeç');
    expect(activeLines(order()), hasLength(2));
    await tap('line-minus-$key:1');
    await tap('line-delete-confirm');
    expect(activeLines(order()).single['name'], 'Falafel');
    expect(orderTotalCents(order()), 28000);
    expect(t.takeException(), isNull);
  });

  testWidgets('Genel Bakış shows the orders open now, with quick buttons', (t) async {
    final s = helpers.seed();
    final line = {'productId': 0, 'name': 'Falafel', 'price': 140, 'qty': 1, 'note': '', 'removed': <String>[]};
    newLocalOrder(state: s, source: 'Masa', table: 1, productLines: [{...line}]);
    newLocalOrder(state: s, source: 'Gel-Al', productLines: [{...line}], customer: {'name': 'Ayşe'});
    // An unpaid Gel-Al of an earlier day is an Açık Hesap, not a current order.
    newLocalOrder(state: s, source: 'Gel-Al', productLines: [{...line}], customer: {'name': 'Eski'})['createdAt'] = '2026-01-02T09:00:00Z';
    // Nobody delivered or paid Masa 1 for 25 minutes: red.
    ((s['orders'] as List)[0] as Map)['createdAt'] = DateTime.now().toUtc().subtract(const Duration(minutes: 25)).toIso8601String();
    recordPayment(newLocalOrder(state: s, source: 'Masa', table: 2, productLines: [{...line}]), 14000, 'Kart');
    final file = await helpers.mountManager(t, s);
    expect(find.byKey(const ValueKey('live-order-1200')), findsOneWidget);
    expect(find.text('Gel-Al · Ayşe'), findsOneWidget);
    expect(find.text('Gel-Al · Eski'), findsNothing);
    expect(find.text('Masa 2 · Gel-Al 1 · Tahsil edilecek 280,00 ₺ · 1 sipariş gecikti'), findsOneWidget);
    Future<void> tap(String k) async {
      await t.ensureVisible(find.byKey(ValueKey(k)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey(k)));
      await t.pumpAndSettle();
    }
    // Teslim Edildi on the card: no longer late, still to be paid.
    await tap('live-deliver-1200');
    expect(find.byKey(const ValueKey('live-deliver-1200')), findsNothing);
    expect(find.textContaining('sipariş gecikti'), findsNothing);
    expect(find.byKey(const ValueKey('live-pay-1200')), findsOneWidget);
    // A table paid in full is closed with one tap.
    await tap('live-close-1203');
    final db = PosStore(databaseFile: file);
    expect(mutableOrder(db.read().data, 1203)!['closed'], true);
    db.dispose();
    expect(find.byKey(const ValueKey('live-order-1203')), findsNothing);
    await tap('live-pay-1200');
    expect(find.byType(Dialog).evaluate().length + find.byType(AlertDialog).evaluate().length, greaterThan(0));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    // "Nakit": one question, then the whole rest is cash.
    await tap('live-cash-1200');
    expect(find.text('140,00 ₺ nakit alındı mı?'), findsOneWidget);
    await helpers.click(t, 'Nakdi Aldım · Kaydet');
    final paidDb = PosStore(databaseFile: file);
    final cash = mutableOrder(paidDb.read().data, 1200)!;
    expect(orderDueCents(cash), 0);
    expect((cash['payments'] as List).single['method'], 'Nakit');
    paidDb.dispose();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Gel-Al · Ayşe'));
    await t.pumpAndSettle();
    await t.tap(find.text('Gel-Al · Ayşe'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('quick-open')));
    await t.pumpAndSettle();
    expect(find.text('Hesap ve Sipariş'), findsOneWidget);
    await t.tap(find.byTooltip('Kapat').last);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
