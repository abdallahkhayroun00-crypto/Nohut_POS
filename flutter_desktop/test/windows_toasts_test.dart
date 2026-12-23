import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/pos_notices.dart';
import 'package:nohut_falafel_desktop/windows_toasts.dart';

Map<String, dynamic> row(String id, {String category = 'order.table', bool read = false, String title = 'Yeni sipariş · Masa 3'}) =>
    {'eventId': id, 'category': category, 'title': title, 'body': '2× Falafel Dürüm\nNot: acısız', 'severity': 'normal', if (read) 'read': true};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('nohut/test_toasts');
  late List<Map> shown;
  setUp(() {
    shown = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'show') { shown.add(call.arguments as Map); return 'ok'; }
      return 'enabled';
    });
  });

  test('text from outside cannot break the toast', () {
    final xml = windowsToastXml(title: 'Ayşe & <b>"Can"</b>\u0007', body: 'a\nb\nc', open: 'order.table');
    expect(xml, contains('Ayşe &amp; &lt;b&gt;&quot;Can&quot;&lt;/b&gt;</text>'));
    expect(xml, isNot(contains('\u0007')));
    expect(xml, contains('launch="open=order.table"'));
    expect(xml, isNot(contains('<action')), reason: 'light: no buttons');
    expect(xml, contains('<audio silent="true"/>'));
  });

  test('an order is three short lines: products, notes, total', () {
    expect(windowsToastLines('2× Falafel Dürüm\n– Çıkar: nane\n1× Ayran\nNot: acısız\nToplam 245,00 ₺ · Ali'),
      ['2× Falafel Dürüm (Çıkar: nane) · 1× Ayran', 'Not: acısız', 'Toplam 245,00 ₺ · Ali']);
    expect(windowsToastLines([for (var i = 0; i < 12; i++) '1× Falafel Porsiyon'].join('\n')).single.length, lessThanOrEqualTo(121));
    expect(windowsToastLines(''), isEmpty);
  });

  test('the POS shows a card too, also with Windows notifications off', () async {
    final cards = <PosNotice>[];
    final toasts = WindowsToasts(channel: channel, supported: true, onNotice: cards.add);
    await toasts.sync({'notifications': []});
    await toasts.sync({'settings': {'windowsToasts': false}, 'notifications': [
      row('p', category: 'print.error', title: 'Yazdırma kontrol gerekli'), row('o')]});
    expect(shown, isEmpty);
    expect(cards.map((c) => c.id), ['p'], reason: 'a table order already opens its own pop-up');
    expect(cards.single.lines, ['2× Falafel Dürüm', 'Not: acısız']);
  });

  test('only new, unread events reach Windows', () async {
    final toasts = WindowsToasts(channel: channel, supported: true);
    final old = row('a');
    await toasts.sync({'notifications': [old]});
    expect(shown, isEmpty, reason: 'a restart does not repeat old events');
    await toasts.sync({'notifications': [old, row('b'), row('c', read: true), row('d', category: 'personal')]});
    expect(shown.length, 1);
    expect('${shown.single['xml']}', contains('Not: acısız'));
    expect(shown.single['tag'], 'b');
    await toasts.sync({'notifications': [old, row('b')]});
    expect(shown.length, 1);
  });

  test('switched off in Ayarlar: nothing, and nothing later either', () async {
    final toasts = WindowsToasts(channel: channel, supported: true);
    await toasts.sync({'notifications': []});
    await toasts.sync({'notifications': [row('x')], 'settings': {'windowsToasts': false}});
    await toasts.sync({'notifications': [row('x')]});
    expect(shown, isEmpty);
  });

  test('many at once become one', () async {
    final toasts = WindowsToasts(channel: channel, supported: true);
    await toasts.sync({'notifications': []});
    await toasts.sync({'notifications': [for (var i = 0; i < 9; i++) row('n$i')]});
    expect(shown.length, 1);
    expect('${shown.single['xml']}', contains('9 yeni bildirim'));
  });

  test('a click opens its page', () async {
    final opened = <String>[];
    WindowsToasts(channel: channel, supported: true, onOpen: opened.add);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(channel.name,
        channel.codec.encodeMethodCall(const MethodCall('opened', 'open=reservation')), (_) {});
    expect(opened, ['reservation']);
  });
}
