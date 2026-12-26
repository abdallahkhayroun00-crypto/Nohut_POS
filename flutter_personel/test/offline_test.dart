// Owner 2026-12-26: the APK opens and reads without internet, keeps Giriş /
// Çıkış and the like for later, and warns. Synthetic data only.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/app_main.dart';
import 'package:nohut_personel/cloud_link.dart';
import 'package:nohut_personel/cloud_work.dart' show cloudWork;
import 'package:nohut_personel/offline.dart';
import 'package:nohut_personel/offline_bar.dart';

import 'visual/render_harness.dart';
import 'walkthrough/synthetic_cloud.dart';

class _Role implements RoleStorage {
  _Role(this.role);
  String role;
  @override
  Future<String?> read() async => role;
  @override
  Future<void> write(String r) async => role = r;
}

class _Phone {
  final cloud = SyntheticCloud();
  final store = MemStore(), files = MemCopies();
  CloudLink open([String role = 'personel']) =>
      cloud.link(role, store: store, copies: OfflineCopies(files))..pollEvery = Duration.zero;

  /// Signed in and read once with internet, then closed and the line is cut.
  Future<void> used([String role = 'personel']) async {
    final link = open(role);
    await link.login('syn-$role', '47302');
    await fillCopies(link, role);
    await link.syncPresence();
    await link.copies!.flush();
    cloud.cut = true;
  }

  Future<CloudLink> restart([String role = 'personel']) async {
    final link = open(role);
    await link.restore();
    return link;
  }
}

/// The line is back; a question asked before that may still be failing.
Future<void> online(CloudLink link) async {
  for (var n = 0; n < 5 && !await link.reach(); n++) {}
  expect(link.offline.value, false);
}

Map<String, dynamic> _work(String day, String start, String end, [Map<String, dynamic>? old]) => {
  'requestId': 'r-$start-$end', 'action': 'work_save', 'date': day, 'start': start, 'end': end,
  if (old != null) ...{'id': old['id'], 'expectedUpdatedAt': '${old['updatedAt']}'}};

void main() {
  final today = istanbulToday();
  Future<List<Map<String, dynamic>>> rowsOf(CloudLink link) async => [
    for (final x in ((await cloudWork(link, 'GET', 'week')).$2['week'] as Map)['work'] as List) Map<String, dynamic>.from(x as Map)];
  Future<Map<String, dynamic>> own(CloudLink link) async => (await rowsOf(link)).singleWhere((x) => '${x['id']}'.startsWith('mw_'));

  test('opens without internet with the last data; orders and payments are refused, not "sent"', () async {
    final phone = _Phone();
    await phone.used();
    final link = await phone.restart();
    expect(await link.autoUnlock(), AutoUnlock.offline);
    expect(link.signedIn, false);
    expect(await link.openOffline(), true);
    expect(link.signedIn, true);
    expect(((await link.staffBootstrap())['state'] as Map)['orders'], hasLength(3));
    expect((await link.read('nohut_recipes_view', const {}))['recipes'], isNotEmpty);
    expect(link.offline.value, true);
    expect(link.copyAt.value, isNotNull);
    await expectLater(link.enqueue('record_payment', {'orderId': 41}), throwsA(isA<FormatException>().having((e) => e.message, 'text', noInternet)));
    expect(phone.cloud.commands, isEmpty);

    phone.cloud.cut = false;
    await online(link);
    expect(link.offline.value, false);
    expect(link.copyAt.value, isNull);
    expect(link.session.accessToken, isNotEmpty);
  });

  test('Giriş and Çıkış without internet go out once, as one Mesai, also after a restart', () async {
    final phone = _Phone();
    await phone.used();
    var link = await phone.restart();
    await link.openOffline();
    final (st, b) = await cloudWork(link, 'POST', 'write', body: _work(today, '00:01', ''));
    expect((st, b['held']), (200, true));
    expect((await own(link))['local'], true);

    link = await phone.restart(); // The app was closed in between.
    await link.openOffline();
    expect(link.outbox.waitingCount, 1);
    final open = await own(link);
    expect(open['open'], true);
    await cloudWork(link, 'POST', 'write', body: _work(today, '00:01', '00:02', open));
    await link.syncPresence(false);
    await link.post(OutItem.claim, 'claim', {'p_kind': 'masraf', 'p_day': today, 'p_amount': 5000, 'p_what': 'Limon', 'p_place': null}, '33333333-3333-4333-8333-333333333333');
    expect(((await link.read('nohut_staff_money_view', const {}))['claims'] as List).first, containsPair('local', true));
    expect(link.outbox.waitingCount, 2);
    expect(phone.cloud.commands, isEmpty);

    phone.cloud.cut = false;
    await online(link);
    await link.sendWaiting();
    final sent = phone.cloud.commands.single;
    expect(sent['p_payload'], {'action': 'work_save', 'date': today, 'start': '00:01', 'end': '00:02'});
    expect(open['id'], 'mw_${sent['p_request_id']}');
    expect(phone.cloud.claims.single['amountCents'], 5000);
    expect(phone.cloud.varim, false);
    expect(link.outbox.waitingCount, 0);
  });

  test('taking back an unsent Mesai leaves nothing to send', () async {
    final phone = _Phone();
    await phone.used();
    final link = await phone.restart();
    await link.openOffline();
    await cloudWork(link, 'POST', 'write', body: _work(today, '00:01', '00:02'));
    final row = await own(link);
    await cloudWork(link, 'POST', 'write', body: {'requestId': 'v', 'action': 'work_void', 'id': row['id'], 'expectedUpdatedAt': row['updatedAt'], 'reason': 'yanlış'});
    expect(link.outbox.items, isEmpty);
  });

  test('a lost answer: the same request again, and the correction takes the version of the server', () async {
    final phone = _Phone();
    await phone.used();
    phone.cloud..cut = false..posOff = true;
    final link = await phone.restart();
    await link.autoUnlock();
    phone.cloud.loseAnswer = true;
    final (_, b) = await cloudWork(link, 'POST', 'write', body: _work(today, '00:01', ''));
    expect(b['held'], true);
    expect(phone.cloud.commands, hasLength(1));
    phone.cloud.cut = true;
    await cloudWork(link, 'POST', 'write', body: _work(today, '00:01', '00:02', {'id': 'mw_${link.outbox.items.first.id}', 'updatedAt': 'x'}));
    phone.cloud.cut = false;
    await online(link);
    await link.sendWaiting();
    final sent = phone.cloud.commands;
    expect({sent[0]['p_request_id'], sent[1]['p_request_id']}, hasLength(1));
    expect(sent[1]['p_payload'], sent[0]['p_payload']);
    expect((sent[2]['p_payload'] as Map)['expectedUpdatedAt'], '2026-01-01T10:00:00.123456+00:00');
  });

  test('refused by Nohut POS after it was sent: it is shown', () async {
    final phone = _Phone();
    await phone.used();
    final link = await phone.restart();
    await link.openOffline();
    await cloudWork(link, 'POST', 'write', body: _work(today, '00:01', '00:02'));
    phone.cloud..cut = false..refuse = 'Bu saatlerde başka mesai var';
    await online(link);
    await link.sendWaiting();
    await link.syncPresence();
    await pumpEventQueue();
    expect(link.outbox.failed.single.message, 'Bu saatlerde başka mesai var');
  });

  test('the typed PIN is checked without internet; five wrong ones need the server', () async {
    final phone = _Phone();
    await phone.used();
    final link = await phone.restart();
    for (var n = 0; n < 5; n++) { await expectLater(link.openOffline('11111'), throwsFormatException); }
    expect(await link.openOffline('47302'), false);
  });

  test('Çıkış Yap takes the copies off the phone; unsent records wait for the same person', () async {
    final phone = _Phone();
    await phone.used();
    final link = await phone.restart();
    await link.openOffline();
    await cloudWork(link, 'POST', 'write', body: _work(today, '00:01', '00:02'));
    await link.logout();
    await pumpEventQueue();
    expect(phone.files.m, isEmpty);
    phone.cloud.cut = false;
    await link.login('syn-personel', '47302');
    await link.syncPresence();
    await link.sendWaiting();
    expect(phone.cloud.commands, hasLength(1));
  });

  test('a closed account: the copies go as soon as the server says so', () async {
    final phone = _Phone();
    await phone.used();
    final link = await phone.restart();
    await link.openOffline();
    phone.cloud..cut = false..closed = true;
    AutoUnlock? r;
    for (var n = 0; n < 5 && r != AutoUnlock.refused; n++) { r = await link.autoUnlock(); }
    expect(r, AutoUnlock.refused);
    expect(link.signedIn, false);
    expect(phone.files.m, isEmpty);
  });

  test('copies are files: whole, with their time, gone after clear', () async {
    final dir = await Directory.systemTemp.createTemp('nohut-copies');
    addTearDown(() async { if (await dir.exists()) await dir.delete(recursive: true); });
    final a = OfflineCopies(FileCopyStore(() async => dir));
    await a.save('deniz', 'nohut_recipes_view', {'p_permission_version': 1}, '{"recipes":["ş"]}');
    final b = OfflineCopies(FileCopyStore(() async => dir));
    final kept = await b.read('deniz', 'nohut_recipes_view', {'p_permission_version': 2});
    expect(kept!.$1['recipes'], ['ş']);
    expect(await b.read('baska', 'nohut_recipes_view', const {}), isNull);
    final later = OfflineCopies(FileCopyStore(() async => dir), clock: () => DateTime.now().add(const Duration(days: 31)));
    expect(await later.read('deniz', 'nohut_recipes_view', const {}), isNull);
    await b.clear();
    expect(dir.existsSync(), false);
  });

  for (final role in ['personel', 'yonetici']) {
    testWidgets('$role: the app opens without internet and warns', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      await t.runAsync(loadNohutFonts);
      t.view.physicalSize = const Size(412, 915) * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final phone = _Phone();
      await t.runAsync(() => phone.used(role));
      Future<void> settle([int n = 8]) async {
        for (var i = 0; i < n; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
          await t.pump(const Duration(milliseconds: 150));
        }
      }

      final link = phone.open(role);
      await t.pumpWidget(RepaintBoundary(key: shotKey, child: NohutCloudApp(storage: _Role(role), links: (_) => link)));
      await settle(12);
      expect(find.byKey(const ValueKey('offline-title')), findsOneWidget);
      if (role == 'personel') {
        // The news of this version.
        await t.tap(find.text('Tamam'));
        await settle(4);
        await t.tap(find.byKey(const ValueKey('duty-in')));
        await settle();
        await t.tap(find.byKey(const ValueKey('duty-now')));
        await settle(12);
        expect(find.text('Mesaidesiniz'), findsOneWidget);
        expect(find.byKey(const ValueKey('offline-waiting')), findsOneWidget);
        expect(find.textContaining('bu telefonda bekliyor'), findsWidgets);
        await t.tap(find.byKey(const ValueKey('offline-bar')));
        await settle(3);
      }
      await shot(t, 'offline-$role');
      phone.cloud.cut = false;
      await t.runAsync(() => online(link));
      await settle();
      expect(find.byKey(const ValueKey('offline-title')), findsNothing);
      if (role == 'personel') expect(phone.cloud.commands.single['p_action'], 'work_save');
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 10));
    });
  }
}
