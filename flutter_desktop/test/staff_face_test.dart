import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/staff_profiles.dart';
import 'package:nohut_falafel_desktop/staff_stats.dart';

void main() {
  tearDown(() => staffProfiles.value = const {});

  testWidgets('a name on an order gets the photo of that person, only when the name is unique', (t) async {
    setStaffProfiles([
      {'employeeId': 5, 'name': 'Deniz Aydın', 'photoUrl': 'https://example.invalid/d.jpg'},
      {'employeeId': 6, 'name': 'Ali Ak', 'photoUrl': 'https://example.invalid/a.jpg'},
      {'employeeId': 7, 'name': 'Ali Ak', 'photoUrl': 'https://example.invalid/b.jpg'},
    ]);
    Future<Object?> idOf(String name) async {
      await t.pumpWidget(MaterialApp(home: StaffFace(name)));
      final c = find.byType(StaffPhotoCircle);
      return c.evaluate().isEmpty ? 'none' : t.widget<StaffPhotoCircle>(c).employeeId;
    }
    expect(await idOf('Deniz Aydın'), 5);
    expect(await idOf('Ali Ak'), null);
    expect(find.text('AA'), findsOneWidget);
    expect(await idOf('Atanmamış'), 'none');
    expect(await idOf('Kasa (PC)'), 'none');
  });
}
