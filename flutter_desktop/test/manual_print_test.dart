// Owner decision 2026-11-29: nothing prints on its own. Order slips print only
// after Fiş Yazdır (requestKitchenPrint); Trendyol tickets are queued by the
// owner's own Kabul Et click and are covered in tgo_kitchen_print_test.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/operations.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/receipt_printer.dart';

Json line() => {'productId': 1, 'name': 'Ayran', 'price': 35, 'qty': 1, 'removed': <String>[], 'note': ''};

Json base() => {
      ...emptyPosState(),
      'localMenu': [{'id': 1, 'name': 'Ayran', 'category': 'drink', 'price': 35}],
      'settings': {'autoPrint': true, 'printerName': 'fake'},
    };

void main() {
  late Directory dir;
  late PosStore store;
  late List<String> sent;
  late ReceiptPrinter printer;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('nohut-manual-print');
    store = PosStore(databaseFile: '${dir.path}/db');
    sent = [];
    printer = ReceiptPrinter(store, transport: (t, n) async => sent.add(t));
  });
  tearDown(() {
    printer.dispose();
    store.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<void> pump() async {
    for (var i = 0; i < 4; i++) {
      await printer.pump();
    }
  }

  test('a new order, an addition and a cancellation never print by themselves', () async {
    final s = base();
    final o = newLocalOrder(state: s, source: 'Masa', table: 1, productLines: [line()]);
    expect(store.replace(s, store.read().revision).ok, isTrue);
    await pump();
    expect(sent, isEmpty);
    final jobs = (store.read().data['printJobs'] as List).cast<Map>();
    expect(jobs.single['state'], 'Yazdırılmadı');
    expect(jobs.single['manualAt'], isNull);
    final s2 = copyJson(store.read().data);
    cancelLocalOrder(s2, o['id'] as int, 'Vazgeçti');
    store.replace(s2, store.read().revision);
    await pump();
    expect(sent, isEmpty, reason: 'not even the cancellation notice');
  });

  test('Fiş Yazdır prints exactly once; a second request while waiting is ignored', () async {
    final s = base();
    newLocalOrder(state: s, source: 'Gel-Al', productLines: [line()]);
    store.replace(s, store.read().revision);
    final next = copyJson(store.read().data);
    final job = (next['printJobs'] as List).cast<Map>().single;
    expect(requestKitchenPrint(next, job, by: 'Kasa'), isTrue);
    expect(requestKitchenPrint(next, job, by: 'Kasa'), isFalse, reason: 'already waiting');
    store.replace(next, store.read().revision);
    await pump();
    expect(sent, hasLength(1));
    await pump();
    expect(sent, hasLength(1), reason: 'no reprint after the job was sent');
    expect((store.read().data['printJobs'] as List).cast<Map>().single['requestedBy'], 'Kasa');
  });

  test('a job that was waiting from the automatic era is not printed after upgrade', () async {
    final s = base();
    newLocalOrder(state: s, source: 'Masa', table: 2, productLines: [line()]);
    // What the old app left behind: a waiting job with no manual request.
    (s['printJobs'] as List).cast<Map>().single['state'] = 'Bekliyor';
    store.replace(s, store.read().revision);
    await pump();
    expect(sent, isEmpty, reason: 'only manualAt or a Hesap Özeti prints');
  });
}
