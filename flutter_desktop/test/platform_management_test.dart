// Platform Yönetimi: one read model and one enable rule for the standalone
// page and the Ana Sayfa quick widget; honest states; confirm before the
// single command; renders when NOHUT_RENDER_DIR is set. No provider calls.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_core/platform_status.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/platform_management.dart';
import 'package:nohut_falafel_desktop/platform_management_ui.dart';

final now = DateTime.utc(2026, 11, 28, 9);

class FakeControl extends PlatformControl {
  FakeControl(this.cards);
  List<PlatformCard> cards;
  final refreshes = <String>[];
  final commands = <(String, PlatformWorking, PlatformWorking)>[];
  @override
  Future<List<PlatformCard>> load() async => cards;
  @override
  Future<void> refresh(String provider) async { refreshes.add(provider); }
  @override
  Future<void> setStoreStatus(String provider, PlatformWorking target, {required PlatformWorking expected}) async {
    commands.add((provider, target, expected));
    cards = [for (final c in cards) c.provider == provider
        ? PlatformCard(provider: provider, connection: c.connection, working: c.working,
            lastVerifiedAt: c.lastVerifiedAt, canToggleStore: true,
            pending: PlatformPending('r1', target, 'pending'))
        : c];
  }
  final productCalls = <(String, bool, bool)>[];
  @override
  Future<void> setProductActive(String provider, String productId, bool active, {required bool expected}) async {
    productCalls.add((productId, active, expected));
  }
  @override
  Future<void> refreshMenu(String provider) async {}
}

PlatformCard tgoFull() => PlatformCard.fromJson({
  'provider': 'trendyol_go', 'connectionState': 'connected', 'workingStatus': 'OPEN',
  'verifiedStoreId': '316490', 'verifiedStoreName': 'Nohut Falafel (sentetik)',
  'lastVerifiedAt': now.subtract(const Duration(minutes: 1)).toIso8601String(),
  'workingHours': [
    for (final d in ['MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY'])
      {'dayOfWeek': d, 'openingTime': '11:00', 'closingTime': d == 'FRIDAY' || d == 'SATURDAY' ? '02:00' : '23:30'},
  ],
  'capabilities': {'toggleStore': true, 'editHours': true, 'toggleCatalog': true},
  'menu': {'readAt': now.toIso8601String(), 'sections': [
    {'id': '71', 'name': 'Dürümler', 'active': true, 'products': [
      {'id': '501', 'name': 'Falafel Dürüm', 'active': true, 'priceCents': 14500},
      {'id': '502', 'name': 'Vegan Dürüm', 'active': true, 'priceCents': 14500},
      {'id': '503', 'name': 'Nohut Özel Dürüm', 'active': false, 'priceCents': 19000},
    ]},
    {'id': '72', 'name': 'Porsiyonlar', 'active': true, 'products': [
      {'id': '511', 'name': 'Falafel Porsiyon', 'active': true, 'priceCents': 21000},
      {'id': '512', 'name': 'Vegan Özel Tabağı', 'active': true, 'priceCents': 32500},
    ]},
    {'id': '73', 'name': 'İçecekler', 'active': false, 'products': [
      {'id': '521', 'name': 'Ayran', 'active': true, 'priceCents': 4000},
    ]},
  ]},
  'auditHistory': [
    {'at': '2026-11-28T08:40:00Z', 'actor': 'Windows POS', 'action': 'product_status', 'oldStatus': 'ACTIVE',
      'newStatus': 'PASSIVE', 'outcome': 'confirmed', 'subject': 'Nohut Özel Dürüm'},
    {'at': '2026-11-28T08:10:00Z', 'actor': 'Windows POS', 'action': 'working_hours', 'outcome': 'confirmed'},
    {'at': '2026-11-27T21:05:00Z', 'actor': 'Windows POS', 'action': 'store_status', 'oldStatus': 'CLOSED',
      'newStatus': 'OPEN', 'outcome': 'confirmed'},
  ],
});

PlatformCard tgoOpen({DateTime? verified, bool caps = true}) => PlatformCard.fromJson({
  'provider': 'trendyol_go', 'connectionState': 'connected', 'workingStatus': 'OPEN',
  'verifiedStoreId': '456', 'verifiedStoreName': 'Nohut Falafel (sentetik)',
  'lastVerifiedAt': (verified ?? now.subtract(const Duration(minutes: 2))).toIso8601String(),
  'workingHours': [{'dayOfWeek': 'MONDAY', 'openingTime': '11:00', 'closingTime': '23:00'}],
  'capabilities': {'toggleStore': caps},
  'auditHistory': [{'at': '27.11 21:05', 'actor': 'Yönetici', 'action': 'store_status',
    'oldStatus': 'CLOSED', 'newStatus': 'OPEN', 'outcome': 'confirmed'}],
});

final boundary = GlobalKey();

Future<void> mount(WidgetTester t, Widget child, {Size size = const Size(1200, 900)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  if (Platform.environment['NOHUT_RENDER_DIR'] != null) {
    await t.runAsync(() async {
      final body = FontLoader(NohutBrand.bodyFont)
        ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
        ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
      final heading = FontLoader(NohutBrand.headingFont)
        ..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
      final icons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await Future.wait([body.load(), heading.load(), icons.load()]);
    });
  }
  await t.pumpWidget(MaterialApp(debugShowCheckedModeBanner: false, theme: NohutBrand.theme(),
    home: RepaintBoundary(key: boundary, child: Scaffold(body: SingleChildScrollView(
      padding: const EdgeInsets.all(24), child: child)))));
  await t.pumpAndSettle();
}

Future<void> shot(WidgetTester t, String name) async {
  final dir = Platform.environment['NOHUT_RENDER_DIR'];
  if (dir == null) return;
  await t.runAsync(() async {
    final image = await (boundary.currentContext!.findRenderObject() as RenderRepaintBoundary).toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  group('read model', () {
    test('labels and the single enable rule', () {
      final open = tgoOpen();
      expect(open.statusLabel(now), 'Açık');
      expect(open.toggleTarget, PlatformWorking.closed);
      expect(open.toggleBlockedReason(now, granted: true), isNull);
      expect(open.toggleBlockedReason(now, granted: false), contains('yetki'));

      final stale = tgoOpen(verified: now.subtract(const Duration(minutes: 30)));
      expect(stale.statusLabel(now), 'Bilinmiyor');
      expect(stale.toggleBlockedReason(now, granted: true), contains('Yenile'));

      expect(tgoOpen(caps: false).toggleBlockedReason(now, granted: true), isNotNull);

      final pending = PlatformCard.fromJson({'provider': 'trendyol_go', 'connectionState': 'connected',
        'workingStatus': 'OPEN', 'lastVerifiedAt': now.toIso8601String(), 'capabilities': {'toggleStore': true},
        'pendingMutation': {'requestId': 'x', 'targetStatus': 'CLOSED', 'outcome': 'unknown'}});
      expect(pending.statusLabel(now), 'Doğrulanıyor');
      expect(pending.toggleBlockedReason(now, granted: true), isNotNull);

      final odd = PlatformCard.fromJson({'provider': 'yemeksepeti', 'connectionState': 'weird',
        'workingStatus': 'BUSY'});
      expect(odd.statusLabel(now), 'Entegrasyon bekleniyor');
      expect(PlatformCard.completeSet([open]).map((c) => c.provider),
          ['trendyol_go', 'yemeksepeti', 'migros_yemek']);
    });

    test('Windows today: credentials alone never enable Aç/Kapat', () async {
      final cards = await PendingPlatformControl().load();
      expect(cards.map((c) => c.statusLabel(now)).toSet(), {'Entegrasyon bekleniyor'});
      expect(cards.every((c) => c.toggleBlockedReason(now, granted: true) != null), isTrue);
      await expectLater(PendingPlatformControl().setStoreStatus('trendyol_go', PlatformWorking.closed,
          expected: PlatformWorking.open), throwsA(isA<PlatformUnavailable>()));
    });
  });

  testWidgets('page: confirm then one command; page and quick widget agree', (t) async {
    final control = FakeControl([tgoOpen()]);
    await mount(t, PlatformManagementPage(control: control, now: () => now));
    expect(find.byKey(const ValueKey('platform-card-migros_yemek')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('platform-status-yemeksepeti')),
        matching: find.text('Entegrasyon bekleniyor')), findsOneWidget);
    await shot(t, 'platform-page-wide');

    await t.tap(find.byKey(const ValueKey('platform-toggle-trendyol_go')));
    await t.pumpAndSettle();
    expect(find.textContaining('iptal edilmez'), findsOneWidget);
    await t.tap(find.text('Vazgeç').last);
    await t.pumpAndSettle();
    expect(control.commands, isEmpty, reason: 'cancelled confirmation sends nothing');

    await t.tap(find.byKey(const ValueKey('platform-toggle-trendyol_go')));
    await t.pumpAndSettle();
    await t.tap(find.text('Evet, kapat'));
    await t.pumpAndSettle();
    expect(control.commands, [('trendyol_go', PlatformWorking.closed, PlatformWorking.open)]);
    expect(find.descendant(of: find.byKey(const ValueKey('platform-status-trendyol_go')),
        matching: find.text('İşleniyor')), findsOneWidget);
    final again = t.widget<FilledButton>(find.byKey(const ValueKey('platform-toggle-trendyol_go')));
    expect(again.onPressed, isNull, reason: 'no second command while pending');

    var opened = false;
    await mount(t, SizedBox(width: 420, child: PlatformQuickPanel(control: control,
        onOpenPage: () => opened = true, now: () => now)), size: const Size(470, 330));
    expect(find.text('İşleniyor'), findsOneWidget);
    expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('platform-quick-toggle-trendyol_go'))).onPressed, isNull);
    await shot(t, 'platform-quick-pending');
    await t.tap(find.byKey(const ValueKey('platform-quick-toggle-yemeksepeti')));
    expect(opened, isTrue);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('status verified immediately and every minute, never sends a command', (t) async {
    final control = FakeControl([tgoOpen()]);
    await mount(t, PlatformManagementPage(control: control, now: () => now));
    expect(control.refreshes,['trendyol_go']);
    control.cards = [const PlatformCard(provider:'trendyol_go',
      connection:PlatformConnection.connected,working:PlatformWorking.closed,
      canToggleStore:true)];
    await t.pump(const Duration(minutes:1));
    await t.pumpAndSettle();
    expect(control.refreshes,['trendyol_go','trendyol_go']);
    expect(find.descendant(of:find.byKey(const ValueKey('platform-status-trendyol_go')),
      matching:find.text('Bilinmiyor')),findsOneWidget);
    expect(control.commands,isEmpty);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes:2));
    expect(control.refreshes,hasLength(2),reason:'timer cancelled on dispose');
  });

  testWidgets('narrow page and Windows-today quick widget render honestly', (t) async {
    await mount(t, PlatformManagementPage(control: PendingPlatformControl(), now: () => now),
        size: const Size(520, 1600));
    for (final p in platformProviderOrder) {
      expect(t.widget<FilledButton>(find.byKey(ValueKey('platform-toggle-$p'))).onPressed, isNull);
    }
    await shot(t, 'platform-page-narrow-today');
    await mount(t, SizedBox(width: 420, child: PlatformQuickPanel(control: PendingPlatformControl(),
        onOpenPage: () {}, now: () => now)), size: const Size(470, 330));
    await shot(t, 'platform-quick-today');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('full Trendyol GO page: menu, hours, history; product switch confirms first', (t) async {
    final control = FakeControl([tgoFull()]);
    await mount(t, PlatformManagementPage(control: control, now: () => now), size: const Size(1560, 1500));
    expect(find.text('5 / 6'), findsOneWidget, reason: 'satıştaki ürün');
    expect(find.byKey(const ValueKey('platform-hours-MONDAY')), findsOneWidget);
    expect(find.textContaining('Nohut Özel Dürüm: satışa kapatıldı'), findsOneWidget);
    await t.tap(find.text('Dürümler'));
    await t.tap(find.text('Porsiyonlar'));
    await t.pumpAndSettle();
    await shot(t, 'platform-page-trendyol-full');
    await t.tap(find.byKey(const ValueKey('platform-product-501')));
    await t.pumpAndSettle();
    expect(find.textContaining('POS, QR menü'), findsOneWidget);
    await t.tap(find.text('Evet, kapat'));
    await t.pumpAndSettle();
    expect(control.productCalls, [('501', false, true)]);
    await t.tap(find.byKey(const ValueKey('platform-hours-edit')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('hours-on-SUNDAY')), findsOneWidget);
    await t.tap(find.text('Vazgeç'));
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
  });
}
