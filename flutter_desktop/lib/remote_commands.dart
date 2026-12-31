/// Phase 5: the Windows side of remote commands (spec §11.2, §20.3, §22).
///
/// Phones and web apps never write business state. They ask the server for
/// a command; the server authenticates the user and builds an immutable
/// envelope (actor, grants, permission version, expiry, payload hash). The
/// Windows POS — the single transactional authority — claims envelopes
/// through a [CommandTransport], re-checks everything and executes them with
/// the SAME handlers the LAN phones already use (`submitStaffOrder`,
/// `submitStaffAction`). Idempotency is the existing `command_receipts`
/// table, written in the same SQLite transaction as the business change.
///
/// Rules enforced here, independent of what the client or server claims:
/// * unknown action types are rejected (fail closed);
/// * Windows-only operations (`sync.*`, `backup.*`, §22.3) are rejected from
///   every remote client — including the verified owner;
/// * the grant must be present (owner-only operations require the owner);
/// * the payload hash must match the canonical payload;
/// * expired envelopes are never executed (time-sensitive actions have a
///   short TTL so nothing is replayed after a long outage);
/// * the acting employee comes from the envelope, never from the payload,
///   and must be an active employee;
/// * a result is reported to the server only after the local COMMIT, and a
///   re-claimed command returns the stored receipt instead of running twice.
library;

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' as hash;

import 'finance_sync_server.dart' show FinanceSyncServer, FinanceVersionConflict;
import 'operations.dart' show renameEmployee;
import 'payroll.dart' show PayrollConflict, isPayrollEligible, payrollStatus, recordPayrollPayment, payrollPaymentRow, reversePayrollPayment;
import 'permission_catalogue.g.dart';
import 'pos_logic.dart';
import 'pos_store.dart';
import 'shifts.dart';
import 'workforce.dart' show insertLostWorkEdit, applyWorkCommand, applyPlanCommand, submitWeek, WorkforceConflict, OverlapWarning;
import 'staff_commands.dart';
import 'trendyol_go_readonly.dart';

/// Terminal states of the §11.2 state machine as decided on Windows.
enum CommandOutcome {
  confirmed,
  conflict,
  rejected,
  expired,

  /// An external side effect may or may not have happened (§11.2). Never
  /// retried automatically; staff check the platform panel.
  reconciliationRequired,
}

class RemoteCommandResult {
  const RemoteCommandResult(this.outcome, this.code, this.result);
  final CommandOutcome outcome;

  /// Stable machine code (`ok`, `forbidden`, `windows_only`, ...).
  final String code;
  final Map<String, dynamic> result;

  Map<String, dynamic> toJson() => {
        'state': outcome == CommandOutcome.reconciliationRequired ? 'reconciliation_required' : outcome.name,
        'code': code,
        ...result,
      };
}

/// How an action type maps onto a catalogue operation and a handler.
class _Route {
  const _Route(this.operation, this.kind, {this.actions, this.ttl = const Duration(minutes: 15), this.operationFor});
  final String operation;

  /// Picks the permission from the payload (Finans: payroll_* vs the rest).
  final String Function(Map<String, dynamic> payload)? operationFor;

  /// `order` → submitStaffOrder, `action` → submitStaffAction,
  /// `shift` → submitShiftAction, `shiftCorrect` → correctShift.
  final String kind;

  /// Allowed `payload.action` values for `kind == 'action'`.
  final Set<String>? actions;
  final Duration ttl;
}

const _untilOpen = Duration(days: 7);
const _routes = <String, _Route>{
  'create_order': _Route('orders.create', 'order', ttl: _untilOpen),
  'add_order_items': _Route('orders.create', 'order', ttl: _untilOpen),
  'record_payment': _Route('payments.take', 'action', actions: {'pay', 'payMixed', 'payProducts', 'discount'}, ttl: _untilOpen),
  'split_bill': _Route('payments.take', 'action', actions: {'splitEqual', 'addGuest', 'allocate', 'resetGuests'}),
  'move_order': _Route('orders.move', 'action', actions: {'move'}),
  'close_order': _Route('orders.release', 'action', actions: {'close'}, ttl: _untilOpen),
  'mark_delivered': _Route('orders.release', 'action', actions: {'status'}),
  'edit_order_line': _Route('orders.edit', 'action', actions: {'editLine'}),
  'delete_order': _Route('orders.edit', 'action', actions: {'delete'}),
  'clock_in_out': _Route('shifts.self', 'shift', actions: {'clockIn', 'clockOut'}, ttl: Duration(minutes: 5)),
  'correct_shift': _Route('shifts.manage', 'shiftCorrect'),
  // Manual workforce operations; cloud admission is a separate review gate.
  // They carry their own dates and times, so they wait until this computer is
  // on again (owner 2026-12-21: Çıkış sent after closing was lost).
  'work_save': _Route('shifts.self', 'manualWork', actions: {'work_save'}, ttl: _untilOpen),
  'plan_save': _Route('shifts.self', 'manualPlan', actions: {'plan_save'}, ttl: _untilOpen),
  // Owner 2026-12-24: the team plans each other's Vardiya (never the past).
  'staff_plan_save': _Route('shifts.self', 'staffPlan', actions: {'plan_save'}, ttl: _untilOpen),
  'staff_plan_cancel': _Route('shifts.self', 'staffPlan', actions: {'plan_cancel'}, ttl: _untilOpen),
  // Owner 2026-12-20 ("full from cloud"): the rest of Mesai/Vardiya.
  'work_void': _Route('shifts.self', 'manualWork', actions: {'work_void'}, ttl: _untilOpen),
  'plan_cancel': _Route('shifts.self', 'manualPlan', actions: {'plan_cancel'}, ttl: _untilOpen),
  'plan_copy_week': _Route('shifts.self', 'manualPlan', actions: {'plan_copy_week'}, ttl: _untilOpen),
  'week_submit': _Route('shifts.self', 'weekSubmit', actions: {'week_submit'}, ttl: _untilOpen),
  // Owner 2026-12-22: the employee corrects their own name and writes the pay
  // they received; nobody has to confirm it again.
  'profile_name': _Route('shifts.self', 'profileName', ttl: _untilOpen),
  'pay_received': _Route('shifts.self', 'payReceived', ttl: _untilOpen),
  'retry_print': _Route('receipts.print', 'print', ttl: Duration(minutes: 5)),
  'set_product_sale': _Route('menu.stock.toggle', 'menuSale'),
  'platform_action': _Route('online.act', 'platform', actions: {'accept', 'ready'}, ttl: Duration(minutes: 5)),
  // Owner 2026-12-21: Yönetici answers a Google review from the phone; Nohut
  // POS (which holds the Google sign-in) sends it.
  'google_review_reply': _Route('reviews.reply', 'google', ttl: Duration(minutes: 15)),
  'print_payment_receipt': _Route('receipts.print', 'action', actions: {'printProductPayment', 'printOrder'}, ttl: Duration(minutes: 5)),
  // Owner 2026-12-22: Tümünün Fişini Yazdır for one open account.
  'print_account': _Route('receipts.print', 'printAccount', ttl: Duration(minutes: 5)),
  // Owner records a payment made outside the POS (same rules as the LAN page).
  'payroll_payment': _Route('payroll.manage', 'financeWrite'),
  // Every other Finans write; the permission follows the sub-action, exactly
  // like the LAN page (payroll_* -> payroll.manage, the rest -> finance.edit).
  'finance_write': _Route('finance.edit', 'financeGeneric', ttl: Duration(minutes: 15),
      operationFor: _financeOperation,
      actions: {'other_create', 'other_void', 'fixed_save', 'fixed_paid', 'manual_save', 'manual_void',
        'quick_save', 'quick_void', 'material_save', 'material_void',
        'payroll_rate', 'payroll_reverse', 'payroll_unpaid', 'payroll_eligible', 'payroll_save', 'payroll_paid'}),
};

String _financeOperation(Map<String, dynamic> payload) =>
    '${payload['action']}'.startsWith('payroll_') ? 'payroll.manage' : 'finance.edit';

/// Action types that name a Windows-only section are recognised only to be
/// refused with a clear code (never "unknown").
bool _windowsOnlyAction(String type) =>
    type.startsWith('sync_') || type.startsWith('backup_') || type.startsWith('restore_') ||
    type == 'first_sync' || type == 'full_resync';

/// Canonical JSON: object keys sorted recursively, no whitespace.
String canonicalJson(Object? value) {
  Object? norm(Object? v) {
    if (v is Map) {
      final keys = v.keys.map((k) => '$k').toList()..sort();
      return {for (final k in keys) k: norm(v[k])};
    }
    if (v is List) return v.map(norm).toList();
    return v;
  }

  return jsonEncode(norm(value));
}

String payloadSha256(Object? payload) => hash.sha256.convert(utf8.encode(canonicalJson(payload))).toString();

/// Lease metadata is mutable; every server-created identity/authority field
/// is part of the durable request identity, including action and actor.
String envelopeSha256(Map<String, dynamic> envelope) => payloadSha256({
  for (final entry in envelope.entries)
    if (!{'lease_generation', 'lease_until'}.contains(entry.key)) entry.key: entry.value,
});

RemoteCommandResult? _expiry(Map<String, dynamic> envelope, _Route route, DateTime? now) {
  final clock = (now ?? DateTime.now()).toUtc();
  final expires = DateTime.tryParse('${envelope['expires_at']}');
  final issued = DateTime.tryParse('${envelope['issued_at']}');
  if (expires == null || issued == null || !expires.isAfter(issued) || issued.isAfter(clock)) {
    return _reject('invalid_envelope', 'Komut zamanı geçersiz');
  }
  if (!clock.isBefore(expires) || !clock.isBefore(issued.add(route.ttl))) {
    return const RemoteCommandResult(CommandOutcome.expired, 'expired', {'message': 'Komutun süresi doldu; yeniden deneyin'});
  }
  return null;
}

/// Mesai/Vardiya are judged and stamped at the time the person wrote them,
/// however late this computer reads them ("only today without Bitiş", "no
/// future hours"). The phone therefore knows the version of a waiting record
/// and can already correct it.
DateTime? _writtenAt(Map<String, dynamic> envelope) => DateTime.tryParse('${envelope['issued_at']}')?.toUtc();

RemoteCommandResult _reject(String code, String message) =>
    RemoteCommandResult(CommandOutcome.rejected, code, {'message': message});

class _Checked {
  const _Checked(this.type, this.route, this.body, this.employee);
  final String type;
  final _Route route;
  final Map<String, dynamic> body;
  final Json employee;
}

/// All envelope checks. Returns a rejection/expiry, or the checked command.
Object _check(PosStore store, Map<String, dynamic> envelope, DateTime? now) {
  RemoteCommandResult reject(String code, String message) => _reject(code, message);

  final requestId = envelope['request_id'];
  final type = envelope['action_type'];
  final payload = envelope['payload'];
  final actor = envelope['actor'];
  if (requestId is! String || type is! String || payload is! Map || actor is! Map) {
    return reject('invalid_envelope', 'Komut zarfı geçersiz');
  }
  if (_windowsOnlyAction(type)) {
    return reject('windows_only', 'Bu işlem yalnız Windows kasada yapılır');
  }
  final route = _routes[type];
  if (route == null) return reject('unknown_action', 'Desteklenmeyen işlem');
  final opName = route.operationFor?.call(Map<String, dynamic>.from(payload)) ?? route.operation;
  final op = permissionCatalogue[opName];
  final client = envelope['client'];
  if (op == null) return reject('unknown_operation', 'Yetki tanımı yok');
  if (client is! String || client == 'windows' || !op.clients.contains(client)) {
    // Remote envelopes come from the apps; an operation must be allowed for
    // that client. Windows-only operations therefore never pass (§22.3).
    return reject(op.clients.length == 1 && op.clients.single == 'windows' ? 'windows_only' : 'client_not_allowed',
        'Bu işlem bu uygulamadan yapılamaz');
  }

  // Integrity: the server hashes the canonical payload it accepted.
  if (envelope['payload_sha256'] != payloadSha256(payload)) {
    return reject('payload_hash_mismatch', 'Komut içeriği doğrulanamadı');
  }

  // Authorization (server already checked; Windows re-checks, §20.3 rule 4).
  final isOwner = actor['is_owner'] == true;
  final grants = {for (final g in (actor['grants'] as List? ?? const [])) '$g'};
  final allowed = op.sensitivity == 'ownerOnly' ? isOwner : isOwner || grants.contains(opName);
  if (!allowed) return reject('forbidden', 'Bu işlem için yetkiniz yok');

  // Identity comes from the envelope, never from the client payload.
  final employeeId = actor['employee_id'];
  final state = store.read().data;
  final employee = asMaps(state['employees']).where((e) => e['id'] == employeeId && e['active'] == true).firstOrNull;
  if (employeeId is! int || employee == null) return reject('actor_inactive', 'Personel hesabı aktif değil');

  if (route.kind == 'weekSubmit' && payload.keys.any((k) => !const {'action', 'weekStart', 'noWork'}.contains(k))) {
    return reject('invalid_request', 'Haftalık gönderim içeriği geçersiz');
  }
  final plans = route.kind == 'manualPlan' || route.kind == 'staffPlan';
  if (route.kind == 'staffPlan' && payload['employeeId'] is! int) {
    return reject('invalid_request', 'Personel seçilmemiş');
  }
  if (route.kind == 'manualWork' || plans) {
    final allowedKeys = {'action', 'date', 'start', 'end', 'note', 'id', 'expectedUpdatedAt',
      if (route.kind == 'manualWork') 'reason',
      if (route.kind == 'staffPlan') 'employeeId',
      if (plans) ...['dayOff', 'repeatWeeks', 'confirmOverlap', 'fromWeekStart', 'toWeekStart']};
    if (payload.keys.any((k) => !allowedKeys.contains(k)) ||
        (payload['id'] != null && (payload['id'] is! String || payload['expectedUpdatedAt'] is! String))) {
      return reject('invalid_request', 'Manuel kayıt içeriği geçersiz');
    }
  }
  final body = Map<String, dynamic>.from(payload)
    ..['requestId'] = requestId
    ..['staffId'] = employeeId;
  if (type == 'delete_order' && body.containsKey('expectedAuthorityEpoch')) {
    final epoch = body.remove('expectedAuthorityEpoch');
    if (epoch is! String || epoch.isEmpty || epoch != envelope['authority_epoch'] ||
        body['expectedRevision'] is! int || (body['expectedRevision'] as int) <= 0) {
      return reject('conflict', 'Kasa kaydı değişti; listeyi yenileyin');
    }
  }
  // PostgreSQL may render UTC with an offset and six fractional digits.
  // Normalize only after hash verification; never round away microseconds.
  if ((route.kind == 'manualWork' || plans) && body['id'] != null) {
    final stamp = body['expectedUpdatedAt'] as String;
    final version = DateTime.tryParse(stamp);
    if (version == null || !version.isUtc) {
      return reject('invalid_request', 'Kayıt sürümü geçersiz');
    }
    body['expectedUpdatedAt'] = version.toUtc().toIso8601String();
  }
  // Cloud custom prices use exact kuruş. Convert only inside Windows after
  // checking the immutable cloud payload; LAN's existing TL API is unchanged.
  if (route.kind == 'order' && body['lines'] is List) {
    final lines = <dynamic>[];
    for (final raw in body['lines'] as List) {
      if (raw is! Map) return reject('invalid_request', 'Ürün satırı geçersiz');
      final line = Map<String, dynamic>.from(raw);
      if (line['customItem'] == true && line.containsKey('unitPriceCents')) {
        final amount = line.remove('unitPriceCents');
        if (amount is! int || amount < 1 || amount > 9999999) {
          return reject('invalid_request', 'Özel ürün fiyatı geçersiz');
        }
        line['price'] = fromCents(amount);
      }
      lines.add(line);
    }
    body['lines'] = lines;
  }
  if (route.actions != null) {
    if (!route.actions!.contains(body['action'])) {
      return reject('action_mismatch', 'İşlem türü ile içerik uyuşmuyor');
    }
  } else if (route.kind == 'order') {
    final hasOrder = body['orderId'] != null;
    if ((type == 'add_order_items') != hasOrder) {
      return reject('action_mismatch', 'İşlem türü ile içerik uyuşmuyor');
    }
  }
  return _Checked(type, route, body, employee);
}

/// Cloud snapshots currently have revision 0 (not a Windows database revision).
/// Rebase only new/add order commands with explicit table target and server-
/// checked product prices (or a typed product with its own price, "Özel
/// ürün"); never rebase payment or destructive commands.
Map<String, dynamic> _cloudOrderRevision(PosStore store, Map<String, dynamic> body) {
  if (body['expectedRevision'] != 0) return body;
  final lines = body['lines'];
  if (lines is! List || lines.isEmpty || lines.any((l) => l is! Map ||
      (l['customItem'] == true ? l['price'] is! num : l['expectedPriceCents'] is! int))) return body;
  if (body['source'] == 'Masa' && (!body.containsKey('expectedTableOrderId') || body['expectedTableOrderId'] != body['orderId'])) return body;
  if (body['source'] != 'Masa' && body['source'] != 'Gel-Al') return body;
  return {...body, 'expectedRevision': store.read().revision};
}

/// Cloud actions on an EXISTING order (payment, split, move, close, edit,
/// print). The phone cannot know the Windows database revision, so it sends
/// the order as its cloud snapshot showed it: total, paid and due amounts
/// (and the table for Masa). Windows runs the action against the current
/// revision only when that order is still exactly in that state; any other
/// change in between (another payment, new items, a move) stays a conflict.
/// Deleting an order is never rebased.
const _orderPreconditionRoutes = {'record_payment', 'split_bill', 'move_order', 'close_order',
  'mark_delivered', 'edit_order_line', 'print_payment_receipt'};

Map<String, dynamic> _cloudActionRevision(PosStore store, String type, Map<String, dynamic> body) {
  final expected = body.remove('expectedOrder');
  if (body['expectedRevision'] != 0 || !_orderPreconditionRoutes.contains(type)) return body;
  if (expected is! Map || body['orderId'] is! int) return body;
  final total = expected['totalCents'], paid = expected['paidCents'], due = expected['dueCents'];
  if (total is! int || paid is! int || due is! int) return body;
  final current = store.read();
  final order = mutableOrder(current.data, body['orderId'] as int);
  if (order == null) return body;
  final now = Map<String, dynamic>.from(order);
  if (orderTotalCents(now) != total || orderPaidCents(now) != paid || orderDueCents(now) != due) return body;
  if (order['source'] == 'Masa' && expected.containsKey('table') && expected['table'] != order['table']) return body;
  return {...body, 'expectedRevision': current.revision};
}

/// Also read by the cloud (nohut_private.staff_payments): keep the text.
const _ownReport = ' (kendi bildirimi)';

/// "Parayı aldım" (owner 2026-12-22): a payroll payment the employee reports
/// for their own week. The person is the signed-in one, never a field.
Json _payReceived(PosStore store, Json body, Json employee, DateTime? now) => store.command('${body['requestId']}', body, (s) {
  const keys = {'weekStart', 'paidOn', 'method', 'kind', 'amountCents', 'note', 'expectedPaidCents',
    'replaces', 'void', 'requestId', 'staffId'};
  final method = body['method'], amount = body['amountCents'], id = employee['id'] as int;
  if (body.keys.any((k) => !keys.contains(k)) || amount is! int || !const {'Nakit', 'Havale/EFT'}.contains(method)) {
    throw const FormatException('Ödeme bilgisi geçersiz');
  }
  if (!isPayrollEligible(employee)) throw const FormatException('Haftalık maaş bordrosuna dahil değilsiniz.');
  final by = '${employee['name']}$_ownReport';
  // A correction of the person's own earlier report: the old row is reversed
  // (kept in the history), then the new one is written, unless it is deleted.
  if (body['replaces'] != null) {
    final old = payrollPaymentRow(s, 'pp_${body['replaces']}');
    if (old == null || old['employeeId'] != id || !'${old['createdBy']}'.endsWith(_ownReport)) {
      throw const FormatException('Düzeltilecek kaydınız bulunamadı.');
    }
    reversePayrollPayment(s, {'id': old['id'], 'reason': body['void'] == true ? 'Personel kaydını sildi' : 'Personel düzeltti'}, by: by, now: now);
    if (body['void'] == true) return {'ok': true};
  } else if (body['void'] != null) {
    throw const FormatException('Ödeme bilgisi geçersiz');
  }
  if (body['expectedPaidCents'] != null &&
      payrollStatus(s, id, '${body['weekStart']}', today: '9999-12-31')['paidCents'] != body['expectedPaidCents']) {
    throw const PayrollConflict('Bu haftaya başka bir ödeme zaten yazıldı. Yenileyip kontrol edin.');
  }
  recordPayrollPayment(s, {
    'employeeId': id, 'weekStart': body['weekStart'], 'paidOn': body['paidOn'], 'method': method, 'kind': body['kind'],
    method == 'Nakit' ? 'cashCents' : 'bankCents': amount, 'note': body['note'], 'requestId': body['requestId'],
  }, by: by, now: now);
  return {'ok': true};
});

/// Pure decision + execution for one envelope. Never throws for bad input:
/// every problem becomes a `rejected`/`expired`/`conflict` result. Commands
/// with external side effects need [executeRemoteCommandAsync].
RemoteCommandResult executeRemoteCommand(PosStore store, Map<String, dynamic> envelope, {DateTime? now, bool Function()? executionGuard}) {
  final checked = _check(store, envelope, now);
  if (checked is RemoteCommandResult) return checked;
  final c = checked as _Checked;
  if (c.route.kind == 'platform' || c.route.kind == 'google') return _reject('async_required', 'Platform işlemi ayrı yürütülür');
  final body = c.body;
  try {
    final fingerprint = envelopeSha256(envelope);
    // Authorization/integrity were checked above. A committed receipt wins
    // over expiry: reporting a commit is not executing an expired command.
    final receipt = store.remoteCommandReceipt('${envelope['request_id']}', fingerprint);
    if (receipt != null) return RemoteCommandResult(CommandOutcome.confirmed, 'ok', receipt);
    final expired = _expiry(envelope, c.route, now);
    if (expired != null) return expired;
    final result = store.withRemoteCommand('${envelope['request_id']}', fingerprint, () => switch (c.route.kind) {
      'order' => submitStaffOrder(store, _cloudOrderRevision(store, body), writtenAt: _writtenAt(envelope)),
      'shift' => submitShiftAction(store, body..['source'] = 'remote', now: now),
      'shiftCorrect' => correctShift(store, body),
      'manualWork' => applyWorkCommand(store, body, actorId: c.employee['id'] as int,
          actorName: '${c.employee['name']}', now: _writtenAt(envelope)),
      'manualPlan' || 'staffPlan' => applyPlanCommand(store, body, actorId: c.employee['id'] as int,
          actorName: '${c.employee['name']}', manager: false, team: c.route.kind == 'staffPlan', now: _writtenAt(envelope)),
      'weekSubmit' => submitWeek(store, body, actorId: c.employee['id'] as int, now: _writtenAt(envelope)),
      'profileName' => store.command('${body['requestId']}', body, (s) {
          renameEmployee(s, c.employee['id'] as int, '${body['name'] ?? ''}');
          return {'ok': true};
        }),
      'payReceived' => _payReceived(store, body, c.employee, _writtenAt(envelope)),
      'printAccount' => printAccountStatement(store, body),
      'print' => retryAmbiguousPrint(store, body),
      'menuSale' => setProductSale(store, body),
      'financeGeneric' => FinanceSyncServer.managerWrite(store, {
          'requestId': body['requestId'], 'action': body['action'], 'data': body['data'],
          'actor': '${c.employee['name'] ?? 'Yönetici'} (Yönetici, bulut)'}),
      'financeWrite' => FinanceSyncServer.managerWrite(store, {
          'requestId': body['requestId'], 'action': c.type,
          'data': {...body}..remove('requestId')..remove('staffId'),
          'actor': '${c.employee['name'] ?? 'Yönetici'} (Yönetici, bulut)'}),
      _ => submitStaffAction(store, _cloudActionRevision(store, c.type, body), writtenAt: _writtenAt(envelope)),
    }, guard: executionGuard);
    return RemoteCommandResult(CommandOutcome.confirmed, 'ok', Map<String, dynamic>.from(result));
  } on WorkforceConflict catch (e) {
    return RemoteCommandResult(CommandOutcome.conflict, 'conflict', {'message': e.message});
  } on OverlapWarning catch (e) {
    return RemoteCommandResult(CommandOutcome.conflict, 'overlap', {'message': e.message});
  } on FinanceVersionConflict {
    return RemoteCommandResult(CommandOutcome.conflict, 'conflict', {'message': 'Ödeme bilgisi değişti; yenileyip tekrar deneyin', 'revision': store.read().revision});
  } on PayrollConflict catch (e) {
    return RemoteCommandResult(CommandOutcome.conflict, 'conflict', {'message': e.message, 'revision': store.read().revision});
  } on StaffConflict {
    return RemoteCommandResult(CommandOutcome.conflict, 'conflict', {'message': 'Veriler değişti; yenileyip tekrar deneyin', 'revision': store.read().revision});
  } on FormatException catch (e) {
    final mismatch = e.message == 'Request ID reused with different payload';
    return _reject(mismatch ? 'idempotency_payload_mismatch' : 'invalid_request', mismatch ? 'İstek kimliği farklı içerikle tekrar kullanıldı' : e.message);
  }
}

/// Commands that only write staff, salary, finance or menu records. After a
/// lost local write they may run again; anything that prints, touches an order
/// or calls a platform may not.
const _replayable = {'manualWork', 'manualPlan', 'weekSubmit', 'payReceived', 'profileName', 'shift', 'shiftCorrect',
  'menuSale', 'financeGeneric', 'financeWrite'};

bool isReplayableCommand(Map<String, dynamic> envelope) => _replayable.contains(_routes['${envelope['action_type']}']?.kind);

/// Runs a command again that the cloud holds as confirmed by this POS but
/// whose local write is gone (sync_recovery.dart), as of the moment it was
/// written. A command this database still has returns its receipt.
RemoteCommandResult replayConfirmedCommand(PosStore store, Map<String, dynamic> envelope) {
  if (!isReplayableCommand(envelope)) return _reject('not_replayable', 'Bu işlem yeniden uygulanamaz');
  final written = _writtenAt(envelope);
  final at = written?.add(const Duration(milliseconds: 1));
  var result = executeRemoteCommand(store, envelope, now: at);
  // The record was changed on this computer after the loss: both stay.
  if (result.outcome == CommandOutcome.conflict && envelope['action_type'] == 'work_save' && written != null) {
    if (_check(store, envelope, at) case final _Checked c when c.body['id'] != null) {
      try {
        store.command('late_${envelope['request_id']}', c.body, (s) {
          if (!insertLostWorkEdit(s, c.body, actorId: c.employee['id'] as int, actorName: '${c.employee['name']}', writtenAt: written)) {
            throw const FormatException('Kayıt eşleştirilemedi');
          }
          return {'ok': true, 'id': c.body['id']};
        });
        result = RemoteCommandResult(CommandOutcome.confirmed, 'ok', {'id': c.body['id']});
      } on FormatException {/* the conflict stands */}
    }
  }
  // The cloud already has the answer of the first run.
  if (result.outcome == CommandOutcome.confirmed) {
    store.acknowledgeRemoteReport('${envelope['request_id']}', envelopeSha256(envelope));
  }
  return result;
}

/// Calls the delivery platform (Trendyol Go today). Returns whether the
/// platform confirmed the new status. Only [PlatformPreflightException]
/// proves a failure BEFORE external I/O. A generic FormatException can be a
/// malformed response AFTER acceptance and therefore means unknown outcome.
typedef PlatformCall = Future<bool> Function(Json order, String action, {int? preparationMinutes});

/// Sends one Google review reply through the POS's Google sign-in.
typedef GoogleReplyCall = Future<void> Function(String reviewId, String comment);

class PlatformPreflightException extends FormatException {
  const PlatformPreflightException(super.message);
}

/// Like [executeRemoteCommand], plus platform actions. The attempt is stored
/// before the external call; a repeat of an interrupted attempt returns
/// `reconciliation_required` instead of calling the platform again.
Future<RemoteCommandResult> executeRemoteCommandAsync(
  PosStore store,
  Map<String, dynamic> envelope, {
  PlatformCall? platform,
  GoogleReplyCall? google,
  DateTime? now,
  bool Function()? executionGuard,
}) async {
  final checked = _check(store, envelope, now);
  if (checked is RemoteCommandResult) return checked;
  final c = checked as _Checked;
  if (c.route.kind == 'google') return _googleReply(store, envelope, c, google, now, executionGuard);
  if (c.route.kind != 'platform') return executeRemoteCommand(store, envelope, now: now, executionGuard: executionGuard);

  final requestId = '${envelope['request_id']}';
  final sha = envelopeSha256(envelope);
  final previous = store.platformAttempt(requestId);
  if (previous != null) {
    if (previous['payload_sha256'] != sha) {
      return _reject('idempotency_payload_mismatch', 'İstek kimliği farklı içerikle tekrar kullanıldı');
    }
    final stored = Map<String, dynamic>.from(previous['result'] as Map);
    return switch (previous['state']) {
      'confirmed' => RemoteCommandResult(CommandOutcome.confirmed, 'ok', stored),
      'rejected' => RemoteCommandResult(CommandOutcome.rejected, '${stored['code'] ?? 'invalid_request'}', stored),
      _ => const RemoteCommandResult(CommandOutcome.reconciliationRequired, 'reconciliation_required',
          {'message': 'Önceki deneme yarıda kaldı; platform panelinden durumu kontrol edin'}),
    };
  }
  final expired = _expiry(envelope, c.route, now);
  if (expired != null) return expired;
  if (platform == null) return _reject('platform_unavailable', 'Platform bağlantısı etkin değil');
  final packageId = '${c.body['packageId'] ?? ''}';
  final matches = asMaps(store.read().data['trendyolGoOrders'])
      .where((o) => packageId.isNotEmpty && '${o['packageId']}' == packageId)
      .toList();
  if(matches.isEmpty)return _reject('invalid_request', 'Sipariş bulunamadı');
  if(matches.length!=1)return _reject('ambiguous_platform_identity','Platform paket kimliği tek bir mağazayla eşleşmiyor');
  final order=matches.single;
  if (!store.remoteExecutionAllowed || executionGuard?.call() == false) {
    return _reject('execution_fenced', 'Komutun yürütme izni sona erdi');
  }
  if (!store.beginPlatformAttempt(requestId, sha)) {
    return const RemoteCommandResult(CommandOutcome.reconciliationRequired, 'reconciliation_required',
        {'message': 'Aynı işlem zaten yürütülüyor'});
  }
  final minutes = c.body['preparationMinutes'];
  try {
    final verified = await platform(order, '${c.body['action']}', preparationMinutes: minutes is int ? minutes : null);
    if (!verified) {
      final result = <String, dynamic>{'message': 'Platform işlemi doğrulanamadı; platform panelinden durumu kontrol edin'};
      store.finishPlatformAttempt(requestId, 'reconciliation_required', result);
      return RemoteCommandResult(CommandOutcome.reconciliationRequired, 'reconciliation_required', result);
    }
    final result = <String, dynamic>{'ok': true, 'verified': verified, 'by': c.employee['name']};
    store.finishPlatformAttempt(requestId, 'confirmed', result);
    return RemoteCommandResult(CommandOutcome.confirmed, 'ok', result);
  } on PlatformPreflightException catch (e) {
    final result = <String, dynamic>{'code': 'invalid_request', 'message': e.message};
    store.finishPlatformAttempt(requestId, 'rejected', result);
    return RemoteCommandResult(CommandOutcome.rejected, 'invalid_request', result);
  } catch (_) {
    final result = <String, dynamic>{'message': 'Platform yanıtı alınamadı; platform panelinden durumu kontrol edin'};
    store.finishPlatformAttempt(requestId, 'reconciliation_required', result);
    return RemoteCommandResult(CommandOutcome.reconciliationRequired, 'reconciliation_required', result);
  }
}

Future<RemoteCommandResult> _googleReply(PosStore store, Map<String, dynamic> envelope, _Checked c,
    GoogleReplyCall? google, DateTime? now, bool Function()? executionGuard) async {
  final requestId = '${envelope['request_id']}';
  final sha = envelopeSha256(envelope);
  final previous = store.platformAttempt(requestId);
  if (previous != null) {
    if (previous['payload_sha256'] != sha) {
      return _reject('idempotency_payload_mismatch', 'İstek kimliği farklı içerikle tekrar kullanıldı');
    }
    final stored = Map<String, dynamic>.from(previous['result'] as Map);
    return switch (previous['state']) {
      'confirmed' => RemoteCommandResult(CommandOutcome.confirmed, 'ok', stored),
      'rejected' => RemoteCommandResult(CommandOutcome.rejected, '${stored['code'] ?? 'invalid_request'}', stored),
      _ => const RemoteCommandResult(CommandOutcome.reconciliationRequired, 'reconciliation_required',
          {'message': 'Önceki yanıt denemesi yarıda kaldı; Google İşletme Profili’nden kontrol edin'}),
    };
  }
  final expired = _expiry(envelope, c.route, now);
  if (expired != null) return expired;
  final id = c.body['reviewId'], comment = c.body['comment'];
  if (c.body['confirmed'] != true || id is! String || id.isEmpty || comment is! String ||
      comment.trim().isEmpty || comment.length > 4096) {
    return _reject('invalid_request', 'Yanıt metni ve onay gerekli');
  }
  if (google == null) return _reject('google_unavailable', 'Google bağlantısı Nohut POS’ta etkin değil');
  if (!store.remoteExecutionAllowed || executionGuard?.call() == false) {
    return _reject('execution_fenced', 'Komutun yürütme izni sona erdi');
  }
  if (!store.beginPlatformAttempt(requestId, sha)) {
    return const RemoteCommandResult(CommandOutcome.reconciliationRequired, 'reconciliation_required',
        {'message': 'Aynı yanıt zaten gönderiliyor'});
  }
  try {
    await google(id, comment.trim());
    final result = <String, dynamic>{'ok': true, 'by': c.employee['name']};
    store.finishPlatformAttempt(requestId, 'confirmed', result);
    return RemoteCommandResult(CommandOutcome.confirmed, 'ok', result);
  } catch (_) {
    final result = <String, dynamic>{'message': 'Google yanıtı doğrulanamadı; Google İşletme Profili’nden kontrol edin'};
    store.finishPlatformAttempt(requestId, 'reconciliation_required', result);
    return RemoteCommandResult(CommandOutcome.reconciliationRequired, 'reconciliation_required', result);
  }
}

/// Re-queues ONE print whose outcome is uncertain ("Kontrol gerekli"), only
/// after the requester confirms the printer was checked — the same rule as
/// the Windows screens. Never creates a print for a job that printed fine.
Json retryAmbiguousPrint(PosStore store, Json payload) {
  if (payload['checked'] != true) throw const FormatException('Önce yazıcıyı kontrol edin');
  return store.command('${payload['requestId']}', payload, (s) {
    switch (payload['target']) {
      case 'kitchen':
      case 'payment':
        final job = (s['printJobs'] as List).cast<Map>().where((j) => payload['target'] == 'payment'
            ? j['kind'] == 'paymentReceipt' && j['receiptRequestId'] == payload['receiptRequestId']
            : j['kind'] != 'paymentReceipt' && j['orderId'] == payload['orderId'] && j['batchId'] == payload['batchId']).firstOrNull;
        if (job == null) throw const FormatException('Fiş bulunamadı');
        if (job['state'] != 'Kontrol gerekli') throw const FormatException('Bu fiş için tekrar yazdırma gerekmiyor');
        job['state'] = 'Bekliyor';
        job['manualAt'] = DateTime.now().toUtc().toIso8601String(); // a deliberate request
        return {'ok': true, 'target': payload['target']};
      case 'platform':
        final order = mutableTgoOrders(s).where((o) => tgoOrderKey(o) == payload['orderKey']).firstOrNull;
        if (order == null) throw const FormatException('Sipariş bulunamadı');
        if (order['kitchenPrintState'] != 'Kontrol gerekli' || !tgoKitchenActive(order)) {
          throw const FormatException('Bu fiş için tekrar yazdırma gerekmiyor');
        }
        order['kitchenPrintState'] = 'Bekliyor';
        order['kitchenQueuedAt'] = DateTime.now().toUtc().toIso8601String();
        return {'ok': true, 'target': 'platform'};
      default:
        throw const FormatException('Yazdırma hedefi geçersiz');
    }
  });
}

/// Satıştan kaldır / satışa aç for a POS menu product (`localMenu`). Old
/// orders are untouched (they store their own name and price). Campaigns,
/// internal products and the public QR menu are not changed here.
Json setProductSale(PosStore store, Json payload) {
  final active = payload['active'];
  if (active is! bool) throw const FormatException('Satış durumu geçersiz');
  return store.command('${payload['requestId']}', payload, (s) {
    final product = ((s['localMenu'] ?? const []) as List).cast<Map>().where((p) => p['id'] == payload['productId']).firstOrNull;
    if (product == null) throw const FormatException('Ürün bulunamadı');
    final staff = asMaps(s['employees']).firstWhere((e) => e['id'] == payload['staffId']);
    product['active'] = active;
    final notices = s.putIfAbsent('staffNotices', () => <dynamic>[]) as List;
    notices.add({
      'id': payload['requestId'],
      'staff': staff['name'],
      'action': '${product['name']}: ${active ? 'satışa açıldı' : 'satıştan kaldırıldı'}',
      'at': DateTime.now().toUtc().toIso8601String(),
    });
    return {'ok': true, 'productId': product['id'], 'active': active};
  });
}

/// Server side of the command queue (Supabase RPCs in production; a fake in
/// tests). Claims are leased: an unacknowledged claim becomes claimable
/// again, which is safe because execution is idempotent.
class CommandClaim {
  CommandClaim({required this.envelope, required this.generation, required this.leaseUntil});
  final Map<String, dynamic> envelope;
  final int generation;
  final DateTime leaseUntil;
  String get requestId => '${envelope['request_id']}';
}

abstract class CommandTransport {
  Future<List<CommandClaim>> claim({required int max});
  /// Live server authorization, epoch and lease check immediately before work.
  Future<bool> validate(CommandClaim claim);
  Future<void> complete(CommandClaim claim, Map<String, dynamic> result);
  /// Reports an already-durable result, including after lease/command expiry.
  Future<void> reportReceipt(String requestId, String fingerprint, Map<String, dynamic> result);
}

/// Polls the transport, executes on Windows, reports after COMMIT.
/// Single-flight; network calls never happen inside a SQLite transaction.
class RemoteCommandWorker {
  RemoteCommandWorker(this.store, this.transport, {DateTime Function()? clock, this.platform, this.google}) : _clock = clock ?? DateTime.now;

  /// Google review replies; null while Google is not connected on this POS.
  final GoogleReplyCall? google;

  final PosStore store;
  final CommandTransport transport;

  /// Delivery-platform caller; null while no integration can write.
  final PlatformCall? platform;
  final DateTime Function() _clock;
  Future<int>? _running;

  /// Last error from the transport (shown as "Bekleyen işlemler" status).
  Object? lastError;
  /// Allowlisted diagnostic stage; never contains an envelope or credential.
  String? failureStage;

  Future<int> runOnce({int max = 20}) => _running ??= _run(max).whenComplete(() => _running = null);

  Future<int> _run(int max) async {
    lastError = null;
    failureStage = null;
    if (!store.remoteExecutionAllowed) {
      failureStage = 'execution_blocked';
      return 0;
    }
    var done = 0;
    try {
      failureStage = 'receipt';
      for (final report in store.pendingRemoteReports()) {
        await transport.reportReceipt(report['request_id'] as String,
            report['envelope_sha256'] as String, report['result'] as Map<String, dynamic>);
        store.acknowledgeRemoteReport(report['request_id'] as String, report['envelope_sha256'] as String);
        done++;
      }
      failureStage = 'claim';
      final batch = await transport.claim(max: max);
      for (final claim in batch) {
        failureStage = 'lease';
        if (claim.generation < 1 || !_clock().toUtc().isBefore(claim.leaseUntil)) return done;
        failureStage = 'validation';
        if (!await transport.validate(claim)) return done;
        // Stop this batch rather than executing a later dependent Mesai first.
        failureStage = 'lease';
        if (!_clock().toUtc().isBefore(claim.leaseUntil)) return done;
        failureStage = 'execution';
        final envelope = claim.envelope;
        final result = await executeRemoteCommandAsync(store, envelope, platform: platform, google: google, now: _clock(),
            executionGuard: () => _clock().toUtc().isBefore(claim.leaseUntil));
        // Local state is committed (or nothing changed) before reporting.
        failureStage = 'completion';
        await transport.complete(claim, result.toJson());
        store.acknowledgeRemoteReport(claim.requestId, envelopeSha256(envelope));
        done++;
      }
      failureStage = null;
      lastError = null;
    } catch (e) {
      lastError = e;
    }
    return done;
  }
}

