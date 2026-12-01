import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/remote_windows_payroll.dart';

void main() {
  testWidgets('payroll preserves partial balance, historical status and payment method', (tester) async {
    await tester.pumpWidget(MaterialApp(home: RemoteWindowsPayroll(load: (_) async => {
      'ok': true, 'weekStart': '2026-11-23',
      'syncMeta': {'stale': true, 'sourceRevision': 17},
      'rows': [{'name': 'Synthetic employee', 'minutes': 1200,
        'financialStatus': 'Kısmen Ödendi', 'earnedCents': 200000,
        'paidCents': 120000, 'remainingCents': 80000, 'advanceCents': 0}],
      'payments': [{'employeeName': 'Synthetic employee', 'kind': 'Ödeme',
        'method': 'Karma', 'cashCents': 40000, 'bankCents': 80000,
        'amountCents': 120000, 'paidOn': '2026-11-30'}],
    })));
    await tester.pumpAndSettle();
    expect(find.textContaining('Kısmen Ödendi'), findsOneWidget);
    expect(find.textContaining('Kalan: 800.00 ₺'), findsOneWidget);
    expect(find.textContaining('güncelliği doğrulanmadı'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('Karma'), 100);
    expect(find.textContaining('Karma'), findsOneWidget);
  });

  testWidgets('different week response does not display previous payroll', (tester) async {
    final asked = <String?>[];
    await tester.pumpWidget(MaterialApp(home: RemoteWindowsPayroll(load: (week) async {
      asked.add(week);
      return {'ok': true, 'weekStart': '2026-11-23',
        'rows': [{'name': 'Old week only'}], 'payments': []};
    })));
    await tester.pumpAndSettle();
    expect(find.text('Old week only'), findsOneWidget);
    await tester.tap(find.text('Önceki hafta'));
    await tester.pumpAndSettle();
    expect(asked, [null, '2026-11-16']);
    expect(find.text('Old week only'), findsNothing);
    expect(find.text('Maaş haftası doğrulanamadı.'), findsOneWidget);
  });
}
