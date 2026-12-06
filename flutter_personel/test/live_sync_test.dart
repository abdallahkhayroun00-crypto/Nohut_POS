import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/live_sync.dart';

void main() {
  test('baseline does not reload; changed topics do; unchanged is quiet', () async {
    var marks = {'sales': '1', 'finance': '1'};
    final got = <Set<String>>[];
    final s = LiveSync(read: () async => marks, onChange: got.add);
    await s.tick();
    expect(got, isEmpty);
    expect(s.status, LiveStatus.live);
    await s.tick();
    expect(got, isEmpty);
    marks = {'sales': '2', 'finance': '1'};
    await s.tick();
    expect(got, [{'sales'}]);
  });

  test('failure backs off, then one full reconcile on recovery', () async {
    var fail = false;
    final got = <Set<String>>[];
    final s = LiveSync(read: () async {
      if (fail) throw Exception('offline');
      return {'sales': '1'};
    }, onChange: got.add);
    await s.tick();
    fail = true;
    await s.tick();
    expect(s.status, LiveStatus.retrying);
    expect(s.delay, const Duration(seconds: 8));
    expect(s.label(), contains('Bağlantı yok'));
    await s.tick();
    expect(s.delay, const Duration(seconds: 16));
    for (var i = 0; i < 8; i++) { await s.tick(); }
    expect(s.delay, const Duration(seconds: 60));
    fail = false;
    await s.tick();
    expect(got, [{'*'}]);
    expect(s.delay, const Duration(seconds: 4));
    expect(s.label(), startsWith('Canlı'));
  });
}
