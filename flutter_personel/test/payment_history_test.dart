import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/payment_history.dart';
import 'package:nohut_personel/pos_api.dart' show Json;

Json row(String date, int amount, {String? id, String kind = 'Ödeme'}) => {
  if (id != null) 'id': id,
  'paidOn': date, 'weekStart': '2026-12-07', 'amountCents': amount,
  'kind': kind, 'method': 'Havale/EFT',
};

PaymentHistory buildReport(List<Json> records, {List<Json> pending = const []}) =>
  PaymentHistory.fromMoney({'status': 'ok', 'payments': records, 'received': pending},
      team: false, employeeId: 'synthetic', from: '2026-12-01', to: '2026-12-31', today: '2027-01-01');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('payment dates, corrections and monthly sums reflect records, not earnings', () {
    final report = buildReport([
      row('2026-11-30', 100000), row('2026-12-07', 90000, id: 'a'),
      row('2026-12-14', 30000, kind: 'Avans'), row('2026-12-21', -90000, id: 'b'),
      row('2026-12-28', 110000), row('2027-01-01', 200000),
    ]);
    expect(report.records.length, 4);
    expect(report.total, 140000);
    expect(report.months, {'2026-12': 140000});
    expect(paymentTry(-90000), '-900,00 TL');
  });
  test('pending corrections and duplicate known IDs cannot be exported', () {
    expect(() => buildReport([row('2026-12-07', 90000)], pending: [{'state': 'processing'}]), throwsFormatException);
    expect(() => buildReport([row('2026-12-07', 90000, id: 'a'), row('2026-12-07', 90000, id: 'a')]), throwsFormatException);
  });
  test('invalid source and future dates fail closed', () {
    expect(() => buildReport([row('2026-12-32', 90000)]), throwsFormatException);
    expect(() => PaymentHistory.fromMoney({'status': 'ok', 'payments': [], 'received': []},
        team: false, employeeId: 'synthetic', from: '2026-12-01', to: '2027-01-02', today: '2027-01-01'), throwsFormatException);
  });
  test('bilingual A4 PDF uses synthetic header only', () async {
    final bytes = await paymentHistoryPdf(buildReport([row('2026-12-07', 90000)]),
      employee: 'Ayşe Örnek', from: '2026-12-01', to: '2026-12-31', prepared: '2027-01-01',
      business: 'Örnek İşletme', issuer: 'Örnek Kişi', address: 'Örnek Mahallesi',
      taxOffice: 'Örnek', taxId: '', employeeIdentity: '');
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    final raw = String.fromCharCodes(bytes);
    final media = RegExp(r'/MediaBox\s*\[\s*0 0 ([\d.]+) ([\d.]+)').firstMatch(raw)!;
    expect(double.parse(media[1]!), closeTo(595.28, .1));
    expect(double.parse(media[2]!), closeTo(841.89, .1));
    expect(RegExp(r'/Type\s*/Page\b').allMatches(raw).length, 1);
    final out = Platform.environment['NOHUT_RENDER_DIR'];
    if (out != null) File('$out/payment-history.pdf').writeAsBytesSync(bytes);
  });
  test('branded layout supports many recorded payments and long employer details', () async {
    final report = buildReport([for (var i = 0; i < 80; i++) row('2026-12-07', 100000, id: 'test-$i')]);
    final bytes = await paymentHistoryPdf(report,
      employee: 'Ayşe Örnek', from: '2026-12-01', to: '2026-12-31', prepared: '2027-01-01',
      business: 'Örnek İşletme', issuer: 'Örnek Kişi', address: List.filled(10, 'Örnek Mahallesi').join(' '),
      taxOffice: 'Örnek', taxId: '00000000000', employeeIdentity: '00000000000', centralHeader: true);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length, greaterThan(1));
    expect(report.total, 8000000);
  });
}
