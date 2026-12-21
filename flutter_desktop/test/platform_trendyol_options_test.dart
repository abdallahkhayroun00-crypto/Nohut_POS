// Trendyol GO full options on Windows: menu read-back, product / category
// switches, weekly hours and the kept İşlem Geçmişi. Synthetic data and fake
// transports only; no network, no credentials.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_core/platform_status.dart';
import 'package:nohut_falafel_desktop/platform_api.dart';
import 'package:nohut_falafel_desktop/platform_management.dart';
import 'package:nohut_falafel_desktop/tgo_review_api.dart';
import 'package:nohut_falafel_desktop/trendyol_admin.dart';
import 'package:nohut_falafel_desktop/trendyol_go_readonly.dart';

const creds = TgoCredentials('10', 'k', 's', 'a@b.c');

class Menu {
  String status = 'OPEN';
  bool applyWrites = true;
  List<Map<String, String>> hours = [
    {'dayOfWeek': 'MONDAY', 'openingTime': '11:00:00', 'closingTime': '23:00:00'},
  ];
  final products = {
    '501': {'id': 501, 'name': 'Sentetik Dürüm', 'status': 'ACTIVE', 'sellingPrice': 145.0},
    '502': {'id': 502, 'name': 'Sentetik Tabak', 'status': 'PASSIVE', 'sellingPrice': 210.5},
    '503': {'id': 503, 'name': 'Sentetik İçecek', 'status': 'ACTIVE', 'sellingPrice': 40},
  };
  final sections = {
    '71': {'id': 71, 'name': 'Dürümler', 'status': 'ACTIVE', 'products': [{'id': 501}]},
    '72': {'id': 72, 'name': 'Tabaklar', 'status': 'ACTIVE', 'products': [502]},
  };
  final writes = <(String, Object?)>[];

  TgoReviewApi api() => TgoReviewApi('10', (uri) async {
    if (uri.path.endsWith('/products')) {
      return (status: 200, body: jsonEncode({
        'sections': sections.values.toList(), 'products': products.values.toList()}));
    }
    return (status: 200, body: jsonEncode({'restaurants': [
      {'id': 100, 'name': 'Sentetik Mağaza', 'workingStatus': status, 'workingHours': hours},
    ], 'totalPages': 1}));
  });

  TgoMealAdmin admin() => TgoMealAdmin(creds, transport: (method, uri, body) async {
    writes.add((uri.path, body));
    final b = body as Map;
    if (applyWrites) {
      final segs = uri.pathSegments;
      if (uri.path.endsWith('/working-hours')) {
        hours = [for (final h in (b['workingHours'] as List).cast<Map>())
          {for (final e in h.entries) '${e.key}': '${e.value}'}];
      } else if (segs.contains('products')) {
        products[segs[segs.length - 2]]!['status'] = b['status'];
      } else if (segs.contains('sections')) {
        sections[segs[segs.length - 2]]!['status'] = b['status'];
      } else {
        status = '${b['status']}';
      }
    }
    return TgoResponse(200, <String, dynamic>{});
  });
}

LocalTrendyolPlatformControl control(Menu m, {File? file}) => LocalTrendyolPlatformControl(
  fallback: PendingPlatformControl(), api: m.api, admin: m.admin,
  auditFile: file == null ? null : () => file, now: () => DateTime.utc(2026, 12, 19, 9));

Future<PlatformCard> tgo(PlatformControl c) async =>
    (await c.load()).firstWhere((x) => x.provider == 'trendyol_go');

void main() {
  test('parser groups products by section and keeps uncategorised ones', () {
    final menu = PlatformCatalog.parseTrendyol({
      'sections': [{'id': 1, 'name': 'A', 'status': 'PASSIVE', 'products': [{'id': 9}]}],
      'products': [{'id': 9, 'name': 'X', 'status': 'ACTIVE', 'sellingPrice': 12.5},
        {'id': 8, 'name': 'Y', 'status': 'PASSIVE'}],
    }, readAt: DateTime.utc(2026))!;
    expect(menu.sections.map((s) => s.name), ['A', 'Kategorisiz']);
    expect(menu.sections.first.active, isFalse);
    expect(menu.product('9')!.priceCents, 1250);
    expect(menu.activeProducts, 1);
    expect(menu.sectionCount, 1);
    expect(PlatformCatalog.parseTrendyol({'unexpected': true}, readAt: DateTime.utc(2026)), isNull);
    final round = PlatformCatalog.fromJson(jsonDecode(jsonEncode(menu.toJson())))!;
    expect(round.product('8')!.active, isFalse);
  });

  test('refresh reads working hours; menu is read only on request', () async {
    final m = Menu();
    final c = control(m);
    await c.refresh('trendyol_go');
    var card = await tgo(c);
    expect(card.workingHours.single.opening, '11:00');
    expect(card.menu, isNull);
    expect(card.catalogBlockedReason(granted: true), isNotNull);
    await c.refreshMenu('trendyol_go');
    card = await tgo(c);
    expect(card.menu!.productCount, 3);
    expect(card.catalogBlockedReason(granted: true), isNull);
    expect(m.writes, isEmpty);
  });

  test('product switch: one PUT with the documented body, verified, recorded', () async {
    final m = Menu();
    final c = control(m);
    await c.refresh('trendyol_go');
    await c.refreshMenu('trendyol_go');
    await c.setProductActive('trendyol_go', '501', false, expected: true);
    expect(m.writes.single.$1, '/integrator/product/meal/suppliers/10/stores/100/products/501/status');
    expect(m.writes.single.$2, {'status': 'PASSIVE'});
    final card = await tgo(c);
    expect(card.menu!.product('501')!.active, isFalse);
    expect(card.audit.first.action, 'product_status');
    expect(card.audit.first.outcome, 'confirmed');
    expect(platformAuditText(card.audit.first), contains('Sentetik Dürüm'));
  });

  test('drift refuses without writing', () async {
    final m = Menu();
    final c = control(m);
    await c.refresh('trendyol_go');
    await c.refreshMenu('trendyol_go');
    m.products['501']!['status'] = 'PASSIVE';
    await expectLater(c.setProductActive('trendyol_go', '501', false, expected: true),
        throwsA(isA<PlatformUnavailable>()));
    await expectLater(c.setSectionActive('trendyol_go', '72', false, expected: false),
        throwsA(isA<PlatformUnavailable>()));
    expect(m.writes, isEmpty);
  });

  test('section switch and unconfirmed readback', () async {
    final m = Menu()..applyWrites = false;
    final c = control(m);
    await c.refresh('trendyol_go');
    await c.refreshMenu('trendyol_go');
    await expectLater(c.setSectionActive('trendyol_go', '72', false, expected: true),
        throwsA(isA<PlatformUnavailable>()));
    expect(m.writes.single.$1, '/integrator/product/meal/suppliers/10/stores/100/sections/72/status');
    expect((await tgo(c)).audit.first.outcome, 'unconfirmed');
  });

  test('working hours: validated, sent with seconds, verified by read-back', () async {
    final m = Menu();
    final c = control(m);
    await c.refresh('trendyol_go');
    await expectLater(c.setWorkingHours('trendyol_go', const []), throwsA(isA<PlatformUnavailable>()));
    await expectLater(c.setWorkingHours('trendyol_go', const [PlatformHours('MONDAY', '10:00', '10:00')]),
        throwsA(isA<PlatformUnavailable>()));
    expect(m.writes, isEmpty);
    await c.setWorkingHours('trendyol_go', const [
      PlatformHours('MONDAY', '10:00', '22:00'), PlatformHours('FRIDAY', '12:00', '02:00')]);
    expect(m.writes.single.$1, '/integrator/store/meal/suppliers/10/stores/100/working-hours');
    expect((m.writes.single.$2 as Map)['workingHours'], [
      {'dayOfWeek': 'MONDAY', 'openingTime': '10:00:00', 'closingTime': '22:00:00'},
      {'dayOfWeek': 'FRIDAY', 'openingTime': '12:00:00', 'closingTime': '02:00:00'},
    ]);
    final card = await tgo(c);
    expect(card.workingHours.map((h) => '${h.dayOfWeek} ${h.opening}-${h.closing}'),
        ['MONDAY 10:00-22:00', 'FRIDAY 12:00-02:00']);
    expect(card.audit.first.outcome, 'confirmed');
  });

  test('history survives a restart through the audit file', () async {
    final dir = Directory.systemTemp.createTempSync('platform-audit');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/platform-audit.json');
    final m = Menu();
    final c = control(m, file: file);
    await c.refresh('trendyol_go');
    await c.setStoreStatus('trendyol_go', PlatformWorking.closed, expected: PlatformWorking.open);
    final again = control(m, file: file);
    final card = await tgo(again);
    expect(card.audit.single.action, 'store_status');
    expect(card.audit.single.newStatus, 'CLOSED');
  });

  test('LAN/phone commands: confirmed only, forbidden without grant', () async {
    final m = Menu();
    final c = control(m);
    await c.refresh('trendyol_go');
    await c.refreshMenu('trendyol_go');
    expect((await platformCommand(c, {'provider': 'trendyol_go', 'action': 'product', 'id': '501',
      'active': false, 'expected': true, 'confirmed': true}, canToggle: false))['error'], 'forbidden');
    await expectLater(platformCommand(c, {'provider': 'trendyol_go', 'action': 'product', 'id': '501',
      'active': false, 'expected': true}, canToggle: true), throwsA(isA<FormatException>()));
    expect((await platformCommand(c, {'provider': 'trendyol_go', 'action': 'product', 'id': '501',
      'active': false, 'expected': true, 'confirmed': true}, canToggle: true))['ok'], isTrue);
    expect((await platformCommand(c, {'provider': 'trendyol_go', 'action': 'hours', 'confirmed': true,
      'hours': [{'dayOfWeek': 'TUESDAY', 'openingTime': '11:00', 'closingTime': '23:00'}]}, canToggle: true))['ok'], isTrue);
    final view = await platformsView(c, canToggle: true);
    final card = PlatformCard.fromJson((view['cards'] as List).first as Map);
    expect(card.menu!.product('501')!.active, isFalse);
    expect(card.workingHours.single.dayOfWeek, 'TUESDAY');
    expect(m.writes, hasLength(2));
  });
}
