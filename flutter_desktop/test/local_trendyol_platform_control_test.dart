// Windows-local Trendyol GO Aç/Kapat: read-back first, refuse on drift or on
// several restaurants, PUT only the documented status body, verify by
// reading back. Fake transports only; no network, no credentials.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_core/platform_status.dart';
import 'package:nohut_falafel_desktop/platform_management.dart';
import 'package:nohut_falafel_desktop/tgo_review_api.dart';
import 'package:nohut_falafel_desktop/trendyol_admin.dart';
import 'package:nohut_falafel_desktop/trendyol_go_readonly.dart';

const creds = TgoCredentials('10', 'k', 's', 'a@b.c');

class Fake {
  Fake(this.status, {this.stores = 1, this.applyPut = true, this.putCode = 200, this.getCode = 200});
  String status;
  int stores, putCode, getCode;
  bool applyPut;
  final puts = <(Uri, Object?)>[];
  int gets = 0;

  TgoReviewApi api() => TgoReviewApi('10', (uri) async {
    gets++;
    final list = [
      for (var i = 0; i < stores; i++)
        {'id': 100 + i, 'name': 'Sentetik $i', 'supplierId': 10, 'workingStatus': status},
    ];
    return (status: getCode, body: jsonEncode({'restaurants': list, 'totalPages': 1}));
  });

  TgoMealAdmin admin() => TgoMealAdmin(creds, transport: (method, uri, body) async {
    puts.add((uri, body));
    if (putCode == 200 && applyPut) status = '${(body as Map)['status']}';
    return TgoResponse(putCode, <String, dynamic>{});
  });
}

LocalTrendyolPlatformControl control(Fake f) => LocalTrendyolPlatformControl(
  fallback: PendingPlatformControl(),
  api: f.api,
  admin: f.admin,
  now: () => DateTime.utc(2026, 11, 28, 9),
);

Future<PlatformCard> tgo(PlatformControl c) async =>
    (await c.load()).firstWhere((x) => x.provider == 'trendyol_go');

void main() {
  test('load does not call the provider and asks for Yenile', () async {
    final f = Fake('OPEN');
    final c = control(f);
    final card = await tgo(c);
    expect(f.gets, 0);
    expect(card.working, PlatformWorking.unknown);
    expect(card.note, contains('Yenile'));
  });

  test('refresh shows the verified state and enables the toggle', () async {
    final f = Fake('OPEN');
    final c = control(f);
    await c.refresh('trendyol_go');
    final card = await tgo(c);
    expect(card.working, PlatformWorking.open);
    expect(card.verifiedStoreId, '100');
    expect(card.toggleBlockedReason(DateTime.utc(2026, 11, 28, 9, 1), granted: true), isNull);
    expect(f.puts, isEmpty);
  });

  test('close sends exactly PUT .../stores/100/status {CLOSED} and verifies by read-back', () async {
    final f = Fake('OPEN');
    final c = control(f);
    await c.refresh('trendyol_go');
    await c.setStoreStatus('trendyol_go', PlatformWorking.closed, expected: PlatformWorking.open);
    expect(f.puts, hasLength(1));
    expect(f.puts.single.$1.path, '/integrator/store/meal/suppliers/10/stores/100/status');
    expect(f.puts.single.$2, {'status': 'CLOSED'});
    final card = await tgo(c);
    expect(card.working, PlatformWorking.closed);
    expect(card.audit.single.outcome, 'confirmed');
    expect(card.audit.single.oldStatus, 'OPEN');
  });

  test('refuses when the live status drifted from what the operator saw', () async {
    final f = Fake('CLOSED');
    final c = control(f);
    await expectLater(
      c.setStoreStatus('trendyol_go', PlatformWorking.closed, expected: PlatformWorking.open),
      throwsA(isA<PlatformUnavailable>()));
    expect(f.puts, isEmpty);
  });

  test('refuses with several restaurants: no guessing which branch', () async {
    final f = Fake('OPEN', stores: 2);
    final c = control(f);
    await expectLater(
      c.setStoreStatus('trendyol_go', PlatformWorking.closed, expected: PlatformWorking.open),
      throwsA(isA<PlatformUnavailable>()));
    expect(f.puts, isEmpty);
    expect((await tgo(c)).note, contains('birden fazla'));
  });

  test('platform accepted but read-back differs: reported, not shown as done', () async {
    final f = Fake('OPEN', applyPut: false);
    final c = control(f);
    await c.refresh('trendyol_go');
    await expectLater(
      c.setStoreStatus('trendyol_go', PlatformWorking.closed, expected: PlatformWorking.open),
      throwsA(isA<PlatformUnavailable>()));
    final card = await tgo(c);
    expect(card.working, PlatformWorking.open);
    expect(card.audit.single.outcome, 'unconfirmed');
  });

  test('a rejected PUT is audited as failed and not retried', () async {
    final f = Fake('OPEN', putCode: 400);
    final c = control(f);
    await c.refresh('trendyol_go');
    await expectLater(
      c.setStoreStatus('trendyol_go', PlatformWorking.closed, expected: PlatformWorking.open),
      throwsA(isA<PlatformUnavailable>()));
    expect(f.puts, hasLength(1));
    expect((await tgo(c)).audit.single.outcome, 'failed');
  });

  test('failed read becomes unknown; automatic read recovers without write', () async {
    final f = Fake('OPEN');
    final c = control(f);
    await c.refresh('trendyol_go');
    f.getCode = 503;
    await expectLater(c.refresh('trendyol_go'), throwsA(isA<PlatformUnavailable>()));
    expect((await tgo(c)).working, PlatformWorking.unknown);
    f.getCode = 200;
    f.status = 'CLOSED';
    await c.refresh('trendyol_go');
    expect((await tgo(c)).working, PlatformWorking.closed);
    expect(f.puts,isEmpty);
  });

  test('without credentials the card stays on the honest fallback', () async {
    final c = LocalTrendyolPlatformControl(
      fallback: PendingPlatformControl(), api: () => null, admin: () => null);
    final card = await tgo(c);
    expect(card.canToggleStore, isFalse);
    await expectLater(
      c.setStoreStatus('trendyol_go', PlatformWorking.closed, expected: PlatformWorking.open),
      throwsA(isA<PlatformUnavailable>()));
  });

  test('other providers still refuse', () async {
    final c = control(Fake('OPEN'));
    await expectLater(
      c.setStoreStatus('yemeksepeti', PlatformWorking.closed, expected: PlatformWorking.open),
      throwsA(isA<PlatformUnavailable>()));
  });
}
