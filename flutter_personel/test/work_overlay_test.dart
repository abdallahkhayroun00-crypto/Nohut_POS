// Mesai / Vardiya written while Nohut POS is off (owner 2026-12-22) are
// listed at once, can be corrected, and never appear twice.
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/work_overlay.dart';

Json week() => {
  'weekStart': '2026-12-21',
  'work': [{'id': 's1', 'updatedAt': '2026-12-21T15:59:33.432102+00:00', 'start': '2026-12-21T08:32:00+00:00', 'end': null,
    'source': 'manual', 'breakMinutes': 0, 'note': null, 'voided': false}],
  'plans': [{'id': 'p1', 'updatedAt': '2026-12-20T10:00:00Z', 'date': '2026-12-23', 'start': '10:00', 'end': '18:00',
    'endsNextDay': false, 'dayOff': false, 'breakMinutes': 0, 'note': null, 'cancelled': false}],
  'status': {'submission': 'Taslak', 'plannedMinutes': 480},
};
Json write(String id, Map<String, Object?> payload, {String state = 'pending', String at = '2026-12-21T19:34:31.539281+00:00', String? message}) =>
    {'requestId': id, 'issuedAt': at, 'state': state, 'payload': payload, 'message': message};
List<Json> of(Json w, String k) => (w[k] as List).cast<Json>();

void main() {
  test('the owner’s Çıkış 22:35, sent two minutes after the POS went off', () {
    final w = overlayWork(week(), [write('r1', {'action': 'work_save', 'id': 's1',
      'expectedUpdatedAt': '2026-12-21T15:59:33.432102+00:00', 'date': '2026-12-21', 'start': '11:32', 'end': '22:35'})]);
    final x = of(w, 'work').single;
    expect(x['end'], '2026-12-21T19:35:00.000Z');
    expect(x['waiting'], true);
    expect(x['updatedAt'], '2026-12-21T19:34:31.539281+00:00');
  });

  test('Giriş then Çıkış, both waiting; the end after midnight is the next day', () {
    final w = overlayWork(week()..['work'] = [], [
      write('a', {'action': 'work_save', 'date': '2026-12-22', 'start': '17:00', 'end': ''}, at: '2026-12-22T14:00:01Z'),
      write('b', {'action': 'work_save', 'id': 'mw_a', 'expectedUpdatedAt': '2026-12-22T14:00:01Z',
        'date': '2026-12-22', 'start': '17:00', 'end': '00:30'}, at: '2026-12-22T21:30:00Z'),
    ]);
    expect(of(w, 'work').single, allOf(containsPair('id', 'mw_a'), containsPair('end', '2026-12-22T21:30:00.000Z')));
  });

  test('a saved write the cloud already has is not added again, a newer row is not undone', () {
    final base = week();
    of(base, 'work').add({'id': 'mw_a', 'updatedAt': '2026-12-21T20:00:00Z', 'start': '2026-12-22T07:00:00Z',
      'end': '2026-12-22T09:00:00Z', 'source': 'manual', 'breakMinutes': 0, 'voided': false});
    final w = overlayWork(base, [write('a', {'action': 'work_save', 'date': '2026-12-22', 'start': '10:00', 'end': '11:00'}, state: 'confirmed'),
      write('c', {'action': 'work_save', 'id': 'mw_a', 'date': '2026-12-22', 'start': '10:00', 'end': '11:00'}, state: 'confirmed')]);
    expect(of(w, 'work'), hasLength(2));
    expect(of(w, 'work').last['end'], '2026-12-22T09:00:00Z');
  });

  test('Vardiya: add with repeat, edit, cancel, copy; planned hours follow', () {
    final w = overlayWork(week(), [
      write('v', {'action': 'plan_save', 'date': '2026-12-17', 'start': '18:00', 'end': '02:00', 'dayOff': false, 'repeatWeeks': 1}),
      write('e', {'action': 'plan_save', 'id': 'p1', 'date': '2026-12-25', 'start': '12:00', 'end': '16:00', 'dayOff': false}),
      write('k', {'action': 'plan_copy_week', 'fromWeekStart': '2026-12-14', 'toWeekStart': '2026-12-21'}),
    ], previous: [{'id': 'old', 'date': '2026-12-19', 'start': '10:00', 'end': '11:00', 'dayOff': false, 'breakMinutes': 0},
      {'id': 'old2', 'date': '2026-12-17', 'start': '10:00', 'end': '11:00', 'dayOff': false, 'breakMinutes': 0}]);
    expect([for (final p in of(w, 'plans')) '${p['id']} ${p['date']}'],
        ['vp_v_1 2026-12-24', 'p1 2026-12-25', 'copy_2026-12-26 2026-12-26']);
    expect(of(w, 'plans').last['locked'], true);
    expect((w['status'] as Map)['plannedMinutes'], 480 + 240 + 60);
    final none = overlayWork(week(), [write('x', {'action': 'plan_cancel', 'id': 'p1'})]);
    expect(of(none, 'plans'), isEmpty);
  });

  test('a refusal is listed with its reason and changes no hours', () {
    final w = overlayWork(week(), [write('r', {'action': 'work_save', 'id': 's1', 'date': '2026-12-21', 'start': '11:32', 'end': '22:35'},
        state: 'conflict', message: 'Kayıt değişti')]);
    expect(of(w, 'work').single['end'], null);
    expect(of(w, 'failed').single['message'], 'Kayıt değişti');
  });

  test('overlaps are said before sending; own record and İzinli are not', () {
    final now = DateTime.utc(2026, 12, 21, 19);
    Json c(String a, String d, String s, String e, [String? id]) => {'action': a, 'date': d, 'start': s, 'end': e, 'id': ?id};
    expect(overlapIn(week(), c('work_save', '2026-12-21', '20:00', '21:00'), now: now), isNotNull);
    expect(overlapIn(week(), c('work_save', '2026-12-21', '11:32', '22:35', 's1'), now: now), null);
    expect(overlapIn(week(), c('work_save', '2026-12-21', '09:00', '11:30'), now: now), null);
    expect(overlapIn(week(), c('plan_save', '2026-12-23', '17:00', '20:00'), now: now), contains('2026-12-23'));
    expect(overlapIn(week(), {...c('plan_save', '2026-12-23', '', ''), 'dayOff': true}, now: now), null);
  });
}
