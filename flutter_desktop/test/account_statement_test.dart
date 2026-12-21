import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/customer_accounts.dart';
import 'package:nohut_falafel_desktop/operations.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/receipt_layout.dart';

Json pickup(int id, int customer, DateTime at, List<(String, int, int)> lines, {int paid = 0}) => {
  'id': id, 'dailyNumber': id, 'source': 'Gel-Al', 'createdAt': at.toIso8601String(),
  'customer': {'id': customer, 'name': 'redline ş'}, 'closed': false, 'events': <dynamic>[],
  'batches': [{'id': 1, 'lines': [
    for (final (n, q, p) in lines) {'name': n, 'qty': q, 'price': p / 100},
  ]}],
  'payments': paid == 0 ? <dynamic>[] : [{'method': 'Nakit', 'amount': paid / 100}],
};

Future<void> fonts(WidgetTester t) => t.runAsync(() async {
  final body = FontLoader(NohutBrand.bodyFont)
    ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
    ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
  final heading = FontLoader(NohutBrand.headingFont)
    ..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
  await Future.wait([body.load(), heading.load()]);
});

void main() {
  test('one statement lists every unpaid order across days with one total', () {
    final state = emptyPosState();
    final id = savePickupCustomer(state, name: 'redline ş', phone: '05321234567');
    state['orders'] = [
      pickup(9, id, DateTime.utc(2026, 12, 18, 9), [('Falafel Porsiyon', 2, 20000)]),
      pickup(4, id, DateTime.utc(2026, 11, 20, 9), [('Patates', 1, 15000), ('Ayran', 2, 3000)], paid: 5000),
      pickup(5, id, DateTime.utc(2026, 12, 1, 9), [('Dürüm', 1, 18000)], paid: 18000),
    ];
    final account = pickupOpenAccounts(state).single;
    final text = accountStatementText(account, now: DateTime.utc(2026, 12, 18, 16));
    final lines = text.split('\n');
    expect(lines.first, 'NOHUT FALAFEL · HESAP ÖZETİ');
    expect(text, contains('MALİ FİŞ DEĞİLDİR'));
    expect(text, contains('Açık Hesap · redline ş'));
    expect(text, contains('2 ödenmemiş sipariş'));
    // Oldest day first; the settled order is not on the slip.
    final a = lines.indexWhere((l) => l.startsWith('Sipariş #0004 · 20.11.2026'));
    final b = lines.indexWhere((l) => l.startsWith('Sipariş #0009 · 18.12.2026'));
    expect(a, greaterThan(0));
    expect(b, greaterThan(a));
    expect(text, isNot(contains('Sipariş #0005')));
    expect(text, contains('2 × Falafel Porsiyon · 400,00 ₺'));
    expect(text, contains('Sipariş kalanı 160,00 ₺'));
    expect(lines.sublist(lines.length - 3), ['Toplam 610,00 ₺', 'Ödenen 50,00 ₺', 'Kalan 560,00 ₺']);
  });

  testWidgets('16-person group bill and a long account slip print in parts', (t) async {
    await fonts(t);
    const settings = {'paperWidthMm': 57, 'printableWidthMm': 48};
    final group = {
      'id': 7, 'dailyNumber': 7, 'source': 'Masa', 'table': 'Masa 2',
      'createdAt': DateTime.utc(2026, 12, 18, 14, 54).toIso8601String(),
      'closed': false, 'events': <dynamic>[], 'payments': <dynamic>[],
      'batches': [{'id': 1, 'lines': [
        for (var i = 0; i < 28; i++) {'name': 'Ürün ${i + 1} Beyrut Tabağı', 'qty': 1 + i % 3, 'price': 150.0},
      ]}],
    };
    final parts = (await t.runAsync(() async {
      final art = await renderReceipt(billText(group), settings: settings);
      expect(art.height, greaterThan(200 * 8));
      return splitReceipt(art, settings: settings, reference: '#7');
    }))!;
    expect(parts.length, greaterThanOrEqualTo(2));
    for (final p in parts) {
      expect(p.height, lessThanOrEqualTo(200 * 8));
    }
    final state = emptyPosState();
    final id = savePickupCustomer(state, name: 'redline ş', phone: '05321234567');
    state['orders'] = [
      for (var i = 1; i <= 6; i++)
        pickup(i, id, DateTime.utc(2026, 12, i, 9), [('Falafel Dürüm', 2, 20000), ('Ayran', 1, 3000)]),
    ];
    final text = accountStatementText(pickupOpenAccounts(state).single);
    final slip = (await t.runAsync(() async {
      final art = await renderReceipt(text, settings: settings);
      return (art, await splitReceipt(art, settings: settings));
    }))!;
    final out = Platform.environment['NOHUT_RENDER_DIR'];
    if (out != null) {
      File('$out/account-statement.png')..createSync(recursive: true)..writeAsBytesSync(slip.$1.png);
    }
    expect(slip.$2.every((p) => p.height <= 200 * 8), true);
  });
}
