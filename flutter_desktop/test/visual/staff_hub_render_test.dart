// Personel section with a full synthetic week (plans, worked hours, an open
// Mesai, payments, details). PNGs only when NOHUT_RENDER_DIR is set.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/payroll.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/staff_hub.dart';
import 'package:nohut_falafel_desktop/staff_profiles.dart';
import 'package:nohut_falafel_desktop/work_import.dart' show windowsOwnerEmployeeIds;
import 'package:nohut_falafel_desktop/workforce.dart';

import 'pos_flow_render_test.dart' show shot;

void main() {
  // Friday 2026-12-18, 17:20 in Istanbul.
  final now = DateTime.utc(2026, 12, 18, 14, 20);
  Json seed() {
    final s = <String, dynamic>{...emptyPosState(), 'employees': [
      {'id': 1, 'name': 'Deniz Örnek', 'role': 'Yönetici', 'jobTitle': 'İşletme sahibi', 'active': true, 'payrollEligible': false},
      {'id': 2, 'name': 'Ayşe Örnek', 'role': 'Personel', 'jobTitle': 'Mutfak', 'startDate': '2026-03-01', 'active': true, 'payType': 'Saatlik', 'payRateCents': 12000},
      {'id': 3, 'name': 'Kerem Örnek', 'role': 'Personel', 'jobTitle': 'Servis', 'active': true, 'payType': 'Saatlik', 'payRateCents': 11000},
      {'id': 4, 'name': 'Selin Örnek', 'role': 'Personel', 'active': false},
    ]};
    var n = 0;
    void plan(int id, String day, String a, String b, {bool off = false}) => changePlan(s, {'requestId': 'plan-render-${n++}',
      'action': 'plan_save', 'employeeId': id, 'date': day, 'start': a, 'end': b, 'dayOff': off}, actorId: 1, actorName: 'x', manager: true, now: now);
    void work(int id, String day, String a, [String? b]) => changeWork(s, {'requestId': 'work-render-${n++}',
      'action': 'work_save', 'date': day, 'start': a, 'end': ?b}, actorId: id, actorName: 'x', now: now);
    for (final (d, a, b) in [('07', '10:00', '18:00'), ('08', '10:00', '19:00'), ('10', '12:00', '21:00'), ('14', '10:05', '18:10'), ('15', '10:00', '19:30'), ('16', '12:00', '23:45')]) {
      work(2, '2026-12-$d', a, b);
    }
    work(2, '2026-12-18', '10:00');
    work(3, '2026-12-15', '16:00', '00:30');
    work(3, '2026-12-17', '16:00', '23:30');
    for (final d in ['14', '15', '16', '18', '19']) { plan(2, '2026-12-$d', '10:00', '18:00'); }
    plan(2, '2026-12-17', '', '', off: true);
    plan(3, '2026-12-18', '18:00', '01:00');
    recordPayrollPayment(s, {'requestId': 'pay-render-1', 'employeeId': 2, 'weekStart': '2026-12-07', 'method': 'Nakit', 'cashCents': 312000, 'paidOn': '2026-12-14'}, by: 'Yönetici', now: now);
    recordPayrollPayment(s, {'requestId': 'pay-render-2', 'employeeId': 2, 'weekStart': '2026-12-14', 'method': 'Havale/EFT', 'kind': 'Avans', 'bankCents': 100000, 'paidOn': '2026-12-16'}, by: 'Yönetici', now: now);
    return s;
  }

  for (final (name, size) in [('1536', const Size(1262, 1150)), ('1280', const Size(1006, 1250))]) {
    testWidgets('Personel section at $name', (t) async {
      await t.runAsync(() async {
        final body = FontLoader(NohutBrand.bodyFont)
          ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
          ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
        final heading = FontLoader(NohutBrand.headingFont)..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
        final icons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await Future.wait([body.load(), heading.load(), icons.load()]);
      });
      windowsOwnerEmployeeIds = () => const [1];
      staffProfiles.value = {2: {'employeeId': 2, 'name': 'Ayşe Örnek', 'username': 'ayse', 'phone': '05550000000', 'birthDate': '1999-05-04',
        'iban': 'TR330006100519786457841326', 'ibanName': 'Ayşe Örnek', 'emergencyName': 'Ali Örnek', 'emergencyPhone': '05550000001'}};
      addTearDown(() => staffProfiles.value = const {});
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      var data = seed();
      await t.pumpWidget(MaterialApp(debugShowCheckedModeBanner: false, theme: NohutBrand.theme(), home: Scaffold(
        body: SingleChildScrollView(padding: const EdgeInsets.all(26), child: StatefulBuilder(builder: (_, set) => StaffHub(
          state: data, read: () => data, now: now, saveProfile: (_, _, _) async => {'status': 'ok'},
          edit: (change) { final next = copyJson(data); change(next); set(() => data = next); return true; }))))));
      await t.pumpAndSettle();
      Future<void> go(String key, String file) async {
        await t.ensureVisible(find.byKey(ValueKey(key)));
        await t.tap(find.byKey(ValueKey(key)));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$file at $name');
        await shot(t, 'personel-$name-$file');
      }
      await go('staff-person-2', '1-hafta');
      await go('staff-person-tab-Maaş', '2-maas');
      await go('staff-person-tab-Bilgiler', '3-bilgiler');
      await go('staff-profile-edit', '4-duzenle');
      await t.tap(find.text('Vazgeç'));
      await t.pumpAndSettle();
      await go('staff-person-tab-Hesap & Ayarlar', '5-ayarlar');
      await go('staff-tab-Haftalık Çizelge', '6-cizelge');
      await go('staff-tab-Maaşlar', '7-maaslar');
    });
  }
}
