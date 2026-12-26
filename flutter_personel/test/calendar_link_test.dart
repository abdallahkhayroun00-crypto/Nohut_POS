// Google Takvim: the strip opens into a card, Google's page opens outside the
// app, and what the server says is shown in words. Synthetic data only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/calendar_link.dart';
import 'package:nohut_personel/style.dart';

import 'visual/render_harness.dart';
import 'walkthrough/synthetic_cloud.dart';

void main() {
  setUpAll(loadNohutFonts);
  Finder key(String k) => find.byKey(ValueKey(k));
  Future<void> settle(WidgetTester t) async { for (var i = 0; i < 6; i++) { await t.pump(const Duration(milliseconds: 100)); } }

  Future<(SyntheticCloud, List<Uri>)> open(WidgetTester t, String state) async {
    final cloud = SyntheticCloud()..calendar = state, opened = <Uri>[];
    final link = cloud.link('personel')..pollEvery = Duration.zero;
    await t.runAsync(() => link.login('syn-personel', '47302'));
    t.view.physicalSize = const Size(390, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(RepaintBoundary(key: shotKey, child: LangApp(theme: NohutStyle.theme, home: Scaffold(body: ListView(padding: const EdgeInsets.all(14), children: [
      CalendarStrip(key: UniqueKey(), link: link, open: (u) async { opened.add(u); return true; })])))));
    await settle(t);
    return (cloud, opened);
  }

  testWidgets('not linked: a strip, a card with what it does, then Google in the browser, then linked', (t) async {
    final (cloud, opened) = await open(t, 'off');
    expect(find.text('Bağla'), findsOneWidget);
    expect(key('calendar-connect'), findsNothing);
    await t.tap(key('calendar-open'));
    await settle(t);
    await shot(t, 'calendar-off-open');
    await t.tap(key('calendar-connect'));
    await settle(t);
    expect(opened.single.host, 'example.invalid');
    cloud.calendar = 'on'; // agreed on Google's page
    await t.pump(const Duration(seconds: 4));
    await settle(t);
    expect(find.text('Bağlı'), findsOneWidget);
    expect(find.text('Son eşitleme 09:41'), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('linked: the next shifts, what could not be taken, and unlinking asks first', (t) async {
    final (cloud, _) = await open(t, 'on');
    await shot(t, 'calendar-on');
    await t.tap(key('calendar-open'));
    await settle(t);
    expect(find.text('18:00–02:00'), findsOneWidget);
    expect(find.text('İzinli'), findsOneWidget);
    expect(find.textContaining('Suriye'), findsOneWidget);
    await shot(t, 'calendar-on-open');
    await t.tap(key('calendar-leave'));
    await settle(t);
    await t.tap(find.text('Vazgeç'));
    await settle(t);
    expect(cloud.calendar, 'on');
    await t.tap(key('calendar-leave'));
    await settle(t);
    await t.tap(key('calendar-leave-yes'));
    await settle(t);
    expect(cloud.calendar, 'off');
    expect(key('calendar-connect'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('permission ended or calendar deleted: says so and links again', (t) async {
    for (final state in ['reconnect', 'calendar_gone']) {
      final (_, opened) = await open(t, state);
      expect(find.text('Durdu'), findsOneWidget);
      await t.tap(key('calendar-open'));
      await settle(t);
      await shot(t, 'calendar-$state-open');
      await t.tap(key('calendar-connect'));
      await settle(t);
      expect(opened, hasLength(1));
      await t.pumpWidget(const SizedBox());
    }
  });
}
