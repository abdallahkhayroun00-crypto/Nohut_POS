import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/windows_management_sidebar.dart';

void main() {
  test('shared Windows navigation retains original ordering and merged payment tab', () {
    expect(windowsManagementSections.map((item) => item.$1), [
      'dashboard', 'tables', 'online', 'platform', 'reviews', 'google',
      'qr-menu', 'open-accounts', 'reports', 'finance', 'market-prices',
      'settings',
    ]);
  });

  testWidgets('shared sidebar does not dispatch unavailable pages', (tester) async {
    final selected = <String>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: 248, child: WindowsManagementSidebar(
        page: 'dashboard', canOpen: (key) => key == 'dashboard',
        onSelect: selected.add,
      )),
    ))));
    final tables = find.byKey(const ValueKey('navigation-tables'));
    expect(tester.widget<ListTile>(tables).enabled, isFalse);
    await tester.tap(tables);
    expect(selected, isEmpty);
    await tester.tap(find.byKey(const ValueKey('navigation-dashboard')));
    expect(selected, ['dashboard']);
  });
}
