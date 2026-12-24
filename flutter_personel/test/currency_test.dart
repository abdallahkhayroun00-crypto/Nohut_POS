// Synthetic rates only; no request leaves the test.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/currency.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  var now = DateTime.utc(2026, 12, 24, 8);
  final asked = <Uri>[];
  CurrencyChoice make({Object? eur = 50.0, Object? mad = 4.8, int status = 200}) => CurrencyChoice(now: () => now, client: () => MockClient((r) async {
    asked.add(r.url);
    return http.Response(jsonEncode({'date': '2026-12-23', 'rate': r.url.path.contains('eur') ? eur : mad}), status);
  }));

  test('lira asks nobody; another currency asks once, sends only the codes, and is kept', () async {
    asked.clear();
    final c = make();
    await c.load();
    expect((c.text(460000), asked.length), ('4.600,00 ₺', 0));
    await c.pick('EUR');
    expect(c.text(460000), '92,00 €');
    expect(c.rates['EUR']!.date, '2026-12-23');
    expect(asked.map((u) => '$u').toSet(), {'https://api.frankfurter.dev/v2/rate/eur/try', 'https://api.frankfurter.dev/v2/rate/mad/try'});
    await c.pick('MAD');
    expect((c.text(460000), asked.length), ('958,33 MAD', 2));

    // The next start remembers it; a quarter of an hour later a new rate is taken.
    final again = make(mad: 5.0);
    await again.load();
    expect((again.text(460000), asked.length), ('958,33 MAD', 2));
    now = now.add(const Duration(minutes: 15));
    final later = make(mad: 5.0);
    await later.load();
    expect((later.text(460000), asked.length), ('920,00 MAD', 4));
  });

  test('no rate or a broken one: the sums stay in lira', () async {
    for (final c in [make(status: 503), make(eur: 0, mad: 0), make(eur: 'x', mad: null), make(eur: 0.02, mad: 0.2)]) {
      FlutterSecureStorage.setMockInitialValues({});
      await c.load();
      await c.pick('EUR');
      expect((c.text(100), c.failed, c.shown), ('1,00 ₺', true, 'TRY'));
    }
  });
}
