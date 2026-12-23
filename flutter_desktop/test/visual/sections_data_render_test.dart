// Finans, Raporlar, Geri Bildirimler and Google İşletme Profili with priced
// synthetic data, for the section redesign's before/after review. Synthetic
// names and numbers only. PNGs only when NOHUT_RENDER_DIR is set; without it
// this is a smoke test that no page throws or overflows with real-looking data.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/finance_logic.dart';
import 'package:nohut_falafel_desktop/finance_sync_server.dart';
import 'package:nohut_falafel_desktop/main.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/review_repository.dart';
import 'package:nohut_falafel_desktop/review_sync_service.dart';
import 'package:nohut_falafel_desktop/workforce.dart';

import 'pos_flow_render_test.dart' show line, shot;

String _day(DateTime d) => d.toIso8601String().substring(0, 10);

/// Days of the current Istanbul month up to today, newest last.
List<String> _monthDays(DateTime now) {
  final today = DateTime.utc(now.year, now.month, now.day);
  return [
    for (var i = 1; i <= today.day; i++) _day(DateTime.utc(now.year, now.month, i)),
  ];
}

void seedSections(PosStore store, DateTime now) {
  final s0 = store.read();
  final s = s0.data;
  final days = _monthDays(now);
  String back(int n) => days[(days.length - 1 - n).clamp(0, days.length - 1)];
  s['settings'] = {
    ...(s['settings'] as Map? ?? const {}),
    'autoPrint': false, 'qrAutoSync': false,
    // Trendyol fee known; Migros fee deliberately unknown (stays "—").
    'platformDeductionRates': {'Trendyol Go': 38.4, 'Yemeksepeti': 32.0},
  };
  s['localMenu'] = [
    {'id': 0, 'name': 'Falafel Dürüm', 'category': 'wrap', 'price': 160},
    {'id': 1, 'name': 'Falafel Tabağı', 'category': 'plate', 'price': 230},
    {'id': 2, 'name': 'Humus', 'category': 'meze', 'price': 110},
    {'id': 3, 'name': 'Ayran', 'category': 'drink', 'price': 35},
  ];
  // Local paid sales today.
  for (final (source, table, lines, method) in [
    ('Masa', 3, [line(0, 'Falafel Dürüm', 160, 2), line(3, 'Ayran', 35, 2)], 'Kart'),
    ('Masa', 5, [line(1, 'Falafel Tabağı', 230, 3), line(2, 'Humus', 110, 2)], 'Nakit'),
    ('Masa', 1, [line(1, 'Falafel Tabağı', 230, 1), line(3, 'Ayran', 35, 1)], 'Kart'),
    ('Gel-Al', null, [line(0, 'Falafel Dürüm', 160, 4)], 'Nakit'),
    ('Gel-Al', null, [line(0, 'Falafel Dürüm', 160, 2), line(2, 'Humus', 110, 1)], 'Kart'),
  ]) {
    final o = newLocalOrder(state: s, source: source, table: table, productLines: lines,
        customer: source == 'Gel-Al' ? {'name': 'Müşteri'} : null);
    recordPayment(o, orderDueCents(o), method,
        receivedCents: method == 'Nakit' ? orderDueCents(o) : null);
  }
  // One open table so unpaid totals are not empty.
  newLocalOrder(state: s, source: 'Masa', table: 2, productLines: [
    line(0, 'Falafel Dürüm', 160, 1), line(3, 'Ayran', 35, 1)]);

  // Online deliveries this month.
  final tgo = <Map<String, dynamic>>[];
  var n = 0;
  for (final (ago, total) in [(0, 48500), (0, 31250), (1, 67400), (2, 22900),
      (4, 54100), (6, 39800), (9, 71200), (12, 28650)]) {
    tgo.add({'packageId': 'tgo-syn-${n++}', 'orderNumber': '${1100 + n}',
      'status': 'Delivered', 'totalCents': total,
      'createdAt': '${back(ago)}T11:${10 + n}:00Z'});
  }
  tgo.add({'packageId': 'tgo-syn-x', 'status': 'Cancelled', 'totalCents': 19900,
    'createdAt': '${back(0)}T09:00:00Z'});
  s['trendyolGoOrders'] = tgo;
  final month = days.last.substring(0, 7);
  saveManualPlatformIncome(s, source: 'Yemeksepeti', month: month,
      kind: 'Brüt', amountCents: 1240000, note: 'Aylık ekstre');

  // Expenses.
  for (final (ago, store, amounts) in [
    (0, 'BİM', [48550, 12900, 7400]), (1, 'A101', [21350]),
    (3, 'Hakmar', [36800, 9900]), (6, 'Şok', [15400]),
  ]) {
    saveQuickMaterialPurchase(s, date: back(ago), storeBrand: store,
        amountsCents: amounts, paymentMethod: 'Nakit');
  }
  saveMaterialPurchase(s, date: back(2), title: 'Nohut', unit: 'kg',
      quantityMilli: 25000, pricePerUnitCents: 6450, storeBrand: 'Hakmar');
  saveMaterialPurchase(s, date: back(5), title: 'Ayçiçek Yağı', unit: 'lt',
      quantityMilli: 18000, pricePerUnitCents: 8990, storeBrand: 'BİM',
      discountType: 'Yüzde', discountValue: 5);
  for (final (cat, name, amount, due) in [
    ('Kira', 'Dükkan kirası', 4500000, 5), ('SGK', 'SGK primleri', 1850000, 26),
    ('Muhasebe', 'Mali müşavir', 300000, 15),
    ('Elektrik / Su / Doğalgaz', 'Doğalgaz', 640000, 28),
    ('İnternet', 'Fiber internet', 79900, 10),
  ]) {
    saveMonthlyFixed(s, category: cat, name: name, amountCents: amount,
        startMonth: '2026-01', dueDay: due);
  }
  final kira = financeRows(s, 'monthlyFixed').first;
  markMonthlyFixedPaid(s, kira['id'] as int, month, true);
  for (final (ago, cat, name, amount, method) in [
    (1, 'Temizlik', 'Deterjan ve paspas', 68500, 'Nakit'),
    (4, 'Yol / Nakliye', 'Tüp gaz taşıma', 25000, 'Nakit'),
    (7, 'Bakım / Onarım', 'Fritöz termostatı', 185000, 'Kart'),
  ]) {
    saveOtherExpense(s, day: back(ago), category: cat, name: name,
        amountCents: amount, paymentMethod: method);
  }

  // Reviews (verified store, a mix of scores and reply states).
  const storeId = '316490';
  Json review(String id, int ago, num score, String? text,
      {List<String> products = const [], Map? answer, String? order}) => normalizeTgoReview({
    'reviewId': id,
    'createdDate': DateTime.parse('${back(ago)}T15:20:00Z').millisecondsSinceEpoch,
    'orderCreatedDate': DateTime.parse('${back(ago)}T12:05:00Z').millisecondsSinceEpoch,
    'orderParentId': order ?? 'TY-${id.hashCode.abs() % 900000 + 100000}',
    'rating': {'average': score, 'flavorScore': score, 'serviceScore': score, 'deliveryScore': score},
    'comment': {if (text != null) 'text': text, if (answer != null) 'restaurantAnswer': answer},
    'products': [for (final p in products) {'name': p}],
  }, supplierId: '1234567', storeId: storeId)!;
  s[reviewRowsStateKey] = [
    review('r1', 0, 5, 'Falafeller çıtır ve sıcak geldi, humus da çok iyiydi. Tekrar sipariş vereceğim.',
        products: ['Falafel Dürüm', 'Humus']),
    review('r2', 0, 2, 'Sipariş 50 dakikada geldi ve dürüm soğumuştu.',
        products: ['Falafel Dürüm']),
    {...review('r3', 1, 4.5, 'Porsiyon doyurucu, sos biraz az.',
        products: ['Falafel Tabağı'],
        answer: {'text': 'Geri bildiriminiz için teşekkürler, sos miktarını artırdık.', 'status': 'APPROVED'}),
      'read': true},
    {...review('r4', 2, 5, null, products: ['Falafel Tabağı', 'Ayran']), 'read': true},
    {...review('r5', 3, 4, 'Lezzetli ama paket biraz ezilmişti.',
        products: ['Falafel Dürüm'],
        answer: {'text': 'Paketlemeyi güçlendiriyoruz, teşekkür ederiz.', 'status': 'WAITING_FOR_APPROVE'}),
      'read': true},
    {...review('r6', 5, 3, 'Ortalama.', products: ['Humus']), 'read': true},
    {...review('r7', 8, 5, 'Bölgedeki en iyi falafel.', products: ['Falafel Dürüm']), 'read': true},
    // Heard from the partner app's notification on the restaurant phone.
    heardReview({'platform': 'yemeksepeti', 'reviewId': 'h1', 'average': 50, 'createdAt': '${back(0)}T14:10:00Z',
      'comment': 'Dürüm sıcacık geldi, elinize sağlık.'})!,
    heardReview({'platform': 'migros_yemek', 'reviewId': 'h2', 'average': null, 'createdAt': '${back(1)}T12:05:00Z',
      'comment': 'Humus çok güzeldi.'})!,
    {...review('r8', 11, 1, 'Yanlış ürün geldi.',
        products: ['Falafel Tabağı'],
        answer: {'text': 'Özür dileriz, iletişime geçtik.', 'status': 'REJECTED',
          'rejectedReason': {'reason': 'İletişim bilgisi içeriyor', 'reasonId': 3}}),
      'read': true},
  ];
  s[reviewSyncStateKey] = {
    'state': 'ok', 'supplierId': '1234567', 'storeId': storeId,
    'storeName': 'Nohut Falafel', 'identityState': 'verified', 'discovery': 'ok',
    'apiAvailability': 'available',
    'lastSuccessAt': '${back(0)}T08:30:00Z', 'lastAttemptAt': '${back(0)}T08:30:00Z',
    'latestReviewAt': '${back(0)}T15:20:00Z', 'retrieved': 8, 'pages': 1,
    'newReviews': 2, 'updatedReviews': 0,
  };
  store.replace(s, s0.revision);
}

void seedPayroll(PosStore store, DateTime now) {
  final people = asMaps(store.read().data['employees']);
  if (people.length < 2) return;
  final a = people[0]['id'] as int, b = people[1]['id'] as int;
  final today = DateTime.utc(now.year, now.month, now.day);
  // Three finished days are needed (Mon–Wed shifts end at 20:00): early in
  // the week the seeded week is the previous one, so a Monday run passes.
  final monday = today.subtract(Duration(days: today.weekday - 1 + (today.weekday < 4 ? 7 : 0)));
  Json mgr(String id, String action, Map<String, dynamic> data) => FinanceSyncServer.managerWrite(store,
      {'requestId': 'req-render-sections-$id', 'operation': 'managerWrite', 'action': action,
        'data': data, 'actor': 'mudur'});
  void work(int who, String id, DateTime d, String start, String end) {
    if (d.isAfter(today)) return;
    applyWorkCommand(store, {'requestId': id, 'action': 'work_save', 'date': _day(d),
      'start': start, 'end': end, 'breakMinutes': 0}, actorId: who, actorName: 'x', now: now);
  }
  mgr('r1', 'payroll_rate', {'employeeId': a, 'payType': 'Saatlik', 'rateCents': 12000,
    'effectiveFrom': '2026-01-01'});
  mgr('r2', 'payroll_rate', {'employeeId': b, 'payType': 'Saatlik', 'rateCents': 11000,
    'effectiveFrom': '2026-01-01'});
  work(a, 'rs-0001', monday, '09:00', '17:00');
  work(a, 'rs-0002', monday.add(const Duration(days: 1)), '09:00', '18:00');
  work(b, 'rs-0003', monday.add(const Duration(days: 1)), '12:00', '20:00');
  work(b, 'rs-0004', monday.add(const Duration(days: 2)), '12:00', '19:30');
  mgr('p1', 'payroll_payment', {'employeeId': a, 'weekStart': _day(monday),
    'paidOn': _day(monday.add(const Duration(days: 1))), 'method': 'Nakit', 'cashCents': 60000});
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  for (final (name, size) in [
    ('1536', const Size(1536, 864)),
    ('1280', const Size(1280, 720)),
  ]) {
    testWidgets('redesigned sections render with data at $name', (t) async {
      if (Platform.environment['NOHUT_RENDER_DIR'] != null) {
        await t.runAsync(() async {
          final body = FontLoader(NohutBrand.bodyFont)
            ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
            ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
          final heading = FontLoader(NohutBrand.headingFont)
            ..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
          final icons = FontLoader('MaterialIcons')
            ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
          await Future.wait([body.load(), heading.load(), icons.load()]);
        });
      }
      final dir = Directory.systemTemp.createTempSync('nohut-sections-data');
      final file = '${dir.path}/db.sqlite3';
      final store = PosStore(databaseFile: file);
      final now = DateTime.now().toUtc();
      seedPayroll(store, now);
      seedSections(store, now);
      store.dispose();
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(() async {
        await t.pumpWidget(const SizedBox.shrink());
        t.view.reset();
        dir.deleteSync(recursive: true);
      });
      await t.pumpWidget(NohutFalafelApp(databaseFile: file, startServer: false));
      await t.pumpAndSettle();

      Future<void> open(String label) async {
        await t.ensureVisible(find.text(label).first);
        await t.tap(find.text(label).first);
        await settle(t);
        expect(t.takeException(), isNull, reason: '$label at $name');
      }

      await open('Finans & Raporlar');
      await shot(t, 'data-$name-finans');
      for (final (key, label) in const [
        ('malzeme', 'Günlük Malzeme'),
        ('sabit', 'Sabit Giderler'), ('diger', 'Diğer Giderler'),
      ]) {
        await t.ensureVisible(find.byKey(ValueKey('finance-tab-$label')));
        await t.tap(find.byKey(ValueKey('finance-tab-$label')));
        await settle(t);
        expect(t.takeException(), isNull, reason: 'Finans $label at $name');
        await shot(t, 'data-$name-finans-$key');
      }
      await t.ensureVisible(find.byKey(const ValueKey('finance-tab-Satış Raporu')));
      await t.tap(find.byKey(const ValueKey('finance-tab-Satış Raporu')));
      await settle(t);
      await shot(t, 'data-$name-raporlar');
      await t.ensureVisible(find.byKey(const ValueKey('report-preset-chip-Son 30 Gün')));
      await t.tap(find.byKey(const ValueKey('report-preset-chip-Son 30 Gün')));
      await settle(t);
      for (final (key, label) in const [
        ('satislar', 'Satışlar'), ('urunler', 'Ürünler'),
        ('trendyol', 'Trendyol Analitik'), ('genel', 'Genel Bakış'),
      ]) {
        await t.ensureVisible(find.byKey(ValueKey('report-tab-$label')));
        await t.tap(find.byKey(ValueKey('report-tab-$label')));
        await settle(t);
        expect(t.takeException(), isNull, reason: 'Raporlar $label at $name');
        await shot(t, 'data-$name-raporlar-$key');
      }
      await t.tap(find.byKey(const ValueKey('navigation-staff')));
      await settle(t);
      await shot(t, 'data-$name-personel');
      for (final (key, label) in const [('maas', 'Maaş'), ('bilgi', 'Bilgiler'), ('ayar', 'Hesap & Ayarlar')]) {
        await t.ensureVisible(find.byKey(ValueKey('staff-person-tab-$label')));
        await t.tap(find.byKey(ValueKey('staff-person-tab-$label')));
        await settle(t);
        expect(t.takeException(), isNull, reason: 'Personel $label at $name');
        await shot(t, 'data-$name-personel-$key');
      }
      for (final (key, label) in const [('cizelge', 'Haftalık Çizelge'), ('maaslar', 'Maaşlar')]) {
        await t.ensureVisible(find.byKey(ValueKey('staff-tab-$label')));
        await t.tap(find.byKey(ValueKey('staff-tab-$label')));
        await settle(t);
        expect(t.takeException(), isNull, reason: 'Personel $label at $name');
        await shot(t, 'data-$name-personel-$key');
      }
      await open('Geri Bildirimler');
      await shot(t, 'data-$name-geri-bildirim');
      await open('Google İşletme Profili');
      await shot(t, 'data-$name-google');

      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(minutes: 2));
    });
  }
}
