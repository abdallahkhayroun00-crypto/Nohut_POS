// Maaş fişi on the phones: the same rules as the slip Nohut POS prints, for
// Personel and Yönetici, and a PDF that opens. Synthetic people only.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/cloud_link.dart';
import 'package:nohut_personel/currency.dart';
import 'package:nohut_personel/pay_slip.dart';
import 'package:nohut_personel/pay_slip_page.dart';
import 'package:nohut_personel/pos_api.dart' show money;
import 'package:nohut_personel/style.dart';
import 'package:nohut_personel/tr.dart' show AppLang, appLang;

import 'visual/render_harness.dart';
import 'walkthrough/synthetic_cloud.dart';

const first = '2026-12-07', second = '2026-12-14', sunday = '2026-12-20';

SlipWork work(String day, String from, String? to, int minutes) => (day: day, from: from, to: to, minutes: minutes);
Map<String, dynamic> pay(int? earned, int paid, String status, {String type = 'Saatlik', int rate = 10000}) => {
  'payType': type, 'rateCents': rate, 'earnedCents': earned, 'paidCents': paid, 'overpaidCents': 0,
  'remainingCents': earned == null ? null : earned - paid, 'financialStatus': status};
Map<String, dynamic> paid(String on, int cents, {String kind = 'Ödeme', String method = 'Havale/EFT', String? id, String? reverses}) => {
  'paidOn': on, 'amountCents': cents, 'kind': kind, 'method': method, 'id': ?id, 'reverses': ?reverses};
Map<String, dynamic> bought(String on, int cents, String what, String place, {String state = 'open'}) => {
  'kind': 'masraf', 'state': state, 'date': on, 'amountCents': cents, 'what': what, 'place': place};

SlipPerson sample() {
  final a = [paid('2026-12-14', 400000)],
      b = [paid('2026-12-18', 50000, kind: 'Avans', method: 'Nakit'), paid(sunday, 100000), paid('2026-12-19', 9900, id: 'x'), paid('2026-12-19', -9900, id: 'y', reverses: 'x')];
  return SlipPerson('2', 'Ayşe Örnek', paidOn: [...a, ...b], weeks: {
    first: SlipSource(pay: pay(400000, 400000, 'Ödendi'), payments: a, work: [
      for (final d in ['07', '08', '09', '10', '11']) work('2026-12-$d', '10:00', '18:00', 480)]),
    second: SlipSource(pay: pay(350000, 150000, 'Kısmen Ödendi'), payments: b, work: [
      work(second, '11:00', '21:45', 645), work('2026-12-15', '10:00', '18:00', 480), work('2026-12-18', '10:00', '12:00', 120),
      work('2026-12-18', '18:00', '01:00', 420), work('2026-12-19', '11:00', '18:15', 435), work(sunday, '12:00', null, 0)]),
  }, claims: [bought('2026-12-16', 12000, 'Ekmek', 'Ekmek'), bought(sunday, 53419, 'Malzeme', 'Şakarlar'),
    bought('2026-12-17', 700, 'Eski', 'A101', state: 'paid'), bought('2026-12-21', 900, 'Sonraki', 'BİM')]);
}

void main() {
  setUpAll(loadNohutFonts);
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('whole weeks: paid or not per week, advances, shop purchases in the balance', () {
    final s = PaySlip.of(sample(), first, sunday);
    expect((s.minutes, s.days, s.open), (4500, 10, true));
    expect((s.earned, s.paid, s.remaining), (750000, 550000, 200000));
    expect(s.balance, 200000 + 12000 + 53419);
    expect([for (final w in s.weeks) w.pay!['financialStatus']], ['Ödendi', 'Kısmen Ödendi']);
    expect([for (final p in s.payments) p['amountCents']], [400000, 50000, 100000], reason: 'a corrected payment is left out');
    expect([for (final c in s.bought) c['what']], ['Ekmek', 'Malzeme'], reason: 'paid back or after the period');
    expect(s.rate, ('Saatlik', 10000));
  });

  test('part of a week: hours are priced, payments by their day, no balance', () {
    final s = PaySlip.of(sample(), '2026-12-15', '2026-12-18');
    expect((s.minutes, s.earned, s.paid, s.balance), (1020, 170000, 50000, null));
    expect((s.weeks.single.from, s.weeks.single.to, s.weeks.single.pay), ('2026-12-15', '2026-12-18', null));
    final fixed = SlipPerson('3', 'Sabit Örnek', weeks: {second: SlipSource(work: [work(second, '10:00', '18:00', 480)],
      pay: pay(500000, 0, 'Ödenmedi', type: 'Haftalık Sabit', rate: 500000))});
    expect(PaySlip.of(fixed, second, '2026-12-15').note, contains('yalnız tam haftada'));
    expect(PaySlip.of(fixed, second, sunday).balance, 500000);
  });

  test('no rate and no payroll are not guessed', () {
    final none = SlipPerson('4', 'Ücretsiz', weeks: {second: SlipSource(work: [work(second, '10:00', '18:00', 480)], pay: pay(null, 0, 'Ücret belirlenmedi'))});
    final s = PaySlip.of(none, second, sunday);
    expect((s.earned, s.balance, s.note), (null, null, 'Ücret belirlenmedi'));
    final off = PaySlip.of(SlipPerson('5', 'Sahip', pays: false, weeks: {second: SlipSource(work: [work(second, '10:00', '18:00', 480)])}), second, sunday);
    expect((off.minutes, off.earned, off.balance, off.weeks.length), (480, null, null, 1));
    expect(PaySlip.of(SlipPerson('6', 'Boş', weeks: const {}), second, sunday).empty, true);
  });

  test('file name without Turkish letters', () {
    expect(slipFileName(PaySlip.of(sample(), first, sunday)), 'Maas-Fisi_Ayse-Ornek_2026-12-07_2026-12-20.pdf');
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 250));
    }
  }

  testWidgets('the slip in every language, and the PDF', (t) async {
    final keys = [for (var i = 0; i < 20; i++) GlobalKey()];
    late Uint8List pdf;
    await renderScreen(t, 'pay-slip', LangApp(theme: NohutStyle.theme, home: Scaffold(body: SingleChildScrollView(child: Padding(
      padding: const EdgeInsets.all(16), child: PaySlipPaper(PaySlip.of(sample(), first, sunday), printed: '21.12.2026 10:05', blockKeys: keys))))),
      size: const Size(452, 1500));
    await t.runAsync(() async => pdf = await slipPdf(keys, title: 'test'));
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(pdf)).length, 1, reason: 'one page, however long');
    final size = RegExp(r'/MediaBox\s*\[\s*0 0 ([\d.]+) ([\d.]+)').firstMatch(String.fromCharCodes(pdf))!;
    expect(double.parse(size[1]!), closeTo(226.77, .1), reason: '80 mm, the paper of the receipt printer');
    expect(double.parse(size[2]!), greaterThan(500));
    final out = Platform.environment['NOHUT_RENDER_DIR'];
    if (out != null) File('$out/pay-slip.pdf').writeAsBytesSync(pdf);
    expect(t.takeException(), isNull);
  });

  testWidgets('lira large, the second currency small; purchases only in lira', (t) async {
    final euro = CurrencyChoice(client: () => MockClient((r) async => http.Response('{"date":"2026-12-23","rate":50.0}', 200)));
    await t.runAsync(() => euro.pick('EUR'));
    final slip = PaySlip.of(sample(), first, sunday);
    Future<void> show(String name, {bool advances = true, bool bought = true}) => renderScreen(t, name, LangApp(key: UniqueKey(), theme: NohutStyle.theme, home: Scaffold(
      body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: PaySlipPaper(slip, currency: euro, advances: advances, bought: bought,
        printed: '21.12.2026 10:05'))))), size: const Size(452, 1500));
    String eur(int cents) => money((cents / 50).round()).replaceFirst('₺', '€');
    Finder hero(String text) => find.descendant(of: find.byKey(const ValueKey('slip-hero')), matching: find.text(text));
    await show('pay-slip-eur');
    expect(t.getSize(hero(money(slip.balance!))).height, greaterThan(t.getSize(hero(eur(slip.balance!))).height));
    expect(find.text(money(53419)), findsOneWidget);
    expect(find.text(eur(53419)), findsNothing, reason: 'purchases stay in lira');
    // Without the purchases the balance is the wage only.
    await show('pay-slip-hidden', advances: false, bought: false);
    expect(hero(money(slip.remaining!)), findsOneWidget);
    expect(find.text(money(53419)), findsNothing);
    expect(find.textContaining('Avans'), findsNothing);
    expect(find.textContaining('avans'), findsNothing);
    expect(find.text('toplam'), findsOneWidget, reason: 'the sum still holds the advance');
    expect(t.takeException(), isNull);
  });

  group('purchases for the shop', () {
    Map<String, dynamic> row(String id, String on, int cents, String what, {String state = 'open', String? of, String? method, String? at}) => {
      ...bought(on, cents, what, 'A101', state: state), 'id': id, 'partOf': of, 'method': method, 'decidedAt': at};
    final person = SlipPerson('2', 'Ayşe Örnek', weeks: const {}, claims: [
      row('a', '2026-12-05', 24500, 'Yoğurt'), row('b', '2026-12-05', 10000, 'Yoğurt', state: 'paid', of: 'a', method: 'Nakit', at: '2026-12-06T22:30:00Z'),
      row('c', '2026-12-16', 12000, 'Ekmek', state: 'paid', method: 'Havale/EFT', at: '2026-12-17T10:00:00Z'),
      row('d', '2026-12-16', 9900, 'İptal', state: 'cancelled'), row('e', '2026-12-20', 53419, 'Malzeme'), row('f', '2026-11-20', 700, 'Eski'),
      {...row('g', '2026-12-16', 100000, 'Avans'), 'kind': 'avans'}]);

    test('parts are one purchase; period and unpaid only', () {
      final s = ShopSlip.of(person, '2026-12-01', '2026-12-24');
      expect([for (final b in s.buys) (b.what, b.total, b.received, b.left)],
          [('Yoğurt', 34500, 10000, 24500), ('Ekmek', 12000, 12000, 0), ('Malzeme', 53419, 0, 53419)]);
      expect((s.total, s.received, s.left), (99919, 22000, 77919));
      expect(s.buys.first.got.single.day, '2026-12-07', reason: 'the day in Istanbul');
      expect([for (final b in ShopSlip.of(person, null, '2026-12-24', openOnly: true).buys) b.what], ['Eski', 'Yoğurt', 'Malzeme']);
      expect(ShopSlip.of(person, null, '2026-12-24').from, '2026-11-20');
      expect(shopSlipFileName(s), 'Dukkan-Alisverisleri_Ayse-Ornek_2026-12-01_2026-12-24.pdf');
    });

    testWidgets('the paper', (t) async {
      await renderScreen(t, 'shop-slip', LangApp(theme: NohutStyle.theme, home: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16),
        child: ShopSlipPaper(ShopSlip.of(person, '2026-12-01', '2026-12-24'), printed: '24.12.2026 15:05'))))), size: const Size(452, 900));
      expect(find.descendant(of: find.byKey(const ValueKey('slip-hero')), matching: find.text(money(77919))), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  for (final role in ['personel', 'yonetici']) {
    testWidgets('$role: periods, numbers, download and share', (t) async {
      final cloud = SyntheticCloud(clock: DateTime.utc(2026, 12, 24, 9)), saved = <String>[], shared = <String>[];
      final CloudLink link = cloud.link(role)..pollEvery = Duration.zero;
      await t.runAsync(() => link.login('syn-$role', '47302'));
      t.view.physicalSize = const Size(412, 1500);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(RepaintBoundary(key: shotKey, child: LangApp(theme: NohutStyle.theme, home: PaySlipPage(link: link, team: role == 'yonetici', now: cloud.now,
        save: (name, bytes, mime) async { saved.add('$name ${String.fromCharCodes(bytes.take(4))} $mime'); return ''; },
        share: (name, bytes) async => shared.add(name)))));
      await settle(t);
      expect(find.text('Test Personel'), findsWidgets);
      expect(find.byKey(const ValueKey('slip-hero')), findsOneWidget);
      // 960 minutes in the summary of Nohut POS, 2550 written: the rest counts at the hourly rate.
      if (role == 'yonetici') expect(find.textContaining(money(176000 + 1590 * 200)), findsWidgets);
      await shot(t, 'pay-slip-page-$role');
      for (final p in ['Bu hafta', 'Geçen ay', 'Bu ay', 'Geçen hafta']) {
        await t.tap(find.byKey(ValueKey('slip-period-$p')));
        await settle(t);
        expect(find.byKey(const ValueKey('slip-paper')), findsOneWidget, reason: p);
        expect(t.takeException(), isNull, reason: p);
      }
      // The slip changes its language, the app keeps its own.
      for (final (l, word) in [('fr', 'Fiche d’heures et de paie'), ('ar', ''), ('tr', 'Mesai ve Maaş Fişi')]) {
        await t.tap(find.byKey(const ValueKey('slip-lang')));
        await settle(t);
        await t.tap(find.byKey(ValueKey('slip-lang-$l')));
        await settle(t);
        if (l != 'ar') expect(find.text(word), findsOneWidget, reason: l);
        expect(appLang.value, AppLang.tr);
        expect(find.text('PDF indir'), findsOneWidget);
        await shot(t, 'pay-slip-page-$role-slip-$l');
      }
      Future<void> press(String key) async {
        await t.tap(find.byKey(ValueKey(key)));
        for (var i = 0; i < 40 && saved.length + shared.length < (key == 'slip-pdf' ? 1 : 2); i++) { await settle(t); }
      }
      await press('slip-pdf');
      expect(saved.single, allOf(startsWith('Maas-Fisi_Test-Personel_'), endsWith('.pdf %PDF application/pdf')));
      expect(find.text('PDF indirildi ✓'), findsOneWidget);
      await press('slip-share');
      expect(shared.single, endsWith('.pdf'));
      // The options are kept, and the purchases have a slip of their own.
      Future<void> tap(String key) async {
        await t.ensureVisible(find.byKey(ValueKey(key)));
        await t.tap(find.byKey(ValueKey(key)));
        await settle(t);
      }
      await tap('slip-show-bought');
      await shot(t, 'pay-slip-page-$role-options');
      await tap('slip-side');
      await t.tap(find.descendant(of: find.byKey(const ValueKey('slip-side')), matching: find.text('Dükkan alışverişleri')));
      await settle(t);
      await tap('slip-period-Tümü');
      expect(find.textContaining('Domates ve limon'), findsOneWidget);
      expect(find.byKey(const ValueKey('slip-currency-EUR')), findsNothing, reason: 'purchases are in lira');
      await shot(t, 'shop-slip-page-$role');
      await t.tap(find.byKey(const ValueKey('slip-pdf')));
      for (var i = 0; i < 40 && saved.length < 2; i++) { await settle(t); }
      expect(saved.last, startsWith('Dukkan-Alisverisleri_Test-Personel_'));
      expect(cloud.commands, isEmpty, reason: 'a slip writes nothing');
      expect(cloud.unknown, isEmpty);
      await t.pump(const Duration(seconds: 5));
    });
  }
}
