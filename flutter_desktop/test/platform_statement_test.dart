import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/overview_metrics.dart';
import 'package:nohut_falafel_desktop/platform_net.dart';
import 'package:nohut_falafel_desktop/platform_statement.dart';
import 'package:nohut_falafel_desktop/platform_statement_ui.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/sync_field_registry.dart';

// Synthetic reports only. No real platform data.
const ys = 'Yemeksepeti', migros = 'Migros Yemek';
const compactHeader = 'date,time,id,gross_cents,net_cents,status,note\n';

bool wholeDays(String from, String to, String stamp) {
  final d = DateTime.tryParse(stamp);
  if (d == null) return false;
  final day = d.toUtc().add(const Duration(hours: 3)).toIso8601String().substring(0, 10);
  return day.compareTo(from) >= 0 && day.compareTo(to) <= 0;
}

void main() {
  group('amounts and dates', () {
    test('Turkish and dotted amounts become exact kuruş', () {
      expect(reportCents('1.580,00'), 158000);
      expect(reportCents('957,66'), 95766);
      expect(reportCents('12,5'), 1250);
      expect(reportCents('1580.50'), 158050);
      expect(reportCents('1,580.50'), 158050);
      expect(reportCents('1.234'), 123400);
      expect(reportCents('₺ 45'), 4500);
      expect(reportCents('45,90 TL'), 4590);
      expect(reportCents('0,07'), 7);
      for (final bad in ['', '-5,00', 'oops', '1,2,3', '12.345,678', '1.23.4']) {
        expect(reportCents(bad), isNull, reason: bad);
      }
    });

    test('semicolon export, dd.MM.yyyy dates and separate time column', () {
      const csv = 'Sipariş Numarası;Tarih;Saat;Durum;Sipariş Tutarı;Hakediş\r\n'
          'M-1;17.12.2026;23:40;Teslim Edildi;250,00;190,00\r\n'
          'M-2;18.12.2026;00:10;Tamamlandı;"1.100,50";"880,40"\r\n';
      final p = PlatformStatement.parse(csv, source: migros,
          now: DateTime.utc(2026, 12, 18, 12));
      expect(p.sortedDays, ['2026-12-17', '2026-12-18']);
      expect(p.grossCents, 25000 + 110050);
      expect(p.netCents, 19000 + 88040);
      expect(p.rows.firstWhere((r) => r['id'] == 'M-2')['time'], '00:10');
    });

    test('UTC timestamps are moved to the Istanbul day', () {
      const csv = 'Order ID,Order Date,Status,Total Amount\n'
          'X1,2026-12-17T22:30:00Z,Delivered,100.00\n';
      final p = PlatformStatement.parse(csv, source: migros,
          now: DateTime.utc(2026, 12, 18, 12));
      expect(p.sortedDays, ['2026-12-18']);
      expect(p.rows.single['time'], '01:30');
      expect(p.hasNet, isFalse);
      expect(p.netCents, isNull);
    });

    test('Windows-1254 bytes decode Turkish letters', () {
      final bytes = [...latin1.encode('Sipari'), 0xFE, ...latin1.encode(' No')];
      expect(decodeReportBytes(bytes), 'Sipariş No');
      expect(decodeReportBytes(utf8.encode('Sipariş')), 'Sipariş');
    });
  });

  group('Yemeksepeti orderDetails', () {
    test('native CSV: BOM, quoting, decimals, cancellations, fees', () {
      const csv = '\uFEFFRestoran Adı,Sipariş No,Sipariş Durumu,Siparişin Alındığı Zaman,Ara Toplam,Tahmini Kazanç,Ödeme tutarı,Önlenebilir iptal ücreti,Sipariş ürünleri\r\n'
          'Demo,test-a,Teslim Edildi,2026-12-01 12:35,"1.580,00","957,66","900,00","0,00","Demo, ""extra"""\r\n'
          'Demo,test-b,İptal Edildi,2026-12-01 13:15,"420,00",,,"10,00",Demo\r\n';
      final now = DateTime.utc(2026, 12, 7, 12);
      final p = PlatformStatement.parse(csv, source: ys, now: now);
      expect(p.rows.length, 2);
      expect(p.delivered.length, 1);
      expect(p.grossCents, 158000);
      expect(p.netCents, 95766);
      final cancelled = p.rows.firstWhere((r) => r['id'] == 'test-b');
      expect(cancelled['note'], 'preventable_cancel');
      expect(cancelled['reportDetails']['cancellationFeeCents'], 1000);
      expect(p.rows.firstWhere((r) => r['id'] == 'test-a')['reportDetails']['products'],
          'Demo, "extra"');
      final s = emptyPosState();
      p.apply(s, expectedSnapshot: p.snapshot(s), now: now);
      final sale = daySales(s, '2026-12-01');
      expect(sale.onlineGrossCents, 158000);
      expect(sale.estimatedOnlineNetCents, 95766);
      expect(sale.orders, 1);
      expect(asMaps(s['orders']), isEmpty, reason: 'never creates POS orders');
      expect(() => PlatformStatement.parse(
          csv.replaceFirst('Teslim Edildi', 'Hazırlanıyor'), source: ys, now: now),
          throwsFormatException);
      expect(() => PlatformStatement.parse(
          csv.replaceFirst('"957,66"', '"oops"'), source: ys, now: now),
          throwsFormatException);
    });

    test('rejects bad rows with a line number', () {
      final now = DateTime.utc(2026, 11, 30);
      const valid = '2026-11-20,12:30,test-1,20000,12000,delivered,';
      for (final bad in [
        '2026-11-20,25:30,test-1,20000,12000,delivered,',
        '2026-11-20,12:30,test-1,20000,21000,delivered,',
        '2027-11-20,12:30,test-1,20000,12000,delivered,',
        '$valid\n$valid',
      ]) {
        expect(() => PlatformStatement.parse(compactHeader + bad, source: ys, now: now),
            throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('Satır'))));
      }
      expect(() => PlatformStatement.parse('a,b\n1,2', source: ys, now: now),
          throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('Sipariş No'))));
      expect(() => PlatformStatement.parse(compactHeader + valid, source: 'Trendyol Go', now: now),
          throwsFormatException);
    });
  });

  group('real panel formats (synthetic values)', () {
    test('Yemeksepeti "Alındı" (Restoran Teslimatlı) counts on a closed day', () {
      const head = 'Sipariş No,Teslimat türü,Sipariş Durumu,Siparişin Alındığı Zaman,Ara Toplam,Tahmini Kazanç\n';
      const csv = '${head}r-1,Restoran Teslimatlı,Alındı,2026-12-19 14:31,"485,00","415,16"\n'
          'r-2,Yemeksepeti Teslimatlı,Teslim Edildi,2026-12-19 15:00,"1.050,00","637,25"\n';
      final p = PlatformStatement.parse(csv, source: ys, now: DateTime.utc(2026, 12, 21, 12));
      expect(p.delivered.length, 2);
      expect(p.grossCents, 48500 + 105000);
      expect(p.netCents, 41516 + 63725);
    });

    test('the running day: finished and own-courier orders count, open ones wait', () {
      const head = 'Sipariş No,Teslimat türü,Sipariş Durumu,Siparişin Alındığı Zaman,Ara Toplam,Tahmini Kazanç\n';
      const first = '${head}n-1,Restoran Teslimatlı,Alındı,2026-12-21 10:00,"100,00","80,00"\n'
          'n-2,Yemeksepeti Teslimatlı,Teslim Edildi,2026-12-21 11:00,"200,00","120,00"\n';
      const open = 'n-3,Yemeksepeti Teslimatlı,Alındı,2026-12-21 14:50,"300,00","180,00"\n'
          'n-4,Yemeksepeti Teslimatlı,Hazırlanıyor,2026-12-21 14:55,"50,00",\n';
      final now = DateTime.utc(2026, 12, 21, 12), s = emptyPosState();
      final p = PlatformStatement.parse(first + open, source: ys, now: now);
      expect((p.delivered.length, p.grossCents, p.todayOpen, p.todayTaken, p.today), (2, 30000, 2, 1, '2026-12-21'));
      p.apply(s, expectedSnapshot: p.snapshot(s), now: now);
      expect(unfinishedImportDays(s, ys, '2026-12-21'), isEmpty);
      expect(unfinishedImportDays(s, ys, '2026-12-22'), ['2026-12-21']);

      // Next day with everything delivered: no question, nothing twice.
      final later = DateTime.utc(2026, 12, 22, 8);
      final full = PlatformStatement.parse('${first}n-3,Yemeksepeti Teslimatlı,Teslim Edildi,2026-12-21 14:50,"300,00","180,00"\n',
          source: ys, now: later);
      expect((full.today, full.existingDays(s)), (null, 0));
      full.apply(s, expectedSnapshot: full.snapshot(s), now: later);
      expect(manualDailyPlatformSale(s, ys, '2026-12-21')!['grossCents'], 60000);
      expect(unfinishedImportDays(s, ys, '2026-12-22'), isEmpty);

      // Only open orders: said plainly, nothing saved.
      expect(() => PlatformStatement.parse(head + open, source: ys, now: now),
          throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('2 siparişi henüz tamamlanmadı'))));
      // An unfinished order of a past day is still refused.
      expect(() => PlatformStatement.parse(head + open, source: ys, now: later), throwsFormatException);
    });

    test('a file with fewer orders, or one the owner removed, still asks', () {
      const head = 'Sipariş No,Sipariş Durumu,Siparişin Alındığı Zaman,Ara Toplam,Tahmini Kazanç\n';
      const a = 'm-1,Teslim Edildi,2026-12-21 10:00,"100,00","80,00"\n', b = 'm-2,Teslim Edildi,2026-12-21 11:00,"200,00","120,00"\n';
      final now = DateTime.utc(2026, 12, 21, 12), s = emptyPosState();
      final both = PlatformStatement.parse(head + a + b, source: ys, now: now)..apply(s, expectedSnapshot: jsonEncode([null]), now: now);
      expect(PlatformStatement.parse(head + a, source: ys, now: now).existingDays(s), 1);
      excludeImportedPlatformOrder(s, source: ys, day: '2026-12-21', id: 'm-2', now: now.add(const Duration(minutes: 1)),
          expectedUpdatedAt: '${manualDailyPlatformSale(s, ys, '2026-12-21')!['updatedAt']}');
      expect(both.existingDays(s), 1);
    });

    test('own-courier Yemeksepeti rows use the Finans rate, not the report net', () {
      const csv = 'Sipariş No,Teslimat türü,Sipariş Durumu,Siparişin Alındığı Zaman,Ara Toplam,Tahmini Kazanç\n'
          'c-1,Yemeksepeti Teslimatlı,Teslim Edildi,2026-12-09 12:00,"430,00","260,97"\n'
          'c-2,Restoran Teslimatlı,Alındı,2026-12-13 12:00,"665,00","569,24"\n';
      final now = DateTime.utc(2026, 12, 21, 12);
      final p = PlatformStatement.parse(csv, source: ys, now: now,
          ownCourierDeduction: (day) => 40);
      expect(p.ownCourierOrders, 1);
      expect(p.days['2026-12-09']!.single['netCents'], 26097);
      expect(p.days['2026-12-13']!.single['netCents'], 66500 - 26600);
      final raw = PlatformStatement.parse(csv, source: ys, now: now);
      expect(raw.ownCourierWithoutRate, 1);
      expect(raw.days['2026-12-13']!.single['netCents'], 56924);
    });

    test('Migros Yemek panel text paste', () {
      const text = 'Sipariş No:\n900001\n20.12.2026, 17:19\nZincir:Demo\nRestoran:Demo, Şube\n'
          '1 x Demo Dürüm, 1 x Su\nTutar:210,00 TL\nKurye:\nMigros Yemek Teslimatı\n'
          'Migros Yemek Katkısı\n  329,99 TL\n'
          'Sipariş No:\n900002\n19.12.2026, 20:48\nZincir:Demo\nRestoran:Demo, Şube\n'
          '1 x Demo Tabağı\nTutar:1.010,00 TL\nKurye:\nMigros Yemek Teslimatı\n\n1';
      final p = PlatformStatement.parseMigrosText(text, now: DateTime.utc(2026, 12, 21, 12));
      expect(p.source, migros);
      expect(p.sortedDays, ['2026-12-19', '2026-12-20']);
      expect(p.grossCents, 21000 + 101000);
      expect(p.netCents, isNull);
      final first = p.days['2026-12-20']!.single;
      expect(first['time'], '17:19');
      expect(importedOrderProducts(first), '1 x Demo Dürüm, 1 x Su');
      final s = emptyPosState();
      p.apply(s, expectedSnapshot: p.snapshot(s));
      expect(manualDailyPlatformSale(s, migros, '2026-12-19')!['grossCents'], 101000);
      // Same text again changes nothing.
      final again = PlatformStatement.parseMigrosText(text, now: DateTime.utc(2026, 12, 21, 12));
      expect(again.unchangedDays(s), 2);
      for (final bad in ['', 'Sipariş No:\nabc\n20.12.2026, 17:19\nTutar:5,00 TL',
        'Sipariş No:\n900003\n2026-12-20 17:19\nTutar:5,00 TL',
        'Sipariş No:\n900004\n22.12.2026, 10:00\nTutar:5,00 TL',
        'Sipariş No:\n900005\n20.12.2026, 10:00\nKurye:']) {
        expect(() => PlatformStatement.parseMigrosText(bad, now: DateTime.utc(2026, 12, 21, 12)),
            throwsFormatException, reason: bad);
      }
    });
  });

  group('import into the POS', () {
    test('repeat import never double counts; stale preview fails', () {
      final s = emptyPosState();
      final now = DateTime.utc(2026, 11, 30, 20);
      final p = PlatformStatement.parse('$compactHeader'
          '2026-11-20,12:30,test-1,20000,11731,delivered,waiting_fee\n'
          '2026-11-20,13:30,test-2,7000,,cancelled,preventable_cancel\n'
          '2026-11-21,14:30,test-3,13000,8023,delivered,', source: ys, now: now);
      expect(p.grossCents, 33000);
      expect(p.netCents, 19754);
      p.apply(s, expectedSnapshot: p.snapshot(s), now: now);
      expect(daySales(s, '2026-11-20').onlineGrossCents, 20000);
      final before = p.snapshot(s);
      expect(p.unchangedDays(s), 2);
      expect(p.existingDays(s), 0);
      p.apply(s, expectedSnapshot: before, now: now.add(const Duration(minutes: 1)));
      expect(p.snapshot(s), before);
      expect(daySales(s, '2026-11-20').onlineGrossCents, 20000);

      final other = PlatformStatement.parse('${compactHeader}2026-11-20,12:30,test-9,5000,4000,delivered,',
          source: ys, now: now);
      final stale = other.snapshot(s);
      saveManualDailyPlatformSale(s, source: ys, day: '2026-11-20', grossCents: 1,
          orderCount: 1, expectedUpdatedAt: manualDailyPlatformSale(s, ys, '2026-11-20')!['updatedAt'] as String,
          now: now.add(const Duration(minutes: 2)));
      expect(() => other.apply(s, expectedSnapshot: stale, replaceExisting: true, now: now),
          throwsFormatException);
    });

    test('same order id on a different day is refused', () {
      final s = emptyPosState();
      final now = DateTime.utc(2026, 11, 30, 20);
      final a = PlatformStatement.parse('${compactHeader}2026-11-20,12:30,dup,20000,12000,delivered,',
          source: ys, now: now);
      a.apply(s, expectedSnapshot: a.snapshot(s), now: now);
      final b = PlatformStatement.parse('${compactHeader}2026-11-21,12:30,dup,20000,12000,delivered,',
          source: ys, now: now);
      expect(() => b.apply(s, expectedSnapshot: b.snapshot(s), now: now), throwsFormatException);
      expect(manualDailyPlatformSale(s, ys, '2026-11-21'), isNull);
    });

    test('manual daily totals are replaced only with confirmation, history kept', () {
      final s = emptyPosState();
      final now = DateTime.utc(2026, 12, 7, 12);
      final lines = <String>['Sipariş No,Sipariş Durumu,Siparişin Alındığı Zaman,Ara Toplam,Tahmini Kazanç'];
      for (var i = 1; i <= 7; i++) {
        final day = '2026-12-0$i';
        saveManualDailyPlatformSale(s, source: ys, day: day, grossCents: 9000, now: now);
        lines.add('test-$i,Teslim Edildi,$day 11:00,"100,00","60,00"');
      }
      final p = PlatformStatement.parse(lines.join('\n'), source: ys, now: now);
      final before = p.snapshot(s);
      expect(p.existingDays(s), 7);
      expect(() => p.apply(s, expectedSnapshot: before, now: now), throwsFormatException);
      p.apply(s, expectedSnapshot: before, replaceExisting: true,
          now: now.add(const Duration(minutes: 1)));
      for (var i = 1; i <= 7; i++) {
        final day = '2026-12-0$i';
        expect(daySales(s, day).onlineGrossCents, 10000);
        expect(daySales(s, day).estimatedOnlineNetCents, 6000);
        expect(asMaps(manualDailyPlatformSale(s, ys, day)!['history']).single['grossCents'], 9000);
      }
    });

    test('Migros without a net column uses the configured rate', () {
      final s = emptyPosState();
      addFee(s, migros, '2026-01-01', 20);
      final now = DateTime.utc(2026, 12, 18, 12);
      final p = PlatformStatement.parse(
          'Sipariş No;Sipariş Tarihi;Sipariş Durumu;Toplam Tutar\n'
          'MG-1;10.12.2026 12:00;Teslim Edildi;100,00\n'
          'MG-2;10.12.2026 13:00;İptal;50,00\n', source: migros, now: now);
      p.apply(s, expectedSnapshot: p.snapshot(s), now: now);
      final row = manualDailyPlatformSale(s, migros, '2026-12-10')!;
      expect(row.containsKey('reportedNetCents'), isFalse);
      expect(row['orderCount'], 1);
      final sale = daySales(s, '2026-12-10');
      expect(sale.channelCents[migros], 10000);
      expect(sale.estimatedOnlineNetCents, 8000);
    });

    test('excluding one order recomputes totals and keeps audit', () {
      final s = emptyPosState();
      final now = DateTime.utc(2026, 12, 7);
      final p = PlatformStatement.parse('$compactHeader'
          '2026-12-01,12:00,test-a,10000,6000,delivered,\n'
          '2026-12-01,13:00,test-b,12000,7000,delivered,', source: ys, now: now);
      p.apply(s, expectedSnapshot: p.snapshot(s), now: now);
      final stamp = manualDailyPlatformSale(s, ys, '2026-12-01')!['updatedAt'] as String;
      excludeImportedPlatformOrder(s, source: ys, day: '2026-12-01', id: 'test-a',
          expectedUpdatedAt: stamp, now: now.add(const Duration(minutes: 1)));
      expect(daySales(s, '2026-12-01').onlineGrossCents, 12000);
      expect(daySales(s, '2026-12-01').estimatedOnlineNetCents, 7000);
      final after = manualDailyPlatformSale(s, ys, '2026-12-01')!;
      expect(asMaps(asMaps(after['history']).single['importedOrders']).length, 2);
      expect(() => excludeImportedPlatformOrder(s, source: ys, day: '2026-12-01', id: 'test-b',
          expectedUpdatedAt: stamp, now: now), throwsFormatException);
    });

    test('Raporlar period totals use imported days instead of API orders', () {
      final s = emptyPosState();
      final now = DateTime.utc(2026, 12, 7);
      final p = PlatformStatement.parse('$compactHeader'
          '2026-12-01,12:00,r-a,10000,6000,delivered,\n'
          '2026-12-02,12:00,r-b,30000,21000,delivered,\n'
          '2026-12-02,13:00,r-c,5000,,cancelled,', source: ys, now: now);
      p.apply(s, expectedSnapshot: p.snapshot(s), now: now);
      // A POS-side Yemeksepeti order on an imported day must not add up.
      (s['orders'] as List).add({
        'id': 'pos-1', 'source': ys, 'status': 'Delivered',
        'createdAt': '2026-12-02T10:00:00.000Z', 'batches': [
          {'lines': [{'name': 'X', 'price': 99, 'qty': 1}]},
        ],
      });
      final range = deliveryNetEstimates(s, (st) => wholeDays('2026-12-01', '2026-12-07', st),
          source: ys, withDailyDeclarations: true).single;
      expect(range.grossCents, 40000);
      expect(range.orderCount, 2);
      expect(range.estimatedNetCents, 27000);
      final oneDay = deliveryNetEstimates(s, (st) => wholeDays('2026-12-01', '2026-12-01', st),
          source: ys, withDailyDeclarations: true).single;
      expect(oneDay.grossCents, 10000);
      final without = deliveryNetEstimates(s, (st) => wholeDays('2026-12-01', '2026-12-07', st),
          source: ys).single;
      expect(without.grossCents, 9900, reason: 'old callers unchanged');
    });

    test('imported facts are registered; only commercial facts reach the cloud', () {
      final s = emptyPosState();
      final now = DateTime.utc(2026, 12, 7);
      final p = PlatformStatement.parse(
          'Sipariş No,Sipariş Durumu,Siparişin Alındığı Zaman,Ara Toplam,Tahmini Kazanç,Sipariş ürünleri,Ödeme Türü,Komisyon\n'
          'test-item,Teslim Edildi,2026-12-06 12:00,"100,00","60,00","2 Synthetic Wrap",Online,"20,00"',
          source: ys, now: now);
      p.apply(s, expectedSnapshot: p.snapshot(s), now: now);
      expect(unregisteredFieldPaths(s), isEmpty);
      // Owner 2026-12-21: the day reaches Supabase, without products,
      // payment type, notes or edit history.
      final cloud = jsonEncode(projectForCloud(s)['manualDailyPlatformSales']);
      expect(cloud, contains('test-item'));
      for (final local in ['Synthetic Wrap', 'Online', 'reportDetails', 'history', 'note']) {
        expect(cloud, isNot(contains(local)));
      }
    });
  });

  group('screens', () {
    testWidgets('Geçmiş shows all orders with brüt, kesinti and net per month', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final s = emptyPosState();
      addFee(s, migros, '2026-11-01', 30);
      final now = DateTime.utc(2026, 12, 21, 12);
      final p = PlatformStatement.parseMigrosText(
          'Sipariş No:\n900001\n21.12.2026, 12:00\nRestoran:Demo\n1 x Demo\nTutar:100,00 TL\n'
          'Sipariş No:\n900002\n29.11.2026, 16:40\nRestoran:Demo\n1 x Demo\nTutar:200,00 TL',
          now: now);
      p.apply(s, expectedSnapshot: p.snapshot(s), now: now);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
        child: ImportedStatementArchive(source: migros, state: s,
          businessDay: '2026-12-21', history: true)))));
      expect(find.text('900001'), findsOneWidget);
      expect(find.text('900002'), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const ValueKey('archive-deduction-Migros Yemek'))).data,
          contains(formatTry(9000)));
      expect(tester.widget<Text>(find.byKey(const ValueKey('archive-net-Migros Yemek'))).data,
          'Net ≈ ${formatTry(21000)}');
      expect(find.byKey(const ValueKey('archive-month-Migros Yemek-2026-11')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('archive filters and opens read-only detail', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final s = emptyPosState();
      final now = DateTime.utc(2026, 12, 7);
      final p = PlatformStatement.parse(
          'Sipariş No;Sipariş Tarihi;Sipariş Durumu;Toplam Tutar;Hakediş;Ürünler\n'
          'past-1;06.12.2026 12:00;Teslim Edildi;100,00;70,00;1 Synthetic Falafel\n'
          'past-2;06.12.2026 13:00;İptal Edildi;120,00;;1 Synthetic Ayran\n'
          'today-1;07.12.2026 13:00;Teslim Edildi;120,00;90,00;\n', source: migros, now: now);
      p.apply(s, expectedSnapshot: p.snapshot(s), now: now);
      Future<void> show(bool history, {String status = '', String query = ''}) =>
          tester.pumpWidget(MaterialApp(home: Scaffold(body: ImportedStatementArchive(
              source: migros, state: s, businessDay: '2026-12-07', history: history,
              status: status, query: query, onEdit: (_) => true))));
      await show(false);
      expect(find.text('today-1'), findsOneWidget);
      expect(find.text('past-1'), findsNothing);
      expect(find.byKey(const ValueKey('statement-import-Migros Yemek')), findsOneWidget);
      expect(find.byKey(const ValueKey('archive-exclude-today-1')), findsNothing);
      await show(true);
      expect(find.text('past-1'), findsOneWidget);
      expect(find.text('past-2'), findsOneWidget);
      await show(true, status: 'Cancelled');
      expect(find.text('past-1'), findsNothing);
      await show(true, query: 'falafel');
      expect(find.text('past-1'), findsOneWidget);
      expect(find.text('past-2'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('archive-detail-past-1')));
      await tester.pumpAndSettle();
      expect(find.text('Migros Yemek · Sipariş Detayı'), findsOneWidget);
      expect(tester.widget<SelectableText>(find.byKey(const ValueKey('imported-order-products'))).data,
          '1 Synthetic Falafel');
      expect(tester.takeException(), isNull);
    });

    testWidgets('import dialog previews, needs confirmation, then imports', (tester) async {
      final s = emptyPosState();
      final day = istanbulToday();
      final csv = 'Sipariş No,Sipariş Durumu,Siparişin Alındığı Zaman,Ara Toplam,Tahmini Kazanç\n'
          'w-1,Teslim Edildi,$day 00:05,"200,00","150,00"\n';
      var edits = 0;
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
        builder: (context) => PlatformStatementImportDialog(source: ys, state: s,
          pickFile: () async => csv,
          onEdit: (change) { change(s); edits++; return true; }),
      ))));
      final apply = find.byKey(const ValueKey('statement-apply'));
      expect(tester.widget<FilledButton>(apply).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('statement-pick')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Platform neti: ${formatTry(15000)}'), findsOneWidget);
      expect(tester.widget<FilledButton>(apply).onPressed, isNull);
      expect(find.byKey(const ValueKey('statement-today')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('statement-complete')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('statement-complete')));
      await tester.pump();
      await tester.tap(apply);
      await tester.pumpAndSettle();
      expect(edits, 1);
      expect(manualDailyPlatformSale(s, ys, day)!['reportedNetCents'], 15000);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Migros dialog reads pasted panel text', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: PlatformStatementImportDialog(
        source: migros, state: emptyPosState(), onEdit: (_) => true))));
      await tester.enterText(find.byKey(const ValueKey('statement-paste')),
          'Sipariş No:\n900001\n01.12.2026, 12:00\nRestoran:Demo\n1 x Demo\nTutar:100,00 TL');
      await tester.ensureVisible(find.byKey(const ValueKey('statement-paste-read')));
      await tester.tap(find.byKey(const ValueKey('statement-paste-read')));
      await tester.pumpAndSettle();
      expect(find.textContaining('1 teslim'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('import dialog shows a readable error', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: PlatformStatementImportDialog(
        source: migros, state: emptyPosState(), pickFile: () async => 'a;b\n1;2',
        onEdit: (_) => true))));
      await tester.tap(find.byKey(const ValueKey('statement-pick')));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const ValueKey('statement-error'))).data,
          contains('Sipariş No'));
    });
  });
}

String istanbulToday() => DateTime.now().toUtc().add(const Duration(hours: 3))
    .toIso8601String().substring(0, 10);
