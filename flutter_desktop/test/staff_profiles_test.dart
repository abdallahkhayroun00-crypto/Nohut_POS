import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/staff_profiles.dart';
import 'package:nohut_falafel_desktop/staff_stats.dart';

void main() {
  tearDown(() => staffProfiles.value = const {});

  test('only https photo links are used; a bad answer keeps the last rows', () {
    setStaffProfiles([{'employeeId': 3, 'photoUrl': 'https://example.com/a.jpg'}, {'employeeId': 4, 'photoUrl': 'http://example.com/a.jpg'}, {'employeeId': null}]);
    expect(staffPhotoUrl(3), 'https://example.com/a.jpg');
    expect(staffPhotoUrl(4), isNull);
    setStaffProfiles(null);
    expect(staffProfiles.value, hasLength(2));
  });

  testWidgets('initials without a photo', (t) async {
    setStaffProfiles([{'employeeId': 3, 'iban': 'TR330006100519786457841326', 'birthDate': '2000-05-31', 'photoUrl': 'https://example.com/a.jpg'}]);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Column(children: [
      nohutAvatar({'id': 4, 'name': 'İkinci Kişi'}), nohutAvatar({'id': 3, 'name': 'Test Personel'}),
    ]))));
    await t.pump();
    expect(find.text('İK'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
  });
}
