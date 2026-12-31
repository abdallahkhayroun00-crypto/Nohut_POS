// Hızlı Giriş / Çıkış + Varım (owner 2026-12-21). Synthetic cloud whose
// "Nohut POS" can be on or off; the real PersonelDashboard around the card.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/cloud_link.dart' show CloudConfig, CloudLink;
import 'package:nohut_personel/cloud_session.dart';
import 'package:nohut_personel/duty_card.dart';
import 'package:nohut_personel/personel_dashboard.dart';
import 'package:nohut_personel/phone_alerts.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/style.dart';

import 'render_harness.dart';

class _Mem implements SessionStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String key) async => m[key];
  @override
  Future<void> write(String key, String? value) async => value == null ? m.remove(key) : m[key] = value;
}

class FakePos {
  FakePos({this.management = false});
  final bool management;
  bool posOpen = true, varim = false;
  String? refuse;
  final sent = <Json>[];
  final subs = <Json>[];
  Json? open;
  final writes = <Json>[];
  final feed = <Json>[];

  /// What Nohut POS does with the waiting writes once it is on.
  void work() {
    for (final w in writes.where((w) => posOpen && w['state'] == 'pending')) {
      if (refuse != null) { w..['state'] = 'rejected'..['message'] = refuse; continue; }
      w['state'] = 'confirmed';
      final p = w['payload'] as Map;
      open = p['end'] == '' ? {'id': 'mw_${w['requestId']}', 'updatedAt': w['issuedAt'], 'source': 'manual', 'note': null,
        'breakMinutes': 0, 'voided': false, 'end': null, 'start': '${p['date']}T${p['start']}:00+03:00'} : null;
    }
  }

  http.Client get client => MockClient((r) async {
    final b = r.body.isEmpty ? <String, dynamic>{} : (jsonDecode(r.body) as Map).cast<String, dynamic>();
    http.Response j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200,
        headers: {'content-type': 'application/json; charset=utf-8'});
    switch (r.url.pathSegments.last) {
      case 'login':
        return j({'accessToken': 'jwt', 'session': {'status': 'ok', 'username': 'deniz',
          'role': management ? 'Yönetici' : 'Personel', 'is_owner': false, 'has_pin': true, 'grants': ['shifts.self'],
          'employee_id': 5, 'permission_version': 3}});
      case 'nohut_staff_presence':
        if (b['p_on'] is bool) varim = b['p_on'] as bool;
        work();
        return j({'status': 'ok', 'always': management, 'on': management || varim});
      case 'nohut_app_push_key':
        return j({'status': 'ok', 'key': 'PUBLIC'});
      case 'nohut_app_push_subscribe':
        subs.add(b);
        return j({'status': 'ok'});
      case 'nohut_workforce_own_week':
        final today = DateTime.now().toUtc().add(const Duration(hours: 3)).toIso8601String().substring(0, 10);
        final d = DateTime.parse('${today}T00:00:00Z');
        final monday = '${b['p_week_start'] ?? d.subtract(Duration(days: d.weekday - 1)).toIso8601String().substring(0, 10)}';
        return j({'status': 'ok', 'today': today, 'employee': {'id': 5, 'name': 'Deniz'},
          'week': {'weekStart': monday, 'plans': [], 'work': [if (b['p_week_start'] == null || monday == '${d.subtract(Duration(days: d.weekday - 1))}'.substring(0, 10)) ?open],
            'status': {'submission': 'Taslak', 'plannedMinutes': 2400}}});
      case 'nohut_enqueue_command':
        final p = b['p_payload'] is String ? jsonDecode(b['p_payload'] as String) as Map : b['p_payload'] as Map;
        sent.add({'action_type': b['p_action'], ...p});
        writes.add({'requestId': b['p_request_id'], 'state': 'pending', 'issuedAt': DateTime.now().toUtc().toIso8601String(), 'payload': p});
        return j({'status': 'accepted', 'request_id': b['p_request_id']});
      case 'nohut_work_writes':
        work();
        return j({'status': 'ok', 'items': writes});
      case 'nohut_command_status':
        work();
        final w = writes.firstWhere((x) => x['requestId'] == b['p_request_id']);
        return j({'request_id': w['requestId'], 'state': w['state'], if (w['message'] != null) 'result': {'message': w['message']}});
      case 'nohut_notifications_list':
        return j({'items': feed});
      case 'nohut_staff_state':
        return j({'status': 'ok', 'state': {}});
    }
    return j({'status': 'ok'});
  });

  Future<NohutApi> api() async {
    FlutterSecureStorage.setMockInitialValues({});
    final role = management ? 'yonetici' : 'personel';
    final link = CloudLink(client: role, store: _Mem(), http: client, config: CloudConfig(
        base: Uri.parse('https://nohut-$role.pages.dev'), supabase: Uri.parse('https://synthetic.supabase.co'),
        publishableKey: 'sb_publishable_${'x' * 24}'));
    final a = NohutApi(client: client);
    await a.enableCloud(role, link: link);
    await link.login('deniz', '47302');
    return a;
  }
}

Widget page(NohutApi api) => LangApp(debugShowCheckedModeBanner: false, theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme,
    home: Scaffold(appBar: AppBar(title: const Text('Ana Sayfa')), body: PersonelDashboard(api: api, name: 'Deniz', busyTables: 2,
        liveOrders: const SizedBox.shrink(), openOrders: 3, onTables: () {}, onNewOrder: () {}, onOrders: () {}, onWork: ([_ = 0, a]) {}, onLogin: () {})));

Finder k(String s) => find.byKey(ValueKey(s));
String note(WidgetTester t) => t.widget<Text>(k('duty-note')).data!;
/// The queue channel reads its reply as a stream: let real time pass too.
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await t.pump(const Duration(seconds: 1));
  }
}
Future<void> later(WidgetTester t, [int s = 4]) async {
  await t.pump(Duration(seconds: s));
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadNohutFonts);

  testWidgets('Giriş writes the time and turns Varım on; Çıkış ends both', (t) async {
    final pos = FakePos();
    final api = (await t.runAsync(pos.api))!;
    await renderScreen(t, 'duty-1-off', page(api));
    expect(find.text('Mesai başlamadı'), findsOneWidget);
    expect(t.widget<SwitchListTile>(k('duty-varim')).value, false);
    await t.tap(k('duty-in'));
    await t.pumpAndSettle();
    await t.tap(k('duty-now'));
    await settle(t);
    await later(t);
    expect(pos.sent.single['action_type'], 'work_save');
    expect(pos.sent.single['start'], matches(r'^\d\d:\d\d$'));
    expect(pos.sent.single['end'], '');
    expect(pos.varim, true);
    expect(find.text('Mesaidesiniz'), findsOneWidget);
    expect(k('duty-note'), findsNothing);

    pos.open!['start'] = DateTime.now().toUtc().subtract(const Duration(hours: 3, minutes: 12)).toIso8601String();
    await renderScreen(t, 'duty-2-on', page(api), brightness: Brightness.dark);
    await later(t, 31);
    expect(find.textContaining('3 sa 12 dk'), findsWidgets);
    await t.tap(k('duty-out'));
    await t.pumpAndSettle();
    await t.tap(k('duty-now'));
    await t.pumpAndSettle();
    expect(find.textContaining('· 3 sa 12 dk'), findsWidgets);
    await t.tap(k('duty-out-yes'));
    await settle(t);
    await later(t);
    expect(pos.sent.last, containsPair('id', 'mw_${pos.writes.first['requestId']}'));
    expect(pos.sent.last, containsPair('expectedUpdatedAt', pos.writes.first['issuedAt']));
    expect(pos.sent.last['end'], matches(r'^\d\d:\d\d$'));
    expect(pos.varim, false);
    expect(find.text('Mesai başlamadı'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Çıkış after Nohut POS was switched off is kept, not lost', (t) async {
    final pos = FakePos()..posOpen = false..varim = true;
    pos.open = {'id': 'mw_1', 'updatedAt': '2026-01-01T00:00:00Z', 'source': 'manual', 'voided': false, 'end': null, 'breakMinutes': 0,
      'start': DateTime.now().toUtc().subtract(const Duration(hours: 5)).toIso8601String()};
    final api = (await t.runAsync(pos.api))!;
    await renderScreen(t, 'duty-3-before', page(api));
    await t.tap(k('duty-out'));
    await t.pumpAndSettle();
    await t.tap(k('duty-now'));
    await t.pumpAndSettle();
    await t.tap(k('duty-out-yes'));
    await settle(t);
    expect(find.text('Mesai başlamadı'), findsOneWidget, reason: 'done for this person, POS or not');
    for (var i = 0; i < 12; i++) { await later(t); }
    expect(note(t), endsWith('Nohut POS kaydı bekleniyor; tekrar göndermeyin.'));
    await renderScreen(t, 'duty-4-waiting', page(api));
    expect(pos.sent, hasLength(1));
    pos.posOpen = true;
    await later(t, 31);
    await later(t, 31);
    expect(k('duty-note'), findsNothing);
    expect(find.text('Mesai başlamadı'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a refusal says why and changes nothing', (t) async {
    final pos = FakePos()..refuse = 'Bu saatlerde başka mesai kaydınız var.';
    final api = (await t.runAsync(pos.api))!;
    await renderScreen(t, 'duty-5-before', page(api));
    await t.tap(k('duty-in'));
    await t.pumpAndSettle();
    await t.tap(k('duty-now'));
    await settle(t);
    expect(note(t), contains('Bu saatlerde başka mesai'));
    expect(find.text('Mesai başlamadı'), findsOneWidget);
    await renderScreen(t, 'duty-5-refused', page(api), size: const Size(320, 640));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Yönetici has no Varım switch', (t) async {
    final api = (await t.runAsync(FakePos(management: true).api))!;
    await t.pumpWidget(LangApp(theme: NohutStyle.theme, home: Scaffold(body: DutyCard(api: api))));
    await settle(t);
    expect(k('duty-varim'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Browser notifications: asked again, checked, linked and tried (owner 2026-12-22)', (t) async {
    final pos = FakePos();
    final api = (await t.runAsync(pos.api))!;
    var state = 'default';
    final asked = <String>[];
    final web = WebAlerts(available: true, state: () => state, ios: () => true,
        ask: () async { asked.add('ask'); return state = 'granted'; },
        subscribe: (key) async { asked.add(key);
          return jsonEncode({'endpoint': 'https://web.push.apple.com/x', 'keys': {'p256dh': 'k', 'auth': 'a'}}); },
        test: (title, body) async => asked.add(title));
    Widget app() => LangApp(debugShowCheckedModeBanner: false, theme: NohutStyle.theme, home: WithPhoneAlerts(key: UniqueKey(), always: false, link: api.cloud!, web: web,
        child: Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [AlertSettings(key: UniqueKey(), link: api.cloud, web: web)]))));
    // Never answered: the bar and Ayarlar both ask.
    await renderScreen(t, 'web-alerts-1-ask', app(), size: const Size(390, 420));
    expect(find.text('Aç'), findsOneWidget);
    await t.tap(k('web-alerts-enable'));
    await settle(t);
    expect(asked, ['ask', 'PUBLIC']);
    expect(pos.subs.single, containsPair('p_endpoint', 'https://web.push.apple.com/x'));
    expect(find.text('Açık. Uygulama kapalıyken de gelir.'), findsOneWidget);
    await t.tap(k('alerts-test'));
    await settle(t);
    expect(asked.last, 'Deneme bildirimi');
    // Refused by mistake: iPhone never asks twice, so the way is shown.
    state = 'denied';
    await renderScreen(t, 'web-alerts-2-denied', app(), size: const Size(390, 520));
    expect(k('web-alerts-enable'), findsNothing);
    await t.tap(find.text('Nasıl?'));
    await settle(t);
    expect(find.byKey(const ValueKey('alerts-steps')), findsOneWidget);
    // Back from the phone settings: seen without a restart.
    state = 'granted';
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(t);
    expect(find.text('Nasıl?'), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  for (final (name, management, on, alerts) in [
    ('Personel at home', false, false, 0), ('Personel in Varım', false, true, 1), ('Yönetici', true, false, 1)]) {
    test('new order alert: $name', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final pos = FakePos(management: management)..varim = on;
      final c = PersonelController(await pos.api(), StaffNotifications());
      Json event(String id, Duration ago) => {'id': id, 'category': 'order.platform', 'title': 'Yeni online sipariş', 'body': 'Trendyol Go',
        'createdAt': DateTime.now().toUtc().subtract(ago).toIso8601String(), 'read': false};
      await c.refresh();
      pos.feed.addAll([event('new', Duration.zero), event('yesterday', const Duration(hours: 9))]);
      await c.refresh();
      expect(c.popups.map((e) => e['id']), alerts == 1 ? ['new'] : isEmpty);
      c.dispose();
    });
  }
}
