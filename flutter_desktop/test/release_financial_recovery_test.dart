// Independent release regression: synthetic data, no printer/provider/network.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/backup_container.dart';
import 'package:nohut_falafel_desktop/operations.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/sync_outbox.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    '240 varied odd-kurus split bills conserve tender, change and refunds',
    () {
      final random = Random(20261129);
      for (var run = 0; run < 240; run++) {
        final unit = 101 + random.nextInt(99999), qty = 1 + random.nextInt(5);
        final total = unit * qty;
        final state = emptyPosState();
        final order = newLocalOrder(
          state: state,
          source: 'Masa',
          table: 1,
          productLines: [
            {
              'productId': 0,
              'name': 'Synthetic item',
              'price': unit / 100,
              'qty': qty,
              'removed': <String>[],
              'note': '',
            },
          ],
        );
        splitEqually(order, 2 + random.nextInt(7));
        var collected = 0, tender = 0, change = 0;
        for (final guest in asMaps(order['guestChecks'])) {
          final id = guest['id'] as int, share = guestBalance(order, id);
          // Partial cash first, then mixed cash/card on the exact remainder.
          final partial = share ~/ 3;
          if (partial > 0) {
            recordPayment(
              order,
              partial,
              'Nakit',
              guestId: id,
              receivedCents: partial + 17,
            );
            collected += partial;
            tender += partial + 17;
            change += 17;
          }
          final remaining = share - partial, cash = remaining ~/ 2;
          recordMixedPayment(
            order,
            remaining,
            cash,
            guestId: id,
            receivedCents: cash + 23,
          );
          collected += remaining;
          tender += remaining + 23;
          change += 23;
          expect(guestBalance(order, id), 0, reason: 'case $run guest $id');
        }
        expect(collected, total);
        expect(tender - change, total);
        expect(orderPaidCents(order), total);
        expect(orderDueCents(order), 0);
        final payments = asMaps(order['payments']);
        expect(payments.fold<int>(0, (n, p) => n + cents(p['change'])), change);
        // Refund each original component independently; guests reopen by precisely
        // the refunded sum, with every original row retained for audit.
        var refunded = 0;
        for (var index = 0; index < payments.length; index++) {
          final amount = cents(payments[index]['amount']);
          final refund = amount ~/ 2;
          if (refund > 0) {
            refundPayment(order, index, refund, 'Synthetic partial refund');
            refunded += refund;
          }
        }
        expect(orderPaidCents(order), total - refunded);
        expect(orderDueCents(order), refunded);
        expect(
          asMaps(
            order['guestChecks'],
          ).fold<int>(0, (n, g) => n + guestBalance(order, g['id'] as int)),
          refunded,
        );
        expect(asMaps(order['payments']), hasLength(payments.length));
        final before = jsonEncode(order);
        expect(
          () => refundPayment(order, 0, total + 1, 'Invalid excess'),
          throwsFormatException,
        );
        expect(
          jsonEncode(order),
          before,
          reason: 'refusal must not alter history',
        );
      }
    },
  );

  test(
    'uncheckpointed legacy WAL survives upgrade and encrypted recovery with receipts',
    () async {
      final root = Directory.systemTemp.createTempSync(
        'nohut-release-recovery-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final source = '${root.path}/source.sqlite3';
      final legacy = sqlite3.open(source);
      legacy.execute('PRAGMA journal_mode=WAL');
      legacy.execute('PRAGMA wal_autocheckpoint=0');
      legacy.execute(
        'CREATE TABLE state_snapshot(id INTEGER PRIMARY KEY, revision INTEGER NOT NULL, payload TEXT NOT NULL, updated_at TEXT NOT NULL)',
      );
      legacy.execute(
        'CREATE TABLE command_receipts(request_id TEXT PRIMARY KEY,payload TEXT NOT NULL,result TEXT NOT NULL)',
      );
      legacy.execute(
        'CREATE TABLE deleted_requests(request_id TEXT PRIMARY KEY)',
      );
      final state = emptyPosState();
      final order = newLocalOrder(
        state: state,
        source: 'Masa',
        table: 1,
        productLines: [
          {
            'productId': 0,
            'name': 'Synthetic historical item',
            'price': 123.47,
            'qty': 3,
            'removed': <String>[],
            'note': '',
          },
        ],
      );
      recordPayment(order, 10001, 'Nakit', receivedCents: 12000);
      recordMixedPayment(order, 27040, 7001, receivedCents: 8000);
      refundPayment(order, 1, 301, 'Synthetic historical refund');
      const receipt = '{"ok":true,"orderId":1200}';
      legacy.execute('INSERT INTO state_snapshot VALUES(1,42,?,?)', [
        jsonEncode(state),
        '2026-11-20T10:00:00Z',
      ]);
      legacy.execute('INSERT INTO command_receipts VALUES(?,?,?)', [
        'synthetic-paid-request',
        '{"action":"pay"}',
        receipt,
      ]);
      legacy.execute(
        "INSERT INTO deleted_requests VALUES('synthetic-deleted-request')",
      );
      expect(File('$source-wal').lengthSync(), greaterThan(0));
      // Keep the writer open while the upgraded application reads committed WAL.
      final store = PosStore(databaseFile: source);
    legacy.close();
      try {
        expect(store.normalized, true, reason: store.migrationError);
        final persisted = asMaps(store.read().data['orders']).single;
        expect(orderTotalCents(persisted), 37041);
        expect(orderPaidCents(persisted), 36740);
        expect(orderDueCents(persisted), 301);
        expect(
          store.authDatabase
              .select('SELECT result FROM command_receipts')
              .single['result'],
          receipt,
        );
        final key = RecoveryKey.generate(Random(29));
        final container = BackupContainer(
          kdf: const BackupKdf(memoryKiB: 19456, iterations: 1),
        );
        final backup = await container.create(
          store,
          Directory('${root.path}/backups'),
          recoveryKey: key,
        );
        final target = '${root.path}/isolated-recovered.sqlite3';
        final restore = RestoreManager(target);
        await restore.stage(
          backup.file,
          recoveryKey: key,
          confirmedBy: 'Synthetic QA',
          container: container,
        );
        expect(restore.applyPending().applied, true);
        final recovered = PosStore(databaseFile: target);
        try {
          final restored = asMaps(recovered.read().data['orders']).single;
          expect(restored['payments'], persisted['payments']);
          expect(restored['batches'], persisted['batches']);
          expect(orderPaidCents(restored), 36740);
          expect(
            recovered.authDatabase
                .select('SELECT result FROM command_receipts')
                .single['result'],
            receipt,
          );
          expect(
            recovered.authDatabase
                .select('SELECT request_id FROM deleted_requests')
                .single['request_id'],
            'synthetic-deleted-request',
          );
          expect(recovered.remoteExecutionAllowed, false);
          expect(syncStateValue(recovered.authDatabase, 'sync_stopped'), '1');
        } finally {
          recovered.dispose();
        }
      } finally {
        store.dispose();
      }
    },
  );
}
