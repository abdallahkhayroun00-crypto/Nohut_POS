// One cloud-only Nohut app (owner 2026-12-18): Kim olarak giriyorsunuz →
// kullanıcı adı → PIN, "Onay bekleniyor" until the POS approves, then the
// Personel or Yönetici app. Synthetic BFF + Supabase; no network.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/app_main.dart';
import 'package:nohut_personel/cloud_link.dart';
import 'package:nohut_personel/cloud_session.dart';
import 'package:nohut_personel/style.dart';

import 'package:nohut_personel/requests_page.dart';
import 'render_harness.dart';

class Mem implements SessionStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String key) async => m[key];
  @override
  Future<void> write(String key, String? value) async => value == null ? m.remove(key) : m[key] = value;
}

class MemRole implements RoleStorage {
  String? role;
  @override
  Future<String?> read() async => role;
  @override
  Future<void> write(String r) async => role = r;
}

/// Synthetic cloud. [approved] flips when "the POS taps Onayla".
class FakeCloud {
  final approved = <String>{'test-personel', 'test-yonetici'};
  final requests = <Map<String, dynamic>>[];
  final calls = <String>[];
  final decided = <String, bool>{};
  Map<String, Object> people = {};

  Map<String, dynamic> session(String user, String client) => {
        'status': 'ok', 'username': user,
        'role': user.contains('yonetici') ? 'Yönetici' : 'Personel', 'is_owner': false, 'has_pin': true,
        'grants': user.contains('yonetici') ? ['dashboard.view', 'staff.manage', 'sales.view', 'tables.view', 'menu.view'] : ['tables.view', 'menu.view', 'orders.create'],
        'employee_id': null, 'permission_version': 1,
      };

  http.Client client(String role) => MockClient((r) async {
        final name = r.url.pathSegments.last;
        calls.add(name);
        final body = r.body.isEmpty ? <String, dynamic>{} : (jsonDecode(r.body) as Map).cast<String, dynamic>();
        final user = '${body['username'] ?? ''}';
        http.Response j(Object o, [int s = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), s,
            headers: {'content-type': 'application/json; charset=utf-8', if (s != 401) 'set-cookie': '__Host-nohut_rt=rt-$user; Path=/'});
        switch (name) {
          case 'check':
            if (user == 'yazim-hatasi') return j({'status': 'new'});
            if (approved.contains(user)) return j({'status': 'member', 'role': user.contains('yonetici') ? 'Yönetici' : 'Personel'});
            return j({'status': 'new'});
          case 'join':
          case 'join-status':
            if (body['pin'] == '12345') return j({'error': 'weak_pin'}, 400);
            if (!approved.contains(user)) {
              if (!requests.any((x) => x['username'] == user)) {
                requests.add({'requestId': 'req-$user', 'username': user, 'client': role,
                  'role': role == 'yonetici' ? 'Yönetici' : 'Personel', 'label': 'Android', 'requestedAt': '2026-12-18T20:10:00Z'});
              }
              return j({'pending': true}, 202);
            }
            return j({'session': session(user, role), 'accessToken': 'jwt-$user', 'expiresIn': 3600});
          case 'unlock':
            return j({'session': session('test-personel', role), 'accessToken': 'jwt-2', 'expiresIn': 3600});
          case 'nohut_link_requests':
            return j({'status': 'ok', 'requests': requests});
          case 'nohut_decide_link':
            decided['${body['p_request_id']}'] = body['p_approve'] == true;
            final asked = requests.firstWhere((x) => x['requestId'] == body['p_request_id']);
            requests.remove(asked);
            return j({'status': body['p_approve'] == true ? 'approved' : 'rejected',
              if (body['p_approve'] == true && asked['kind'] == 'device') ...{'kind': 'device', 'code': '204913'}});
          case 'nohut_sign_in_people':
            return j({'status': 'ok', 'people': people[body['p_client']] ?? []});
          case 'logout':
            return j({'ok': true});
        }
        return j({'status': 'ok'});
      });

  CloudLink link(String role) => CloudLink(
        config: CloudConfig(base: Uri.parse('https://nohut-$role.pages.dev'),
            supabase: Uri.parse('https://synthetic.supabase.co'), publishableKey: 'sb_publishable_${'x' * 24}'),
        client: role, store: Mem(), http: client(role));
}

Widget homeStub(String role, CloudLink link, VoidCallback out) => LangApp(
    home: Scaffold(body: Center(child: Text('HOME $role ${link.info?.username}', key: const ValueKey('home-stub')))));

final shot = GlobalKey();

/// Pumps [app] once at phone size; [snap] then saves the current screen.
Future<void> start(WidgetTester t, Widget app) async {
  t.view.physicalSize = const Size(412, 915) * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(RepaintBoundary(key: shot, child: app));
  await t.pumpAndSettle();
}

Future<void> snap(WidgetTester t, String name) => inEveryLanguage(t, (suffix) => _save(t, '$name$suffix'));

Future<void> _save(WidgetTester t, String name) async {
  final dir = Platform.environment['NOHUT_RENDER_DIR'];
  if (dir == null) return;
  final shadows = debugDisableShadows;
  debugDisableShadows = false;
  try {
    await t.runAsync(() async {
      for (final e in find.byType(Image).evaluate()) {
        await precacheImage((e.widget as Image).image, e);
      }
    });
    await t.pump();
    await t.runAsync(() async {
      final b = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await b.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory(dir).createSync(recursive: true);
      File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  } finally {
    debugDisableShadows = shadows;
  }
}

/// Taps the PIN on the number buttons.
Future<void> choose(WidgetTester t, String pin) async {
  for (final d in pin.split('')) {
    await t.tap(find.byKey(ValueKey('pin-$d')));
    await t.pump(const Duration(milliseconds: 150));
  }
}

void main() {
  setUpAll(loadNohutFonts);
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('sign-in cards, new name waits for approval, then opens', (t) async {
    final cloud = FakeCloud();
    final app = NohutCloudApp(links: cloud.link, storage: MemRole(), home: homeStub);
    await start(t, app);
    await snap(t, 'app-1-kim-olarak');
    expect(find.text('Kim olarak giriyorsunuz?'), findsOneWidget);
    expect(find.textContaining('İnternet olan her yerden'), findsOneWidget);
    expect(find.textContaining('Wi-Fi'), findsNothing, reason: 'no kasa / Wi-Fi in the cloud app');

    await t.tap(find.byKey(const ValueKey('web-role-personel')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('web-user')), 'selma');
    await t.pumpAndSettle();
    await snap(t, 'app-2-kullanici');
    await t.tap(find.byKey(const ValueKey('web-next')));
    await t.pumpAndSettle();
    expect(find.textContaining('Kullanıcı bulunamadı'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('web-new-account')));
    await t.pumpAndSettle();
    await choose(t, '4826');
    await snap(t, 'app-3-pin');
    await choose(t, '3');
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const ValueKey('pending-title')), findsOneWidget);
    expect(cloud.requests.single['username'], 'selma');
    await snap(t, 'app-4-onay-bekleniyor');

    // The POS taps Onayla: the next poll opens the app by itself.
    cloud.approved.add('selma');
    await t.pump(const Duration(seconds: 5));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('HOME personel selma'), findsOneWidget);
  });

  testWidgets('test-yonetici opens the Yönetici side at once; Personel account refused there', (t) async {
    final cloud = FakeCloud();
    final roles = MemRole();
    await start(t, NohutCloudApp(links: cloud.link, storage: roles, home: homeStub));
    await t.tap(find.byKey(const ValueKey('web-role-yonetici')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('web-user')), 'test-personel');
    await t.tap(find.byKey(const ValueKey('web-next')));
    await t.pumpAndSettle();
    // Refused at the username step now, before any PIN.
    expect(find.textContaining('Yönetici değil'), findsOneWidget);

    await t.enterText(find.byKey(const ValueKey('web-user')), 'test-yonetici');
    await t.tap(find.byKey(const ValueKey('web-next')));
    await t.pumpAndSettle();
    await choose(t, '48263');
    await t.pumpAndSettle();
    expect(find.text('HOME yonetici test-yonetici'), findsOneWidget);
    expect(roles.role, 'yonetici');
  });

  testWidgets('a PIN refused by the server is explained; reopen asks only the PIN', (t) async {
    final cloud = FakeCloud();
    await start(t, NohutCloudApp(links: cloud.link, storage: MemRole(), home: homeStub));
    await t.tap(find.byKey(const ValueKey('web-role-personel')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('web-user')), 'ali');
    await t.tap(find.byKey(const ValueKey('web-next')));
    await t.pumpAndSettle();
    expect(find.textContaining('Kullanıcı bulunamadı'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('web-new-account')));
    await t.pumpAndSettle();
    await choose(t, '12345');
    await t.pumpAndSettle();
    expect(find.textContaining('5 haneli rakam'), findsOneWidget);

    await renderScreen(t, 'app-5-pin-ile-ac', LangApp(theme: NohutStyle.darkTheme, home: UnlockPage(username: 'test-personel', role: 'personel',
        unlock: (_) async {}, onOtherUser: () async {}, quick: () async => null)));
    expect(find.text('test-personel'), findsOneWidget);
    expect(find.text('Başka kullanıcıyla gir'), findsOneWidget);
  });

  testWidgets('choose the side, tap your photo, enter the PIN (first time too)', (t) async {
    final cloud = FakeCloud()..people = {
      'personel': [{'username': 'test-personel', 'name': 'Deniz Aydın'}, {'username': 'selma', 'name': 'Selma Ak'}],
      'yonetici': [{'username': 'test-yonetici', 'name': 'Selin Kaya'}]};
    await start(t, NohutCloudApp(links: cloud.link, storage: MemRole(), home: homeStub));
    await t.tap(find.byKey(const ValueKey('web-role-personel')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('person-test-personel')), findsOneWidget);
    expect(find.byKey(const ValueKey('person-test-yonetici')), findsNothing);
    expect(find.byKey(const ValueKey('web-user')), findsNothing);
    await snap(t, 'app-6-kisiler');
    // Typing the username stays possible, and back returns to the photos.
    await t.tap(find.byKey(const ValueKey('type-username')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('web-user')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('sign-in-back')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('sign-in-back')));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('web-role-yonetici')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('person-test-personel')), findsNothing);
    await t.tap(find.byKey(const ValueKey('person-test-yonetici')));
    await t.pumpAndSettle();
    expect(find.text('Selin Kaya'), findsOneWidget);
    await choose(t, '482');
    await snap(t, 'app-7-kisi-pin');
    await choose(t, '63');
    await t.pumpAndSettle();
    expect(find.text('HOME yonetici test-yonetici'), findsOneWidget);
  });

  testWidgets('username is checked before the PIN step', (t) async {
    final cloud = FakeCloud();
    await start(t, NohutCloudApp(links: cloud.link, storage: MemRole(), home: homeStub));
    await t.tap(find.byKey(const ValueKey('web-role-yonetici')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('web-user')), 'test-personel');
    await t.tap(find.byKey(const ValueKey('web-next')));
    await t.pumpAndSettle();
    expect(find.textContaining('Yönetici değil'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('web-user')), 'yazim-hatasi');
    await t.tap(find.byKey(const ValueKey('web-next')));
    await t.pumpAndSettle();
    expect(find.textContaining('Kullanıcı bulunamadı'), findsOneWidget);
    expect(find.byKey(const ValueKey('web-pin')), findsNothing, reason: 'a wrong username must not reach the PIN step');
    expect(cloud.calls.where((c) => c == 'check').length, 2);
    await t.tap(find.byKey(const ValueKey('web-new-account')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('web-user-note')), findsOneWidget);
    expect(find.byKey(const ValueKey('web-pin')), findsOneWidget);
  });

  Map<String, dynamic> newPhone(String id, String kind, String label) => {'requestId': id, 'username': 'sahip', 'client': 'yonetici', 'kind': kind,
    'role': 'Yönetici', 'label': label, 'requestedAt': '2026-12-22T18:05:00Z'};

  testWidgets('a Yönetici phone accepts another Yönetici phone and reads out the code', (t) async {
    final cloud = FakeCloud();
    cloud.requests.add(newPhone('r1', 'device', 'PWA · Chrome · Android · Yer: Paris, Fransa'));
    final link = cloud.link('yonetici');
    await link.join('test-yonetici', '48263');
    await start(t, WithApprovals(link: link, child: LangApp(theme: NohutStyle.theme, home: const Scaffold())));
    expect(find.byKey(const ValueKey('phone-approval-user')), findsOneWidget);
    expect(find.textContaining('Paris, Fransa'), findsOneWidget);
    await snap(t, 'app-8-yeni-yonetici-telefonu');
    await t.tap(find.byKey(const ValueKey('phone-approval-approve')));
    await t.pumpAndSettle();
    expect(cloud.decided['r1'], isTrue);
    expect(find.text('204 913'), findsOneWidget);
    await snap(t, 'app-9-kod');
    // The code stays while the list refreshes, until it is closed.
    await t.pump(const Duration(seconds: 7));
    expect(find.text('204 913'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('device-code-close')));
    await t.pumpAndSettle();
    expect(find.text('204 913'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Talepler: new phone with a code; a new PIN stays on the POS', (t) async {
    final cloud = FakeCloud();
    cloud.requests.addAll([newPhone('r1', 'device', 'APK · Samsung SM-A546B · Android 14 · Yer: Türkiye'), newPhone('r2', 'pin_reset', 'Web · Safari · iPhone')]);
    final link = cloud.link('yonetici');
    await link.join('test-yonetici', '48263');
    await start(t, LangApp(theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme, home: RequestsPage(link: link, poll: Duration.zero)));
    expect(find.byKey(const ValueKey('request-approve-r2')), findsNothing);
    expect(find.byKey(const ValueKey('request-pos-only-r2')), findsOneWidget);
    expect(find.byKey(const ValueKey('request-role-r1')), findsNothing);
    expect(find.text('Türkiye (yaklaşık)'), findsOneWidget);
    expect(find.text('Web sitesi · Safari · iPhone'), findsOneWidget);
    await snap(t, 'app-10-talepler');
    await t.tap(find.byKey(const ValueKey('request-approve-r1')));
    await t.pumpAndSettle();
    expect(find.text('204 913'), findsOneWidget);
    await snap(t, 'app-11-talepler-kod');
    await t.tap(find.byKey(const ValueKey('device-code-close')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('request-device-r1')), findsNothing);
  });
}
