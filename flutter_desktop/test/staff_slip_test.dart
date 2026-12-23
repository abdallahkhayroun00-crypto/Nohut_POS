// Saat ve maaş fişi: same numbers as Maaşlar, Monday printing once, filters.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/payroll.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/receipt_layout.dart';
import 'package:nohut_falafel_desktop/staff_slip.dart';
import 'package:nohut_falafel_desktop/workforce.dart';

const week = '2026-12-14', sunday = '2026-12-20';
/// Monday 21 December 2026, 10:05 in Istanbul.
final monday = DateTime.utc(2026, 12, 21, 7, 5);

Json seed() {
  var n = 0;
  Json work(int id, String day, String start, String? end, {String? endDay}) => {
    'id': 'w${n++}', 'employeeId': id, 'source': 'manual', 'breakMinutes': 0,
    'start': instantOf(day, start).toIso8601String(),
    'end': end == null ? null : instantOf(endDay ?? day, end).toIso8601String()};
  final s = <String, dynamic>{...emptyPosState(), 'settings': <String, dynamic>{'printerName': 'XP-237B'}, 'employees': [
    {'id': 1, 'name': 'Sahip Test', 'role': 'Yönetici', 'active': true, 'payrollEligible': false},
    {'id': 2, 'name': 'Ayşe Örnek', 'role': 'Personel', 'active': true, 'payType': 'Saatlik', 'payRateCents': 10000},
    {'id': 3, 'name': 'Mehmet Örnek', 'role': 'Personel', 'active': true, 'payType': 'Haftalık Sabit', 'payRateCents': 500000},
    {'id': 4, 'name': 'Boş Örnek', 'role': 'Personel', 'active': true},
  ], 'shifts': [
    work(1, '2026-12-15', '10:00', '12:00'),
    work(2, week, '11:00', '21:45'),
    work(2, '2026-12-18', '18:00', '01:00', endDay: '2026-12-19'),
    work(2, '2026-12-18', '10:00', '12:00'),
    work(2, sunday, '12:00', null),
    work(2, '2026-12-21', '09:30', null),
    work(3, '2026-12-16', '10:00', '18:00'),
    {...work(2, '2026-12-17', '10:00', '18:00'), 'voided': true},
  ]};
  recordPayrollPayment(s, {'requestId': 'a', 'employeeId': 2, 'weekStart': week, 'method': 'Nakit', 'kind': 'Avans',
    'cashCents': 10000, 'paidOn': '2026-12-18'}, by: 'x', now: monday);
  recordPayrollPayment(s, {'requestId': 'b', 'employeeId': 2, 'weekStart': week, 'method': 'Nakit',
    'cashCents': 99900, 'paidOn': '2026-12-19'}, by: 'x', now: monday);
  reversePayrollPayment(s, {'id': 'pp_b', 'reason': 'yanlış'}, by: 'x', now: monday);
  return s;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a week: every day from-to, a late night on its own day, payroll numbers', () {
    final s = seed(), text = staffSlipText(s, 2, week, sunday, now: monday), pay = payrollStatus(s, 2, week, today: '2026-12-21');
    expect(text, contains('||Pzt\t645\t11:00–21:45'));
    expect(text, isNot(contains('Mola')), reason: 'owner 2026-12-22: there are no breaks');
    expect(text, contains('||Cum\t540\t10:00–12:00\t18:00–01:00'));
    expect(text, contains('||Paz\t0\t12:00–?'));
    expect(text, contains('Bitişi yazılmayan mesai'));
    expect(text, contains('||Per\t0\n'), reason: 'a cancelled Mesai is not printed');
    expect(text, isNot(contains('09:30')), reason: 'the new week stays out');
    expect(text, contains('[]Çalışma\t19 sa 45 dk\t3 gün'));
    expect(pay['earnedCents'], 197500);
    expect(text, contains('[]Maaş\t1.975 ₺\tsaati 100 ₺'));
    expect(text, contains('18.12 Avans · Nakit\t${formatTry(10000)}'));
    expect(text, isNot(contains(formatTry(99900))), reason: 'a corrected payment and its correction cancel out');
    expect(text, allOf(contains('##14 – 20 Aralık\tKısmen · 19 sa 45 dk'), contains('Maaş ${formatTry(197500)}\t*Kalan ${formatTry(187500)}')));
    expect(text, contains('=ALACAĞI\t${formatTry(pay['remainingCents'] as int)}'));
    final plain = staffSlipText(s, 2, week, sunday, now: monday, days: false, pay: false);
    expect(plain, isNot(anyOf(contains('₺'), contains('11:00'))));
  });

  test('two weeks: each one says paid or partly paid; shop purchases of the period join the balance', () {
    final s = seed();
    (s['shifts'] as List).add({'id': 'old', 'employeeId': 2, 'source': 'manual',
      'start': instantOf('2026-12-07', '10:00').toIso8601String(), 'end': instantOf('2026-12-07', '20:00').toIso8601String()});
    recordPayrollPayment(s, {'requestId': 'c', 'employeeId': 2, 'weekStart': '2026-12-07', 'method': 'Havale/EFT',
      'bankCents': 100000, 'paidOn': '2026-12-20'}, by: 'x', now: monday);
    Json claim(int id, String day, int cents, String what, String? place) =>
      {'employeeId': id, 'date': day, 'amountCents': cents, 'what': what, 'place': place};
    final claims = [claim(2, '2026-12-21', 16550, 'Turşu', 'A101'), claim(2, sunday, 53419, 'Malzeme\tplastik', 'Şakarlar'),
      claim(3, sunday, 999, 'Başkası', null)];
    final text = staffSlipText(s, 2, '2026-12-07', sunday, now: monday, claims: claims);
    expect(text, allOf(contains('##07 – 13 Aralık\tÖdendi · 10 sa'), contains('Maaş ${formatTry(100000)}\t*Kalan ${formatTry(0)}')));
    expect(text, contains('##14 – 20 Aralık\tKısmen'));
    expect(text, contains('20.12 Malzeme plastik · Şakarlar\t${formatTry(53419)}'));
    expect(text, isNot(anyOf(contains('A101'), contains('Başkası'))));
    expect(text, contains('=ALACAĞI\t${formatTry(187500 + 53419)}'));
    expect(staffTeamSlipText(s, [2, 3], week, sunday, now: monday, claims: claims),
      contains('=KALAN\t${formatTry(187500 + 500000 + 53419 + 999)}'));
    expect(staffSlipText(s, 2, week, sunday, now: monday, pay: false, claims: claims), isNot(contains('Şakarlar')));
  });

  test('part of a week: hours are priced, a fixed weekly wage is not guessed, no Kalan', () {
    final s = seed();
    final part = staffSlipText(s, 2, week, '2026-12-15', now: monday);
    expect(part, contains('=MAAŞ\t${formatTry(107500)}'));
    expect(part, isNot(contains('Kalan')));
    expect(staffSlipText(s, 3, '2026-12-15', sunday, now: monday), contains('Haftalık sabit ücret yalnız tam haftada'));
    expect(staffSlipText(s, 3, week, sunday, now: monday), contains('=ALACAĞI\t${formatTry(500000)}'));
  });

  test('Monday: people who worked and one summary, once; the owner is not staff', () async {
    var s = seed();
    final printed = <String>[];
    Future<(String, bool)?> run(DateTime at, {bool jam = false}) => printDueStaffSlips(read: () => s, now: at,
      edit: (c) { final next = copyJson(s); c(next); s = next; return true; },
      print: (t) async { if (jam) throw const FormatException('kağıt yok'); printed.add(t); });
    expect(await run(DateTime.utc(2026, 12, 21, 4, 59)), isNull, reason: 'before 08:00');
    expect((await run(monday))!.$2, false);
    expect(printed, hasLength(3));
    expect(printed.last, contains('=KALAN\t${formatTry(187500 + 500000)}'));
    expect(printed.join(), isNot(contains('Sahip Test')));
    expect(await run(monday.add(const Duration(minutes: 1))), isNull);
    expect(await run(DateTime.utc(2026, 12, 27, 20)), isNull);
    // Closed on Monday 28: the next open day prints it; a jam never repeats.
    (s['shifts'] as List).add({'id': 'x', 'employeeId': 2, 'source': 'manual',
      'start': instantOf('2026-12-22', '10:00').toIso8601String(), 'end': instantOf('2026-12-22', '12:00').toIso8601String()});
    expect((await run(DateTime.utc(2026, 12, 29, 8), jam: true))!.$2, true);
    expect(StaffSlipSettings.of(s).error, contains('kağıt yok'));
    expect(await run(DateTime.utc(2026, 12, 29, 9)), isNull);
  });

  test('a new Setup in the middle of a week prints nothing old; off is off; no printer waits', () async {
    final s = seed();
    expect(dueStaffSlipWeek(s, DateTime.utc(2026, 12, 22, 9)), isNull);
    expect(dueStaffSlipWeek(s, monday), week);
    (s['settings'] as Map)['printerName'] = '';
    expect(await printDueStaffSlips(read: () => s, edit: (_) => fail('not marked'), print: (_) async {}, now: monday), isNull);
    saveStaffSlipSettings(s, {'auto': false});
    expect(dueStaffSlipWeek(s, monday), isNull);
  });

  testWidgets('dialog: person and period filters, print, options stay', (t) async {
    await t.runAsync(() async {
      final body = FontLoader(NohutBrand.bodyFont)
        ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
        ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
      final heading = FontLoader(NohutBrand.headingFont)..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
      final icons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await Future.wait([body.load(), heading.load(), icons.load()]);
    });
    t.view.physicalSize = const Size(1100, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var s = seed();
    final printed = <String>[];
    await t.pumpWidget(MaterialApp(debugShowCheckedModeBanner: false, theme: NohutBrand.theme(), home: Scaffold(body: StaffSlipDialog(
      read: () => s, now: monday, print: (x) async => printed.add(x),
      edit: (c) { final next = copyJson(s); c(next); s = next; return true; }))));
    Future<void> settle() async {
      for (var i = 0; i < 4; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await t.pump(const Duration(milliseconds: 200));
      }
    }
    Future<void> tap(String key) async {
      await t.ensureVisible(find.byKey(ValueKey(key)));
      await t.tap(find.byKey(ValueKey(key)));
      await settle();
    }
    await settle();
    expect(find.text('3 Fiş Yazdır'), findsOneWidget);
    expect(find.byKey(const ValueKey('slip-person-1')), findsNothing);
    final out = Platform.environment['NOHUT_RENDER_DIR'];
    if (out != null) {
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('$out/staff-slip-dialog.png'));
      await t.runAsync(() async {
        final ids = staffSlipsForWeek(s, week, now: monday);
        for (var i = 0; i < ids.length; i++) {
          File('$out/staff-slip-$i.png').writeAsBytesSync((await renderReceipt(ids[i])).png);
        }
      });
    }
    if (out != null) {
      await t.runAsync(() async {
        final two = seed();
        recordPayrollPayment(two, {'requestId': 'c', 'employeeId': 2, 'weekStart': '2026-12-14', 'method': 'Havale/EFT',
          'bankCents': 98500, 'paidOn': '2026-12-20'}, by: 'x', now: monday);
        final text = staffSlipText(two, 2, '2026-12-07', sunday, now: monday, claims: [
          {'employeeId': 2, 'date': sunday, 'amountCents': 53419, 'what': 'Malzeme plastik', 'place': 'Şakarlar'}]);
        File('$out/staff-slip-weeks.png').writeAsBytesSync((await renderReceipt(text)).png);
      });
    }
    await tap('slip-person-2');
    expect(find.text('1 Fiş Yazdır'), findsOneWidget);
    await tap('slip-pay');
    expect(StaffSlipSettings.of(s).pay, false);
    await tap('slip-print');
    expect(printed.single, contains('@Ayşe Örnek'));
    expect(printed.single, isNot(contains('₺')));
    expect(find.text('1 fiş yazıcıya gönderildi.'), findsOneWidget);
    await tap('slip-period-Geçen ay');
    await tap('slip-everyone');
    expect(find.text('0 Fiş Yazdır'), findsOneWidget);
    await tap('slip-auto');
    expect(StaffSlipSettings.of(s).auto, false);
    expect(t.takeException(), isNull);
  });
}
