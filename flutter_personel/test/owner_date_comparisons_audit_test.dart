import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'visual/render_harness.dart';
import 'package:nohut_personel/cloud_overview.dart';
import 'package:nohut_personel/manager_main.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/style.dart';
import 'visual/screens_render_test.dart' show FakeOwnerApi;

class _DateApi extends FakeOwnerApi {
  bool holdComparisons = false;
  final held = <Completer<Json>>[];
  @override
  Future<Json> overview(String day) {
    if (holdComparisons && day != '2026-01-01') {
      final c = Completer<Json>();
      held.add(c);
      return c.future;
    }
    return Future.value({...overviewData, 'day': day});
  }
}

void main() {
  setUpAll(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await loadNohutFonts();
  });
  testWidgets('new report day never displays comparison from previous selection', (t) async {
    final api = _DateApi();
    final c = PersonelController(api, StaffNotifications());
    addTearDown(c.dispose);
    await t.pumpWidget(MaterialApp(theme: NohutStyle.theme,
      home: OwnerHome(controller: c, api: api, onUnpair: () {})));
    await t.pumpAndSettle();
    expect(t.widget<CloudOverview>(find.byType(CloudOverview)).yesterday, isNotNull);
    api.holdComparisons = true;
    await t.tap(find.byType(ActionChip).first);
    await t.pumpAndSettle();
    Navigator.of(t.element(find.byType(DatePickerDialog))).pop(DateTime(2026, 1, 1));
    await t.pumpAndSettle();
    final overview = t.widget<CloudOverview>(find.byType(CloudOverview));
    expect(overview.today?['day'], '2026-01-01');
    expect(overview.yesterday, isNull);
    expect(overview.lastWeek, isNull);
    expect(api.held.length, 2);
    api.held[0].complete({...api.overviewData, 'day': '2025-12-31'});
    api.held[1].complete({...api.overviewData, 'day': '2025-12-25'});
    await t.pumpAndSettle();
    expect(t.widget<CloudOverview>(find.byType(CloudOverview)).yesterday?['day'], '2025-12-31');
    await t.pumpWidget(const SizedBox());
  });
}
