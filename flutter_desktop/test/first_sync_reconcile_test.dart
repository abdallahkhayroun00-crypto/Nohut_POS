import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/first_sync_reconcile.dart';
import 'package:nohut_falafel_desktop/initial_sync.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Database db;
  setUp(() {
    db = sqlite3.openInMemory();
    createInitialSyncTables(db);
    for (final (id, cat, n, h) in [('b1', 'typed_order', 5, 'aa'), ('b2', 'employees', 2, 'bb')]) {
      db.execute('INSERT INTO initial_sync_batches(migration_id,ordinal,batch_id,category,item_count,body_sha256,events_json) VALUES(?,?,?,?,?,?,?)',
          ['m1', id == 'b1' ? 0 : 1, id, cat, n, h, '[]']);
    }
  });
  tearDown(() => db.dispose());

  Map<String, Object?> cloud(List<Map<String, Object?>> b, {String status = 'active'}) => {'status': status, 'batches': b};
  Map<String, Object?> b(String id, String cat, int n, String h) => {'batch_id': id, 'category': cat, 'item_count': n, 'body_sha256': h};

  test('identical counts and digests reconcile', () {
    final r = reconcileFirstSync(db, 'm1', cloud([b('b1', 'typed_order', 5, 'aa'), b('b2', 'employees', 2, 'bb')]));
    expect(r.ok, true);
    expect(r.localItems, 7);
  });
  test('missing, extra and altered batches are all reported; not-active is never ok', () {
    final r = reconcileFirstSync(db, 'm1', cloud([b('b1', 'typed_order', 5, 'XX'), b('b9', 'x', 1, 'cc')]));
    expect(r.ok, false);
    expect(r.mismatched, ['b1']);
    expect(r.missingInCloud, ['b2']);
    expect(r.unexpectedInCloud, ['b9']);
    expect(reconcileFirstSync(db, 'm1', cloud([b('b1', 'typed_order', 5, 'aa'), b('b2', 'employees', 2, 'bb')], status: 'verifying')).ok, false);
    expect(reconcileFirstSync(db, 'm1', {'exists': false}).ok, false);
  });
}
