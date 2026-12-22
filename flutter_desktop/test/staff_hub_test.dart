// Personel section: Vardiya, Mesai, payments, wage and details are added,
// corrected (old weeks too) and undone from one place. Synthetic people only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/finance_logic.dart' show financeRows;
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/staff_hub.dart';
import 'package:nohut_falafel_desktop/staff_profiles.dart';
import 'package:nohut_falafel_desktop/work_import.dart' show windowsOwnerEmployeeIds;
import 'package:nohut_falafel_desktop/workforce.dart' show instantOf, istanbulDayOfInstant, weekStartOf;

// Tuesday 2026-12-15, 15:00 in Istanbul.
final now = DateTime.utc(2026, 12, 15, 12);
late Json data;
late StateSetter redraw;
final slips = <String>[];

Future<void> open(WidgetTester t, {SaveStaffProfile? save}) async {
  t.view.physicalSize = const Size(1500, 1600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  data = <String, dynamic>{...emptyPosState(), 'employees': [
    {'id': 1, 'name': 'Sahip Test', 'role': 'Yönetici', 'active': true, 'payrollEligible': false},
    {'id': 2, 'name': 'Ayşe Test', 'role': 'Personel', 'active': true, 'payType': 'Saatlik', 'payRateCents': 10000},
  ]};
  await t.pumpWidget(MaterialApp(theme: NohutBrand.theme(), home: Scaffold(body: SingleChildScrollView(
    child: StatefulBuilder(builder: (_, set) {
      redraw = set;
      return StaffHub(state: data, read: () => data, now: now, saveProfile: save, printSlip: (text) async => slips.add(text), edit: (change) {
        final next = copyJson(data);
        change(next);
        set(() => data = next);
        return true;
      });
    })))));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('staff-person-2')));
  await t.pumpAndSettle();
}

Future<void> tapKey(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  await t.ensureVisible(f);
  await t.tap(f);
  await t.pumpAndSettle();
}
Future<void> type(WidgetTester t, String key, String text) => t.enterText(find.byKey(ValueKey(key)), text);

void main() {
  setUp(() => windowsOwnerEmployeeIds = () => const [1]);
  tearDown(() => staffProfiles.value = const {});

  test('short times are understood', () {
    expect([for (final x in ['9', '930', '9:30', '09.30', '24', '9:75', 'x']) readTime(x)],
        ['09:00', '09:30', '09:30', '09:30', null, null, null]);
  });

  testWidgets('Vardiya: add, warn on overlap, edit, copy to next week, delete', (t) async {
    await open(t);
    await tapKey(t, 'staff-plan-add-2026-12-14');
    await type(t, 'plan-start', '10');
    await type(t, 'plan-end', '1830');
    await tapKey(t, 'staff-form-save');
    expect(asMaps(data['shiftPlans']).single, allOf(containsPair('employeeId', 2), containsPair('start', '10:00'), containsPair('end', '18:30')));

    await tapKey(t, 'staff-plan-add-2026-12-14');
    await tapKey(t, 'staff-form-save');
    expect(find.byKey(const ValueKey('staff-form-error')), findsOneWidget);
    expect(asMaps(data['shiftPlans']), hasLength(1));
    await t.tap(find.text('Vazgeç'));
    await t.pumpAndSettle();

    await tapKey(t, 'staff-plan-${asMaps(data['shiftPlans']).single['id']}');
    await type(t, 'plan-end', '19:00');
    await tapKey(t, 'staff-form-save');
    expect(asMaps(data['shiftPlans']).single['end'], '19:00');

    await t.tap(find.byTooltip('Sonraki hafta'));
    await t.pumpAndSettle();
    await tapKey(t, 'staff-copy-week');
    expect(asMaps(data['shiftPlans']).last['date'], '2026-12-21');
    await tapKey(t, 'staff-plan-${asMaps(data['shiftPlans']).last['id']}');
    await tapKey(t, 'plan-cancel');
    expect(asMaps(data['shiftPlans']).last['cancelled'], true);
  });

  testWidgets('Mesai of an old week: add, correct with a reason, cancel', (t) async {
    await open(t);
    await t.tap(find.byTooltip('Önceki hafta'));
    await t.pumpAndSettle();
    await tapKey(t, 'staff-work-add-2026-12-08');
    await type(t, 'work-start', '10');
    await type(t, 'work-end', '18');
    await tapKey(t, 'staff-form-save');
    final id = asMaps(data['shifts']).single['id'];
    expect(asMaps(data['shifts']).single['employeeId'], 2);

    await tapKey(t, 'staff-work-$id');
    await type(t, 'work-end', '19');
    await tapKey(t, 'staff-form-save'); // the reason is missing
    expect(find.byKey(const ValueKey('staff-form-error')), findsOneWidget);
    expect(asMaps(data['shifts']).single['end'], '2026-12-08T15:00:00.000Z');
    await type(t, 'work-note', 'Bir saat eksik yazılmış');
    await tapKey(t, 'staff-form-save');
    expect(asMaps(data['shifts']).single['end'], '2026-12-08T16:00:00.000Z');
    expect(asMaps(asMaps(data['shifts']).single['corrections']).single['reason'], contains('Bir saat eksik'));

    await tapKey(t, 'staff-work-$id');
    await tapKey(t, 'work-void');
    await t.enterText(find.byType(TextField).last, 'Yanlış kişi');
    await t.tap(find.text('Kaydet').last);
    await t.pumpAndSettle();
    expect(asMaps(data['shifts']).single['voided'], true);
  });

  testWidgets('Maaş: payment for the week, undone once, new rate keeps old days', (t) async {
    await open(t);
    await tapKey(t, 'staff-work-add-2026-12-14');
    await type(t, 'work-start', '10');
    await type(t, 'work-end', '18');
    await tapKey(t, 'staff-form-save');
    await tapKey(t, 'staff-person-tab-Maaş');
    expect(find.text('800,00 ₺'), findsWidgets);
    await tapKey(t, 'staff-pay');
    await type(t, 'pay-cash', '1.300,50');
    await tapKey(t, 'staff-form-save');
    final paid = financeRows(data, 'payrollPayments').single;
    expect([paid['employeeId'], paid['weekStart'], paid['amountCents'], paid['method']], [2, '2026-12-14', 130050, 'Nakit']);
    await tapKey(t, 'staff-pay-undo-${paid['id']}');
    await t.enterText(find.byType(TextField).last, 'Tutar yanlış');
    await t.tap(find.text('Kaydet').last);
    await t.pumpAndSettle();
    expect(financeRows(data, 'payrollPayments').fold<int>(0, (n, p) => n + (p['amountCents'] as int)), 0);
    expect(find.byKey(ValueKey('staff-pay-undo-${paid['id']}')), findsNothing);
  });

  testWidgets('Ücret: a new rate starts on its day and the old one stays in the history', (t) async {
    await open(t);
    await tapKey(t, 'staff-person-tab-Hesap & Ayarlar');
    await tapKey(t, 'staff-rate');
    await type(t, 'rate-amount', '120');
    await tapKey(t, 'staff-form-save');
    final e = asMaps(data['employees']).last;
    expect(e['payRateCents'], 12000);
    expect(asMaps(e['payHistory']).map((h) => h['rateCents']), [10000, 12000]);
    await tapKey(t, 'staff-active-2');
    expect(asMaps(data['employees']).last['active'], false);
  });

  testWidgets('Bilgiler: edited here, an error stays in the form, copy buttons', (t) async {
    staffProfiles.value = {2: {'employeeId': 2, 'name': 'Ayşe Test', 'birthDate': '2000-05-31',
      'iban': 'TR330006100519786457841326', 'updatedAt': '2026-12-01T10:00:00+00:00'}};
    final sent = <(int, Map<String, Object?>, String?)>[];
    var answer = <String, dynamic>{'status': 'invalid_iban'};
    await open(t, save: (id, p, expected) async { sent.add((id, p, expected)); return answer; });
    await tapKey(t, 'staff-person-tab-Bilgiler');
    expect(find.text('31.05.2000'), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-copy-IBAN')), findsOneWidget);
    await tapKey(t, 'staff-profile-edit');
    await type(t, 'profile-phone', '0555 000 00 00');
    await tapKey(t, 'profile-save');
    expect(find.textContaining('IBAN hatalı'), findsOneWidget);
    answer = {'status': 'ok', 'profile': {'employeeId': 2, 'name': 'Ayşe Test', 'phone': '05550000000'}};
    await tapKey(t, 'profile-save');
    expect(sent.last.$1, 2);
    expect(sent.last.$2['phone'], '0555 000 00 00');
    expect(sent.last.$2['birthDate'], '2000-05-31');
    expect(sent.last.$3, '2026-12-01T10:00:00+00:00');
    expect(staffProfiles.value[2]!['phone'], '05550000000');
    expect(find.text('05550000000'), findsWidgets);
  });

  testWidgets('Haftanın Fişi prints the week shown for that person', (t) async {
    slips.clear();
    await open(t);
    expect(find.byKey(const ValueKey('staff-slips')), findsOneWidget);
    final week = weekStartOf(istanbulDayOfInstant(now));
    redraw(() => data = {...data, 'settings': {'printerName': 'P'}, 'shifts': [{'id': 'w', 'employeeId': 2, 'source': 'manual',
      'start': instantOf(week, '10:00').toIso8601String(), 'end': instantOf(week, '12:30').toIso8601String()}]});
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const ValueKey('staff-slip-2')));
    await t.tap(find.byKey(const ValueKey('staff-slip-2')));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const ValueKey('slip-print')));
    await t.pump(const Duration(milliseconds: 100));
    expect(slips.single, allOf(contains('@Ayşe Test'), contains('10:00–12:30\t2 sa 30 dk')));
  });
}
