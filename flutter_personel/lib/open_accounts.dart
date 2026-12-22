/// Açık Hesaplar on the phone (owner 2026-12-22): Gel-Al orders with a name
/// belong to that person's account, not to "Bekleyen Gel-Al", and one slip
/// prints all of them. Nohut POS decides which orders form an account; the
/// amounts come from the live orders.
library;

import 'package:flutter/material.dart';

import 'models.dart';
import 'pos_api.dart' show Json, money, rows;
import 'style.dart';
import 'tables_board.dart' show OpenOrderRow, boardDue;

class OpenAccount {
  const OpenAccount({required this.name, required this.orders, required this.posDueCents, required this.anyOrderId, this.named = true});
  final String name;
  /// False: Nohut POS has not reported the customer's name yet.
  final bool named;
  /// Still open, oldest first.
  final List<Json> orders;
  /// The balance Nohut POS reported; the print command carries it.
  final int posDueCents;
  final int anyOrderId;
  int get dueCents => orders.fold(0, (n, o) => n + boardDue(o));
}

/// [state] is the staff state: `openAccounts` from Nohut POS and live `orders`.
List<OpenAccount> openAccountsOf(Json state) {
  final live = {for (final o in rows(state['orders'])) if (o['id'] is int && o['closed'] != true && o['cancelled'] != true) o['id'] as int: o};
  final result = <OpenAccount>[];
  for (final a in rows(state['openAccounts'])) {
    final name = '${a['name'] ?? ''}'.trim();
    final orders = [for (final r in rows(a['orders'])) if (live[r['id']] case final Json o) o]
      ..sort((x, y) => '${x['createdAt']}'.compareTo('${y['createdAt']}'));
    if (name.isEmpty || orders.isEmpty) continue;
    result.add(OpenAccount(name: name, orders: orders, posDueCents: a['dueCents'] is int ? a['dueCents'] as int : 0,
        anyOrderId: orders.first['id'] as int));
  }
  // An older Nohut POS sends only which orders are of the same customer.
  if (state['openAccountsReported'] == false) {
    final byCustomer = <int, List<Json>>{};
    for (final o in live.values) {
      if (o['source'] == 'Gel-Al' && o['customerLocalId'] is int && boardDue(o) > 0) (byCustomer[o['customerLocalId'] as int] ??= []).add(o);
    }
    for (final orders in byCustomer.values) {
      orders.sort((x, y) => '${x['createdAt']}'.compareTo('${y['createdAt']}'));
      result.add(OpenAccount(name: 'Kayıtlı müşteri', orders: orders, named: false, anyOrderId: orders.first['id'] as int,
          posDueCents: orders.fold(0, (n, o) => n + boardDue(o))));
    }
  }
  return result..sort((a, b) => b.dueCents.compareTo(a.dueCents));
}

String accountNameKey(String v) => v.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

String _day(Object? iso) {
  final d = DateTime.tryParse('$iso')?.toUtc().add(const Duration(hours: 3));
  return d == null ? '' : '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}';
}

class OpenAccountRow extends StatelessWidget {
  const OpenAccountRow({super.key, required this.account, required this.onTap});
  final OpenAccount account;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final n = account.orders.length;
    return Card(
      key: ValueKey('account-${account.anyOrderId}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(padding: const EdgeInsets.fromLTRB(14, 12, 12, 12), child: Row(children: [
          CircleAvatar(radius: 19, backgroundColor: NohutStyle.goldSoft, child: Text(account.name.characters.first.toUpperCase(),
              style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xff3d300b)))),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(account.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: nc.ink)),
            Text('$n sipariş · ${n > 1 ? 'ilki ' : ''}${_day(account.orders.first['createdAt'])}'
                '${account.named ? '' : ' · adı Nohut POS açılınca gelir'}',
                style: TextStyle(fontSize: 12.5, color: nc.muted)),
          ])),
          Text(money(account.dueCents), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: nc.ink)),
          Icon(Icons.chevron_right, color: nc.muted),
        ])),
      ),
    );
  }
}

/// One person's account: the orders, and one slip for all of them.
Future<void> showOpenAccount(BuildContext context, OpenAccount account, {
  required ValueChanged<Json> onOrder,
  required VoidCallback onPrint,
}) => showModalBottomSheet<void>(
  context: context, isScrollControlled: true, showDragHandle: true,
  builder: (ctx) {
    final nc = ctx.nohut;
    return SafeArea(child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * .85),
      child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
        Text(account.name, key: const ValueKey('account-name'),
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: nc.heading)),
        const SizedBox(height: 4),
        Text('${account.orders.length} ödenmemiş sipariş', style: TextStyle(color: nc.muted)),
        const SizedBox(height: 8),
        Text(money(account.dueCents), key: const ValueKey('account-due'),
            style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: nc.heading)),
        const SizedBox(height: 12),
        if (!account.named) Text('Müşterinin adı, güncel Nohut POS bilgisayarda açılınca görünür.',
            style: TextStyle(color: nc.muted, height: 1.35))
        else FilledButton.icon(
          key: const ValueKey('account-print'),
          onPressed: () { Navigator.pop(ctx); onPrint(); },
          icon: const Icon(Icons.print_outlined),
          label: Text(account.orders.length > 1 ? 'Tümünün Fişini Yazdır' : 'Hesap Fişi Yazdır')),
        const SizedBox(height: 12),
        for (final o in account.orders) ...[
          Padding(padding: const EdgeInsets.fromLTRB(4, 4, 4, 4), child: Text('${_day(o['createdAt'])} · ${orderLabel(o)}',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: nc.muted))),
          OpenOrderRow(order: o, now: DateTime.now(), onTap: () { Navigator.pop(ctx); onOrder(o); }),
        ],
      ]),
    ));
  },
);
