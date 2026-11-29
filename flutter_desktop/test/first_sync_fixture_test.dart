// Writes a REAL first-sync snapshot (Dart projection + typed chain) to the
// file named by NOHUT_FIRST_SYNC_FIXTURE so that supabase/ci/first_sync_fixture_check.sql
// can push it through the real SQL contract (cross-language hashes, typed
// appliers). Skipped when the variable is not set. Synthetic data only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_finance_serializer.dart';
import 'package:nohut_falafel_desktop/first_sync.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/sync_outbox.dart';

void main() {
  final target = Platform.environment['NOHUT_FIRST_SYNC_FIXTURE'];
  test('write first-sync fixture', skip: target == null ? 'NOHUT_FIRST_SYNC_FIXTURE not set' : false, () async {
    final dir = Directory.systemTemp.createTempSync('nohut-fixture');
    final store = PosStore(databaseFile: '${dir.path}/db.sqlite3');
    try {
      final s = store.read().data;
      s['employees'] = [
        {'id': 1, 'name': 'Sentetik Çalışan Şükrü', 'role': 'Yönetici', 'active': true},
        {'id': 2, 'name': 'Sentetik İkinci', 'role': 'Personel', 'active': true},
      ];
      s['localMenu'] = [
        {'id': 0, 'name': 'Çiğ Köfte Dürüm İkili', 'category': 'wrap', 'price': 140, 'active': true},
        {'id': 1, 'name': 'Ayran', 'category': 'drink', 'price': 35, 'active': true},
      ];
      expect(store.replace(s, store.read().revision).ok, true);
      enableOutbox(store.authDatabase);
      for (var n = 0; n < 3; n++) {
        final snap = store.read();
        final order = newLocalOrder(
          state: snap.data,
          source: n == 0 ? 'Gel-Al' : 'Masa',
          table: n == 0 ? null : n,
          pickupChannel: 'Telefon',
          customer: n == 0 ? {'name': 'Sentetik Müşteri', 'phone': '05550001122', 'time': '18:30'} : null,
          productLines: [
            {'productId': 0, 'name': 'Çiğ Köfte Dürüm İkili', 'qty': 2, 'price': 140, 'removed': <String>['soğan'], 'note': 'acısız'},
            {'productId': 1, 'name': 'Ayran', 'qty': 1, 'price': 35, 'removed': <String>[], 'note': ''},
          ],
        );
        if (n == 0) recordPayment(order, 31500, 'Kart');
        if (n == 1) recordPayment(order, 10000, 'Nakit', receivedCents: 10000);
        expect(store.replace(snap.data, snap.revision).ok, true);
      }
      final snapshot = await buildFirstSyncSnapshot(store, CloudIdentityMap(store.authDatabase), maxEvents: 3);
      File(target!).writeAsStringSync(jsonEncode({
        'manifest': snapshot.manifest,
        'manifest_sha256': snapshot.manifestSha256,
        'batches': [for (final b in snapshot.batches) {'batch_id': b.batchId, 'category': b.category, 'events': b.events, 'sha256': b.sha256}],
      }));
      expect(snapshot.eventCount, greaterThan(3));
    } finally {
      store.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
