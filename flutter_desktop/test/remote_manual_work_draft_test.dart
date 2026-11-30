import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/remote_manual_work_draft.dart';

void main() {
  final now = DateTime.utc(2026, 12, 1, 12);
  int check(String date, String start, String end, int pause) =>
      RemoteManualWorkDraft(date: date, start: start, end: end,
        breakMinutes: pause).validate(now: now);

  test('manual Mesai subtracts break and handles midnight in Istanbul', () {
    expect(check('2026-11-30', '10:45', '16:00', 15), 300);
    expect(check('2026-11-30', '20:00', '01:00', 30), 270);
  });
  test('invalid dates, times, duration and breaks are refused', () {
    for (final input in [
      ('2026-11-31', '10:00', '12:00', 0),
      ('2026-11-30', '24:00', '12:00', 0),
      ('2026-11-30', '10:00', '10:00', 0),
      ('2026-11-30', '00:00', '17:00', 0),
      ('2026-11-30', '10:00', '12:00', 120),
      ('2026-11-30', '10:00', '12:00', -1),
    ]) {
      expect(() => check(input.$1, input.$2, input.$3, input.$4),
        throwsFormatException);
    }
  });
  test('future work and excessively old work are refused', () {
    expect(() => check('2026-12-01', '14:00', '16:00', 0), throwsFormatException);
    expect(() => check('2024-11-30', '10:00', '12:00', 0), throwsFormatException);
    expect(check('2026-12-01', '14:00', '15:05', 0), 65);
  });
}
