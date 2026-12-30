// Phase 5: remote commands executed by the Windows authority (spec §11.2,
// §20.3, §22.3). Synthetic data only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/finance_logic.dart';
import 'package:nohut_falafel_desktop/permission_catalogue.g.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/remote_commands.dart';

Json state() => {
  ...emptyPosState(),
  'localMenu': [
    {'id': 0, 'name': 'Falafel', 'category': 'wrap', 'price': 140},
  ],
  'settings': {'autoPrint': false},
};

final t0 = DateTime.utc(2026, 11, 27, 12);

Map<String, dynamic> envelope(
  String type,
  Map<String, dynamic> payload, {
  String id = 'cmd_00000001',
  String client = 'personel',
  int employeeId = 2,
  bool owner = false,
  List<String> grants = const ['orders.create', 'payments.take', 'orders.move', 'orders.release'],
  DateTime? issued,
  Duration ttl = const Duration(minutes: 10),
  String? hash,
}) {
  final at = issued ?? t0;
  return {
    'request_id': id,
    'action_type': type,
    'client': client,
    'actor': {'employee_id': employeeId, 'is_owner': owner, 'grants': grants, 'permission_version': 1},
    'issued_at': at.toIso8601String(),
    'expires_at': at.add(ttl).toIso8601String(),
    'payload': payload,
    'payload_sha256': hash ?? payloadSha256(payload),
  };
}

void main() {
  late Directory dir;
  late PosStore store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('nohut-remote');
    store = PosStore(databaseFile: '${dir.path}/db');
    expect(store.replace(state(), store.read().revision).ok, true);
  });
  tearDown(() {
    store.dispose();
    dir.deleteSync(recursive: true);
  });

  Map<String, dynamic> newOrder({int table = 1}) => {
    'expectedRevision': store.read().revision,
    'source': 'Masa',
    'table': table,
    'lines': [
      {'productId': 0, 'qty': 2, 'removed': <String>[], 'note': '', 'expectedPriceCents': 14000},
    ],
  };

  RemoteCommandResult run(Map<String, dynamic> e, {DateTime? now}) =>
      executeRemoteCommand(store, e, now: now ?? t0.add(const Duration(seconds: 5)));

  group('manual workforce cloud candidate', () {
    setUp(() {
      final s = state();
      s['employees'] = [
        {'id': 2, 'name': 'Synthetic A', 'active': true},
        {'id': 3, 'name': 'Synthetic B', 'active': true},
      ];
      expect(store.replace(s, store.read().revision).ok, true);
    });
    Map<String, dynamic> work() => {
      'action': 'work_save', 'date': '2026-11-26', 'start': '05:00', 'end': '23:00',
    };
    Map<String, dynamic> plan() => {
      'action': 'plan_save', 'date': '2026-11-28', 'start': '05:00', 'end': '23:00',
    };
    Map<String, dynamic> cmd(String type, Map<String, dynamic> payload,
      {String id = 'cmd_manual_0001', int employeeId = 2}) =>
      envelope(type, payload, id: id, employeeId: employeeId, grants: const ['shifts.self']);

    test('manual work commits once, replay returns receipt, only actor owns it', () {
      final e = cmd('work_save', work());
      expect(run(e).outcome, CommandOutcome.confirmed);
      final row = asMaps(store.read().data['shifts']).single;
      expect(row['employeeId'], 2);
      expect(row['breakMinutes'], 0);
      expect(row['source'], 'manual');
      expect(run(e, now: t0.add(const Duration(hours: 1))).outcome, CommandOutcome.confirmed);
      expect(asMaps(store.read().data['shifts']), hasLength(1));
      expect(run(cmd('work_save', {...work(), 'id': row['id'], 'expectedUpdatedAt': row['updatedAt']},
        id: 'cmd_manual_0002', employeeId: 3)).outcome, CommandOutcome.conflict);
    });

    test('Mesai sent while this computer was off is saved when it opens (owner 2026-12-21)', () {
      final start = cmd('work_save', {'action': 'work_save', 'date': '2026-11-27', 'start': '05:00', 'end': ''});
      final issued = DateTime.parse('${start['issued_at']}');
      Map<String, dynamic> late(Map<String, dynamic> e, [int minutes = 0]) => {...e,
          'issued_at': issued.add(Duration(minutes: minutes)).toIso8601String(),
          'expires_at': issued.add(const Duration(days: 7)).toIso8601String()};
      final opened = issued.add(const Duration(hours: 20));
      // Opened the next day: "only today without Bitiş" is judged at the tap.
      expect(run(late(start), now: opened).outcome, CommandOutcome.confirmed);
      final row = asMaps(store.read().data['shifts']).single;
      // The phone already knew this id and version and wrote Çıkış on it.
      expect(row['id'], 'mw_${start['request_id']}');
      expect(row['updatedAt'], issued.toIso8601String());
      final out = cmd('work_save', {'action': 'work_save', 'id': row['id'], 'expectedUpdatedAt': '${row['updatedAt']}'.replaceAll('Z', '+00:00'),
        'date': '2026-11-27', 'start': '05:00', 'end': '14:30'}, id: 'cmd_manual_0008');
      expect(run(late(out, 45), now: opened).outcome, CommandOutcome.confirmed);
      expect(asMaps(store.read().data['shifts']).single['end'], '2026-11-27T11:30:00.000Z');
      final p = late(cmd('plan_save', {...plan(), 'date': '2026-11-27'}, id: 'cmd_plan_late'));
      expect(run(p, now: opened).outcome, CommandOutcome.confirmed, reason: 'today when it was written');
      expect(asMaps(store.read().data['shiftPlans']).single['id'], 'vp_cmd_plan_late_0');
      expect(run(late(cmd('work_save', work(), id: 'cmd_manual_0009')), now: issued.add(const Duration(days: 8))).outcome,
          CommandOutcome.expired);
      // A table move never waits like this.
      expect(run(late(envelope('move_order', {'action': 'move'}, id: 'cmd_order_late')), now: issued.add(const Duration(hours: 1))).outcome,
          CommandOutcome.expired);
    });

    test('plan is not attendance; forged actor and absent grant are refused', () {
      expect(run(cmd('plan_save', {...plan(), 'employeeId': 3})).outcome, CommandOutcome.rejected);
      expect(run(envelope('work_save', work())).code, 'forbidden');
      expect(run(cmd('plan_save', plan(), id: 'cmd_plan_0001')).outcome, CommandOutcome.confirmed);
      final p = asMaps(store.read().data['shiftPlans']).single;
      expect(p['employeeId'], 2);
      expect(p['breakMinutes'], 0);
      expect(asMaps(store.read().data['shifts']), isEmpty);
    });

    test('the team plans for one another, never the past (owner 2026-12-24)', () {
      Map<String, dynamic> staff(String type, Map<String, dynamic> p, String id, {List<String> grants = const ['shifts.self'], String client = 'personel'}) =>
          envelope(type, p, id: id, grants: grants, client: client, ttl: const Duration(days: 7));
      final week = {...plan(), 'employeeId': 3, 'repeatWeeks': 4};
      expect(run(staff('staff_plan_save', {...week, 'date': '2026-11-20'}, 'cmd_staff_0001')).outcome, CommandOutcome.rejected);
      expect(run(staff('staff_plan_save', week, 'cmd_staff_0002', grants: const ['orders.create'])).code, 'forbidden');
      expect(run(staff('staff_plan_save', plan(), 'cmd_staff_0003')).code, 'invalid_request');
      expect(run(staff('staff_plan_save', week, 'cmd_staff_0004')).outcome, CommandOutcome.confirmed);
      final rows = asMaps(store.read().data['shiftPlans']);
      expect(rows.length, 5);
      expect(rows.map((p) => p['employeeId']).toSet(), {3});
      expect(rows.first['createdBy'], isNot(rows.first['employeeName']), reason: 'says who planned it');
      // A Yönetici changes what an employee planned.
      expect(run(staff('staff_plan_cancel', client: 'yonetici', {'action': 'plan_cancel', 'employeeId': 3, 'id': rows.first['id'],
          'expectedUpdatedAt': rows.first['updatedAt']}, 'cmd_staff_0005')).outcome, CommandOutcome.confirmed);
      expect(asMaps(store.read().data['shiftPlans']).where((p) => p['cancelled'] != true).length, 4);
    });

    test('cloud void, cancel, copy and week submit (owner 2026-12-20)', () {
      expect(run(cmd('work_save', work())).outcome, CommandOutcome.confirmed);
      final row = asMaps(store.read().data['shifts']).single;
      expect(run(cmd('week_submit', {'action': 'week_submit', 'weekStart': '2026-11-23'}, id: 'cmd_week_0001')).outcome,
          CommandOutcome.confirmed);
      expect(asMaps(store.read().data['timesheetWeeks']).single['employeeId'], 2);
      expect(run(cmd('work_void', {'action': 'work_void', 'id': row['id'], 'expectedUpdatedAt': row['updatedAt'],
          'reason': 'yanlış gün'}, id: 'cmd_void_0001')).outcome, CommandOutcome.confirmed);
      expect(asMaps(store.read().data['shifts']).single['voided'], true);
      expect(run(cmd('plan_save', plan(), id: 'cmd_plan_0002')).outcome, CommandOutcome.confirmed);
      final p = asMaps(store.read().data['shiftPlans']).single;
      expect(run(cmd('plan_copy_week', {'action': 'plan_copy_week', 'fromWeekStart': '2026-11-23',
          'toWeekStart': '2026-11-30'}, id: 'cmd_copy_0001')).outcome, CommandOutcome.confirmed);
      expect(run(cmd('plan_cancel', {'action': 'plan_cancel', 'id': p['id'], 'expectedUpdatedAt': p['updatedAt']},
          id: 'cmd_cancel_0001')).outcome, CommandOutcome.confirmed);
      // A smuggled field is refused before anything runs.
      expect(run(cmd('week_submit', {'action': 'week_submit', 'weekStart': '2026-11-23', 'employeeId': 3},
          id: 'cmd_week_0002')).outcome, CommandOutcome.rejected);
    });
  });

  group('own name and "Parayı aldım" from the phone (owner 2026-12-22)', () {
    setUp(() {
      final s = state();
      s['employees'] = [
        {'id': 2, 'name': 'Personel İki', 'role': 'Personel', 'active': true},
        {'id': 3, 'name': 'Personel Bir', 'role': 'Personel', 'active': true},
      ];
      expect(store.replace(s, store.read().revision).ok, true);
    });
    List payments() => (financeBook(store.read().data)['payrollPayments'] as List?) ?? const [];
    Map<String, dynamic> own(String type, Map<String, dynamic> p, String id) =>
        envelope(type, p, id: id, grants: const ['shifts.self'], ttl: const Duration(days: 7));
    Map<String, dynamic> got({int paid = 0, String method = 'Havale/EFT'}) => {'weekStart': '2026-11-16', 'paidOn': '2026-11-23',
      'method': method, 'kind': 'Ödeme', 'amountCents': 150000, 'expectedPaidCents': paid};

    test('corrects only their own name, still after days', () {
      final r = executeRemoteCommand(store, own('profile_name', {'name': '  Yeni   İsim '}, 'cmd_name_0001'), now: t0.add(const Duration(days: 3)));
      expect(r.outcome, CommandOutcome.confirmed);
      expect([for (final e in asMaps(store.read().data['employees'])) e['name']], ['Yeni İsim', 'Personel Bir']);
      expect(executeRemoteCommand(store, own('profile_name', {'name': 'personel bir'}, 'cmd_name_0002'), now: t0).outcome, CommandOutcome.rejected);
    });

    test('received pay is written once for the sender', () {
      final first = own('pay_received', got(), 'cmd_got_00001');
      for (var i = 0; i < 2; i++) {
        expect(executeRemoteCommand(store, first, now: t0).outcome, CommandOutcome.confirmed);
      }
      final row = payments().single as Map;
      expect([row['employeeId'], row['bankCents'], row['cashCents'], row['createdBy']], [2, 150000, 0, 'Personel İki (kendi bildirimi)']);
      // The manager wrote it too, or it was sent again: not counted twice.
      expect(executeRemoteCommand(store, own('pay_received', got(), 'cmd_got_00002'), now: t0).outcome, CommandOutcome.conflict);
      expect(executeRemoteCommand(store, own('pay_received', {...got(paid: 150000), 'employeeId': 3}, 'cmd_got_00003'), now: t0).outcome,
          CommandOutcome.rejected);
      expect(executeRemoteCommand(store, own('pay_received', got(paid: 150000, method: 'Kart'), 'cmd_got_00004'), now: t0).outcome,
          CommandOutcome.rejected);
      expect(payments(), hasLength(1));
    });

    test('the sender corrects or deletes only an own report; the history stays', () {
      int sum() => payments().fold(0, (n, p) => n + ((p as Map)['amountCents'] as int));
      const one = '11111111-1111-4111-8111-111111111111', two = '11111111-1111-4111-8111-111111111112';
      expect(executeRemoteCommand(store, own('pay_received', got(), one), now: t0).outcome, CommandOutcome.confirmed);
      final fixed = {...got(method: 'Nakit')..remove('expectedPaidCents'), 'amountCents': 100000, 'replaces': one};
      for (var i = 0; i < 2; i++) {
        expect(executeRemoteCommand(store, own('pay_received', fixed, two), now: t0).outcome, CommandOutcome.confirmed);
      }
      expect(payments(), hasLength(3));
      expect(sum(), 100000);
      // The first one is already corrected; a payment written by others is not theirs.
      expect(executeRemoteCommand(store, own('pay_received', fixed, 'cmd_got_00012'), now: t0).outcome, isNot(CommandOutcome.confirmed));
      expect(executeRemoteCommand(store, own('pay_received', {...fixed, 'replaces': 'baska'}, 'cmd_got_00013'), now: t0).outcome, CommandOutcome.rejected);
      expect(sum(), 100000);
      expect(executeRemoteCommand(store, own('pay_received', {...fixed, 'replaces': two, 'void': true}, 'cmd_got_00014'), now: t0).outcome,
          CommandOutcome.confirmed);
      expect(sum(), 0);
    });
  });

  group('owner payroll payment from Yönetici over the cloud', () {
    Map<String, dynamic> pay({int cash = 50000, String paidOn = '2026-11-27'}) => {
      'employeeId': 3, 'weekStart': '2026-11-23', 'paidOn': paidOn, 'method': 'Nakit',
      'cashCents': cash, 'bankCents': 0, 'expectedPaidCents': null,
    };
    setUp(() {
      final s = state();
      s['employees'] = [
        {'id': 2, 'name': 'Sahip', 'active': true},
        {'id': 3, 'name': 'Personel Bir', 'active': true, 'payType': 'hourly', 'payRateCents': 20000},
      ];
      expect(store.replace(s, store.read().revision).ok, true);
    });
    List payments() => (financeBook(store.read().data)['payrollPayments'] as List?) ?? const [];
    Map<String, dynamic> owner(Map<String, dynamic> p, {String id = 'cmd_pay_00000001'}) =>
        envelope('payroll_payment', p, id: id, client: 'yonetici', owner: true, grants: const ['payroll.manage']);

    test('is recorded once with the owner as the actor; a retry returns the same receipt', () {
      final r = run(owner(pay()));
      expect(r.outcome, CommandOutcome.confirmed);
      expect(payments(), hasLength(1));
      final again = run(owner(pay()));
      expect(again.outcome, CommandOutcome.confirmed);
      expect(payments(), hasLength(1), reason: 'same request id never records twice');
    });

    test('Personel can never record it, and a Yönetici without the grant is refused', () {
      final staff = run(envelope('payroll_payment', pay(), client: 'personel', grants: const ['payroll.manage']));
      expect(staff.outcome, CommandOutcome.rejected);
      final noGrant = run(envelope('payroll_payment', pay(), client: 'yonetici', grants: const ['orders.create']));
      expect(noGrant.outcome, CommandOutcome.rejected);
      expect(noGrant.code, 'forbidden');
      expect(payments(), isEmpty);
    });

    test('a future date or a bad amount is rejected without writing', () {
      expect(run(owner(pay(paidOn: '2099-01-01'))).outcome, CommandOutcome.rejected);
      expect(run(owner(pay(cash: 0), id: 'cmd_pay_00000002')).outcome, CommandOutcome.rejected);
      expect(payments(), isEmpty);
    });

  group('generic Finans write from Yönetici over the cloud', () {
    Map<String, dynamic> expense({int cents = 1500}) => {
      'action': 'other_create',
      'data': {'date': '2026-12-01', 'category': 'Diğer', 'name': 'Sentetik gider', 'amountCents': cents, 'paymentMethod': 'Nakit'},
    };
    Map<String, dynamic> fin(Map<String, dynamic> p, {String id = 'cmd_fin_00000001', List<String> grants = const ['finance.edit'], String client = 'yonetici'}) =>
        envelope('finance_write', p, id: id, client: client, owner: false, grants: grants);
    setUp(() {
      final s = state();
      s['employees'] = [{'id': 2, 'name': 'Sahip', 'active': true}, {'id': 3, 'name': 'Personel Bir', 'active': true}];
      expect(store.replace(s, store.read().revision).ok, true);
    });
    List others() => financeRows(store.read().data, 'other');

    test('is recorded once; a retry with the same id returns the receipt and never duplicates', () {
      expect(run(fin(expense())).outcome, CommandOutcome.confirmed);
      expect(others(), hasLength(1));
      expect(run(fin(expense())).outcome, CommandOutcome.confirmed);
      expect(others(), hasLength(1));
    });

    test('permission follows the sub-action: payroll_* needs payroll.manage, Personel never', () {
      final payroll = {'action': 'payroll_rate', 'data': {'employeeId': 3, 'rateCents': 100000}};
      expect(run(fin(payroll, id: 'cmd_fin_00000002')).code, 'forbidden');
      expect(run(fin(expense(), id: 'cmd_fin_00000003', client: 'personel')).outcome, CommandOutcome.rejected);
      expect(run(fin(expense(), id: 'cmd_fin_00000004', grants: const ['orders.create'])).code, 'forbidden');
      expect(others(), isEmpty);
    });

    test('unknown sub-action, bad data and a changed payload under one id are refused without writing', () {
      expect(run(fin({'action': 'drop_all', 'data': {}}, id: 'cmd_fin_00000005')).outcome, CommandOutcome.rejected);
      expect(run(fin(expense(cents: -5), id: 'cmd_fin_00000006')).outcome, CommandOutcome.rejected);
      expect(others(), isEmpty);
    });
  });

  });

  test('a permitted order is executed by the same handler and confirmed', () {
    final r = run(envelope('create_order', newOrder()));
    expect(r.outcome, CommandOutcome.confirmed);
    final orders = asMaps(store.read().data['orders']);
    expect(orders, hasLength(1));
    expect(orders.single['table'], 1);
    expect(orderTotalCents(orders.single), 28000);
  });

  test('cloud payment at revision 0 runs only while the order is as the phone saw it', () {
    expect(run(envelope('create_order', newOrder(), id: 'cmd_pre_order')).outcome, CommandOutcome.confirmed);
    final order = asMaps(store.read().data['orders']).single;
    final id = order['id'] as int;
    Map<String, dynamic> pay(Map<String, dynamic>? seen, {int amount = 10000}) => {
      'action': 'pay', 'orderId': id, 'method': 'Kart', 'amountCents': amount, 'confirmed': true,
      'printReceipt': false, 'expectedRevision': 0, if (seen != null) 'expectedOrder': seen};
    final seen = {'totalCents': 28000, 'paidCents': 0, 'dueCents': 28000, 'table': 1};

    // No precondition: still a conflict (old behaviour, never a blind write).
    expect(run(envelope('record_payment', pay(null), id: 'cmd_pre_none')).code, 'conflict');
    // Wrong table or stale amounts: conflict, nothing paid.
    expect(run(envelope('record_payment', pay({...seen, 'table': 2}), id: 'cmd_pre_tbl')).code, 'conflict');
    expect(run(envelope('record_payment', pay({...seen, 'totalCents': 14000, 'dueCents': 14000}), id: 'cmd_pre_old')).code, 'conflict');
    expect(orderPaidCents(asMaps(store.read().data['orders']).single), 0);

    // Matching snapshot: paid once.
    final ok = run(envelope('record_payment', pay(seen), id: 'cmd_pre_ok'));
    printOnFailure('${ok.code} ${ok.result}');
    expect(ok.outcome, CommandOutcome.confirmed);
    expect(orderPaidCents(asMaps(store.read().data['orders']).single), 10000);

    // A second phone with the same (now stale) snapshot cannot pay again.
    expect(run(envelope('record_payment', pay(seen), id: 'cmd_pre_twice')).code, 'conflict');
    expect(orderPaidCents(asMaps(store.read().data['orders']).single), 10000);

    // Deleting is never rebased.
    final del = run(envelope('delete_order', {'action': 'delete', 'orderId': id, 'confirmed': true, 'reason': 'x',
        'expectedRevision': 0, 'expectedOrder': {'totalCents': 28000, 'paidCents': 10000, 'dueCents': 18000}},
        id: 'cmd_pre_del', grants: const ['orders.edit']));
    expect(del.outcome, isNot(CommandOutcome.confirmed));
    expect(asMaps(store.read().data['orders']), hasLength(1));
  });

  test('paid cloud delete requires the reviewed revision and authority epoch', () {
    expect(run(envelope('create_order', newOrder(), id: 'cmd_del_create')).outcome, CommandOutcome.confirmed);
    final snap = store.read();
    final id = asMaps(snap.data['orders']).single['id'] as int;
    final order = mutableOrder(snap.data, id)!;
    recordPayment(order, orderDueCents(order), 'Kart');
    closeLocalTable(order);
    expect(store.replace(snap.data, snap.revision).ok, true);
    final revision = store.read().revision;
    const epoch = '12345678-1234-1234-1234-123456789abc';
    Map<String, dynamic> del(String request, String expected, int rev) => {
      ...envelope('delete_order', {'action': 'delete', 'orderId': id, 'confirmed': true,
        'reason': 'Test', 'expectedRevision': rev, 'expectedAuthorityEpoch': expected},
        id: request, grants: const ['orders.edit']),
      'authority_epoch': epoch,
    };
    expect(run(del('cmd_del_epoch', 'other', revision)).outcome, isNot(CommandOutcome.confirmed));
    expect(run(del('cmd_del_stale', epoch, revision - 1)).outcome, isNot(CommandOutcome.confirmed));
    expect(asMaps(store.read().data['orders']), hasLength(1));
    expect(run(del('cmd_del_ok', epoch, revision)).outcome, CommandOutcome.confirmed);
    expect(asMaps(store.read().data['orders']), isEmpty);
    expect(asMaps(store.read().data['deletedOrders']), hasLength(1));
  });

  test('a payment taken while this computer was off keeps its time and prints no late slip', () {
    // Owner 2026-12-23: phones work without waiting for the kasa.
    final issued = DateTime.now().toUtc().subtract(const Duration(hours: 10));
    store.command('late_setup', {}, (s) {
      (s['settings'] as Map)['printerName'] = 'Synthetic';
      return {'ok': true};
    });
    expect(run(envelope('create_order', newOrder(), id: 'cmd_late_order')).outcome, CommandOutcome.confirmed);
    store.command('late_opened', {}, (s) {
      ((s['orders'] as List).single as Map)['createdAt'] = issued.subtract(const Duration(hours: 1)).toIso8601String();
      return {'ok': true};
    });
    final order = asMaps(store.read().data['orders']).single;
    Map<String, dynamic> pay(int amount, int paid) => {'action': 'pay', 'orderId': order['id'], 'method': 'Nakit', 'amountCents': amount, 'receivedCents': amount,
      'confirmed': true, 'printReceipt': true, 'expectedRevision': 0,
      'expectedOrder': {'totalCents': 28000, 'paidCents': paid, 'dueCents': 28000 - paid, 'table': 1}};
    int slips() => asMaps(store.read().data['printJobs']).length;
    final before = slips();
    final r = run(envelope('record_payment', pay(20000, 0), id: 'cmd_late_pay', issued: issued, ttl: const Duration(days: 7)), now: DateTime.now());
    expect((r.outcome, r.result['message']), (CommandOutcome.confirmed, null));
    final paid = asMaps(asMaps(store.read().data['orders']).single['payments']).single;
    expect(DateTime.parse('${paid['createdAt']}'), issued);
    expect(slips(), before);
    final again = run(envelope('record_payment', pay(20000, 0), id: 'cmd_late_twice', issued: issued, ttl: const Duration(days: 7)), now: DateTime.now());
    expect(again.outcome, CommandOutcome.conflict, reason: 'paid at the kasa meanwhile: never twice');
  });

  test('the acting employee comes from the envelope, not the payload', () {
    final p = newOrder()..['staffId'] = 999;
    final r = run(envelope('create_order', p, employeeId: 2));
    expect(r.outcome, CommandOutcome.confirmed);
    final batch = asMaps(asMaps(store.read().data['orders']).single['batches']).first;
    final staff = asMaps(store.read().data['employees']).firstWhere((e) => e['id'] == 2);
    expect(jsonEncode(batch), contains('${staff['name']}'));
  });

  test('retrying the same request returns the stored receipt, no second order', () {
    final e = envelope('create_order', newOrder());
    expect(run(e).outcome, CommandOutcome.confirmed);
    final again = run(e);
    expect(again.outcome, CommandOutcome.confirmed);
    expect(asMaps(store.read().data['orders']), hasLength(1));
  });

  test('same request id with a different payload is refused', () {
    expect(run(envelope('create_order', newOrder(table: 1))).outcome, CommandOutcome.confirmed);
    final r = run(envelope('create_order', newOrder(table: 2)));
    expect(r.outcome, CommandOutcome.rejected);
    expect(r.code, 'idempotency_payload_mismatch');
    expect(asMaps(store.read().data['orders']), hasLength(1));
  });

  test('lost ACK after restart and expiry returns the committed receipt', () {
    final e = envelope('create_order', newOrder());
    final first = run(e);
    expect(first.outcome, CommandOutcome.confirmed);
    store.dispose();
    store = PosStore(databaseFile: '${dir.path}/db');
    final retry = run(e, now: t0.add(const Duration(hours: 1)));
    expect(retry.outcome, CommandOutcome.confirmed);
    expect(retry.result, first.result);
    expect(asMaps(store.read().data['orders']), hasLength(1));
  });

  test('a cached receipt cannot be reused with another action or actor', () {
    final e = envelope('create_order', newOrder());
    expect(run(e).outcome, CommandOutcome.confirmed);
    expect(run({...e, 'actor': {...e['actor'] as Map, 'employee_id': 3}}).code,
        'idempotency_payload_mismatch');
    expect(run({...e, 'authority_epoch': 'different'}).code,
        'idempotency_payload_mismatch');
  });

  test('authorization is checked before returning a committed receipt', () {
    final e = envelope('create_order', newOrder());
    expect(run(e).outcome, CommandOutcome.confirmed);
    expect(run({...e, 'actor': {...e['actor'] as Map, 'grants': <String>[]}}).code, 'forbidden');
  });

  test('failed business transaction does not leave a remote receipt', () {
    final e = envelope('create_order', newOrder()..['expectedRevision'] = -1);
    expect(run(e).outcome, CommandOutcome.conflict);
    expect(store.remoteCommandReceipt('${e['request_id']}', envelopeSha256(e)), isNull);
  });

  test('Windows-only operations are refused for every remote client, even the owner', () {
    for (final type in ['sync_manual', 'backup_manual', 'restore_request', 'first_sync', 'full_resync']) {
      for (final client in ['personel', 'yonetici']) {
        final r = run(envelope(type, {'x': 1}, client: client, owner: true, grants: permissionCatalogue.keys.toList()));
        expect(r.code, 'windows_only', reason: '$type/$client');
      }
    }
    for (final entry in permissionCatalogue.entries.where((e) => e.value.section == 'sync' || e.value.section == 'backup')) {
      expect(entry.value.clients, ['windows'], reason: entry.key);
    }
  });

  test('missing grant is forbidden; nothing changes', () {
    final r = run(envelope('create_order', newOrder(), grants: const []));
    expect(r.code, 'forbidden');
    expect(asMaps(store.read().data['orders']), isEmpty);
  });

  test('unknown action types fail closed', () {
    expect(run(envelope('delete_everything', {})).code, 'unknown_action');
  });

  test('tampered payload is refused', () {
    final r = run(envelope('create_order', newOrder(), hash: 'deadbeef'));
    expect(r.code, 'payload_hash_mismatch');
    expect(asMaps(store.read().data['orders']), isEmpty);
  });

  test('an order taken while this computer was off keeps its moment; products are added to a Gel-Al', () {
    final issued = DateTime.now().toUtc().subtract(const Duration(hours: 30));
    final cart = [{'productId': 0, 'qty': 1, 'removed': <String>[], 'note': '', 'expectedPriceCents': 14000}];
    final created = run(envelope('create_order', {'expectedRevision': 0, 'source': 'Gel-Al', 'table': null, 'pickupChannel': 'Tezgahtan', 'serviceMode': 'Paket', 'lines': cart},
        id: 'cmd_wait_new', issued: issued, ttl: const Duration(days: 7)), now: DateTime.now());
    expect((created.outcome, created.result['message']), (CommandOutcome.confirmed, null));
    expect(created.result['revision'], isA<int>(), reason: 'the cloud waits for the upload of this revision');
    Json order() => asMaps(store.read().data['orders']).single;
    expect(DateTime.parse('${order()['createdAt']}'), issued);
    expect(order()['numberDay'], issued.add(const Duration(hours: 3)).toIso8601String().substring(0, 10));
    expect((order()['batches'] as List).single['createdAt'], order()['createdAt']);
    final later = issued.add(const Duration(minutes: 12));
    final added = run(envelope('add_order_items', {'expectedRevision': 0, 'source': 'Gel-Al', 'table': null, 'orderId': order()['id'], 'lines': cart},
        id: 'cmd_wait_add', issued: later, ttl: const Duration(days: 7)), now: DateTime.now());
    expect((added.outcome, added.result['message']), (CommandOutcome.confirmed, null));
    expect((order()['batches'] as List), hasLength(2));
    expect(DateTime.parse('${order()['serviceStartedAt']}'), later);
    expect(orderTotalCents(order()), 28000);
  });

  test('expired commands never run (server expiry and local TTL)', () {
    final late = run(envelope('create_order', newOrder()), now: t0.add(const Duration(minutes: 11)));
    expect(late.outcome, CommandOutcome.expired);
    // Orders and payments wait 7 days (owner 2026-12-23), a table move 15 minutes.
    expect(run(envelope('create_order', newOrder(), ttl: const Duration(days: 9)), now: t0.add(const Duration(days: 7))).outcome,
        CommandOutcome.expired);
    expect(run(envelope('move_order', {'action': 'move', 'orderId': 1, 'table': 2, 'expectedRevision': 1}, ttl: const Duration(hours: 3)),
        now: t0.add(const Duration(minutes: 20))).outcome, CommandOutcome.expired);
    final pay = envelope('record_payment', {'action': 'pay', 'orderId': 1, 'method': 'Nakit', 'amountCents': 100, 'confirmed': true, 'printReceipt': false, 'expectedRevision': 1},
        ttl: const Duration(days: 9));
    expect(run(pay, now: t0.add(const Duration(days: 7))).outcome, CommandOutcome.expired);
    // Closing the paid table waits with it.
    final close = envelope('close_order', {'action': 'close', 'orderId': 1, 'expectedRevision': 1}, ttl: const Duration(days: 9));
    expect(run(close, now: t0.add(const Duration(days: 3))).outcome, isNot(CommandOutcome.expired));
    expect(run(close, now: t0.add(const Duration(days: 7))).outcome, CommandOutcome.expired);
    expect(asMaps(store.read().data['orders']), isEmpty);
  });

  test('inactive or unknown employees cannot act', () {
    expect(run(envelope('create_order', newOrder(), employeeId: 4242)).code, 'actor_inactive');
  });

  test('action type and payload must agree', () {
    expect(run(envelope('record_payment', {'action': 'close', 'orderId': 1})).code, 'action_mismatch');
    expect(run(envelope('add_order_items', newOrder())).code, 'action_mismatch');
  });

  test('payment through a remote command updates the Windows balance', () {
    expect(run(envelope('create_order', newOrder())).outcome, CommandOutcome.confirmed);
    final order = asMaps(store.read().data['orders']).single;
    final pay = {
      'action': 'pay',
      'orderId': order['id'],
      'method': 'Nakit',
      'amountCents': 28000,
      'receivedCents': 30000,
      'confirmed': true,
      'printReceipt': false,
      'expectedRevision': store.read().revision,
    };
    final r = run(envelope('record_payment', pay, id: 'cmd_pay_0001'));
    expect(r.outcome, CommandOutcome.confirmed, reason: r.result.toString());
    expect(orderDueCents(asMaps(store.read().data['orders']).single), 0);
  });

  test('cloud custom product prices use exact kuruş without changing the hashed request', () {
    final payload = newOrder()
      ..['lines'] = [{'customItem': true, 'name': 'Synthetic custom item', 'unitPriceCents': 1234,
        'qty': 2, 'removed': <String>[], 'note': ''}];
    final e = envelope('create_order', payload);
    expect(run(e).outcome, CommandOutcome.confirmed);
    expect(orderTotalCents(asMaps(store.read().data['orders']).single), 2468);
    expect((payload['lines'] as List).single, isNot(contains('price')));
    expect(run(e).outcome, CommandOutcome.confirmed);
  });

  test('a phone can order a typed product (Özel ürün); without a price it is not rebased', () {
    final p = newOrder()
      ..['expectedRevision'] = 0
      ..['expectedTableOrderId'] = null
      ..['lines'] = [{'customItem': true, 'name': 'Doğum günü pastası', 'unitPriceCents': 35050, 'qty': 1, 'removed': <String>[], 'note': 'mumlu'}];
    expect(run(envelope('create_order', p, id: 'cmd_custom_0001')).outcome, CommandOutcome.confirmed);
    final line = asMaps(asMaps(asMaps(store.read().data['orders']).single['batches']).single['lines']).single;
    expect([line['name'], cents(line['price']), line['note']], ['Doğum günü pastası', 35050, 'mumlu']);
    p['lines'] = [{'customItem': true, 'name': 'Pasta', 'qty': 1, 'removed': <String>[], 'note': ''}];
    expect(run(envelope('create_order', p, id: 'cmd_custom_0002')).outcome, isNot(CommandOutcome.confirmed));
    expect(asMaps(store.read().data['orders']), hasLength(1));
  });

  test('cloud zero revision can create a checked empty table exactly once', () {
    final p = newOrder()
      ..['expectedRevision'] = 0
      ..['expectedTableOrderId'] = null;
    final e = envelope('create_order', p, id: 'cmd_cloud_zero_001');
    expect(run(e).outcome, CommandOutcome.confirmed);
    expect(run(e).outcome, CommandOutcome.confirmed);
    expect(asMaps(store.read().data['orders']), hasLength(1));
    expect(run(envelope('create_order', p, id: 'cmd_cloud_zero_002')).outcome, CommandOutcome.rejected);
    expect(asMaps(store.read().data['orders']), hasLength(1));
  });

  test('stale expected revision is a conflict, not a silent overwrite', () {
    final p = newOrder()..['expectedRevision'] = store.read().revision - 1;
    final r = run(envelope('create_order', p));
    expect(r.outcome, CommandOutcome.conflict);
  });

  test('client must be allowed for the operation', () {
    expect(run(envelope('create_order', newOrder(), client: 'windows')).outcome, CommandOutcome.rejected);
    expect(run(envelope('create_order', newOrder(), client: 'unknown')).outcome, CommandOutcome.rejected);
  });

  test('canonical hashing ignores key order', () {
    expect(payloadSha256({'b': 1, 'a': [{'y': 2, 'x': 1}]}), payloadSha256({'a': [{'x': 1, 'y': 2}], 'b': 1}));
  });

  group('worker', () {
    test('failed claim validation stops the batch and exposes the diagnostic stage', () async {
      final t = _FakeTransport([envelope('create_order', newOrder())]);
      t.allowValidation = false;
      final w = RemoteCommandWorker(store, t, clock: () => t0.add(const Duration(seconds: 1)));
      expect(await w.runOnce(), 0);
      expect(w.failureStage, 'validation');
      expect(asMaps(store.read().data['orders']), isEmpty);
      expect(t.completed, isEmpty);
      t.allowValidation = true;
      expect(await w.runOnce(), 1);
      expect(w.failureStage, isNull);
      expect(asMaps(store.read().data['orders']), hasLength(1));
    });
    test('reports only after commit; a lost acknowledgement is safe', () async {
      final t = _FakeTransport([envelope('create_order', newOrder())]);
      final w = RemoteCommandWorker(store, t, clock: () => t0.add(const Duration(seconds: 1)));
      t.failComplete = true;
      await w.runOnce();
      expect(w.lastError, isNotNull);
      expect(asMaps(store.read().data['orders']), hasLength(1)); // committed
      t.failComplete = false; // lease expired → re-claimed
      expect(await w.runOnce(), 1);
      expect(t.completed.single['state'], 'confirmed');
      expect(asMaps(store.read().data['orders']), hasLength(1)); // not twice
    });
  });
}

class _FakeTransport implements CommandTransport {
  _FakeTransport(this.queue);
  final List<Map<String, dynamic>> queue;
  final completed = <Map<String, dynamic>>[];
  bool failComplete = false, allowValidation = true;

  @override
  Future<List<CommandClaim>> claim({required int max}) async => queue.take(max).map((e) => CommandClaim(
      envelope: e, generation: 1, leaseUntil: t0.add(const Duration(minutes: 1)))).toList();

  @override
  Future<bool> validate(CommandClaim claim) async => allowValidation;

  @override
  Future<void> complete(CommandClaim claim, Map<String, dynamic> result) =>
      reportReceipt(claim.requestId, envelopeSha256(claim.envelope), result);

  @override
  Future<void> reportReceipt(String requestId, String fingerprint, Map<String, dynamic> result) async {
    if (failComplete) throw const SocketException('offline');
    queue.removeWhere((e) => e['request_id'] == requestId);
    completed.add(result);
  }
}

