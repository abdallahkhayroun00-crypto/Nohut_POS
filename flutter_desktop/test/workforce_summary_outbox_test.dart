import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_workforce_summary.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/workforce.dart';

// Synthetic staff and hours only.
void main() {
  final now = DateTime.utc(2026, 12, 21, 13);
  Json state() => {...emptyPosState(),
    'employees': [{'id': 7, 'name': 'Demo Personel', 'role': 'Personel', 'active': true}],
    'shifts': <dynamic>[]};

  test('a Mesai change sends the recalculated weekly summary', () {
    final before = state();
    final after = state();
    (after['shifts'] as List).add({'id': 'w1', 'employeeId': 7, 'employeeName': 'Demo Personel',
      'start': instantOf('2026-12-15', '11:05').toIso8601String(),
      'end': instantOf('2026-12-15', '16:02').toIso8601String(), 'source': 'manual',
      'breakMinutes': 0, 'createdAt': '2026-12-21T10:00:00.000Z', 'updatedAt': '2026-12-21T10:00:00.000Z',
      'corrections': []});
    final changes = workforceSummaryChanges(before, after, now: now);
    expect(changes.single.entityType, 'workforceSummaries');
    final rows = asMaps((changes.single.row as Map)['rows']);
    final week = rows.firstWhere((r) => r['weekStart'] == '2026-12-14');
    expect(week['workedMinutes'], 4 * 60 + 57);
  });

  test('unrelated changes send nothing', () {
    final a = state(), b = state()..['tables'] = [];
    expect(workforceSummaryChanges(a, b, now: now), isEmpty);
  });

  test('after an upgrade the first write sends the summary once, then only changes', () {
    final a = state(), b = state()..['tables'] = [];
    final (first, hash) = workforceSummaryOutbox(a, b, now: now);
    expect(first.single.entityType, 'workforceSummaries');
    expect(hash, isNotNull);
    final (again, none) = workforceSummaryOutbox(a, b, lastSent: hash, now: now);
    expect(again, isEmpty);
    expect(none, isNull);
    final c = state()..['employees'] = [...asMaps(a['employees']), {'id': 8, 'name': 'Demo İki', 'active': true}];
    final (changed, newHash) = workforceSummaryOutbox(a, c, lastSent: hash, now: now);
    expect(changed, hasLength(1));
    expect(newHash, isNot(hash));
  });
}
