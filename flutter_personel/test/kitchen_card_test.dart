import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_core/kitchen_count.dart';
import 'package:nohut_personel/kitchen_card.dart';
import 'package:nohut_personel/style.dart';
import 'owner_cloud_test.dart' show link;

void main() {
  testWidgets('four counters, historical day, old POS shows unknown not zero', (t) async {
    final cloud = link(false);
    const date = '2026-12-22';
    const old = KitchenDay(day: date, falafel: 25, wraps: 8,
      history: {'2026-12-21': (8, 2, 0, 0)});
    cloud.kitchen.value = old;
    await t.pumpWidget(MaterialApp(theme: NohutStyle.theme, home: Scaffold(
      body: Align(alignment: Alignment.topCenter, child: SizedBox(width: 320,
        child: KitchenCard(link: cloud, now: DateTime.utc(2026, 12, 22, 11)))))));
    String shown(String key) => t.widget<Text>(find.byKey(ValueKey(key))).data!;
    expect(shown('kitchen-portions'), '—');
    expect(shown('kitchen-fatte'), '—');
    cloud.kitchen.value = KitchenDay.parse({...old.toJson(), 'dishes': {
      'totals': [12, 4, 2, 1],
      'before': [[600, 3, 2]], 'lastWeek': [],
      'history': {'2026-12-21': [3, 2, 0, 0]},
    }});
    await t.pump();
    expect(shown('kitchen-falafel'), '25');
    expect(shown('kitchen-wraps'), '8');
    expect(shown('kitchen-portions'), '12');
    expect(shown('kitchen-fatte'), '4');
    await t.tap(find.byKey(const ValueKey('kitchen-prev')));
    await t.pump();
    expect(shown('kitchen-portions'), '3');
    expect(shown('kitchen-fatte'), '2');
    expect(t.takeException(), isNull);
  });
}
