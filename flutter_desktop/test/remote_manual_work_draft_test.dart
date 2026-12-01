import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/remote_manual_work_draft.dart';

void main() {
  final now = DateTime.utc(2026, 12, 1, 12);
  int check(String date, String start, String end) =>
      RemoteManualWorkDraft(date: date, start: start, end: end).validate(now: now);

  test('manual Mesai counts full interval and handles midnight in Istanbul', () {
    expect(check('2026-11-30', '10:45', '16:00'), 315);
    expect(check('2026-11-30', '20:00', '01:00'), 300);
    expect(check('2026-11-30', '05:00', '23:00'), 1080);
  });
  test('invalid dates and times are refused', () {
    for (final input in [
      ('2026-11-31', '10:00', '12:00'),
      ('2026-11-30', '24:00', '12:00'),
    ]) {
      expect(() => check(input.$1, input.$2, input.$3),
        throwsFormatException);
    }
  });
  test('future work and excessively old work are refused', () {
    expect(() => check('2026-12-01', '14:00', '16:00'), throwsFormatException);
    expect(() => check('2024-11-30', '10:00', '12:00'), throwsFormatException);
    expect(check('2026-12-01', '14:00', '15:05'), 65);
  });
}
