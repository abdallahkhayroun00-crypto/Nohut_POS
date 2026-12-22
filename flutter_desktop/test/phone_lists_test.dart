// Owner 2026-12-22: campaigns and Açık Hesaplar on the phones. Synthetic data.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/campaign_menu.dart';
import 'package:nohut_falafel_desktop/cloud_projection_reporter.dart';
import 'package:nohut_falafel_desktop/customer_accounts.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/remote_commands.dart';

final now = DateTime.utc(2026, 12, 22, 10);
Map<String, dynamic> envelope(String type, Map<String, dynamic> payload, String id) => {
  'request_id': id, 'action_type': type, 'client': 'personel',
  'actor': {'employee_id': 2, 'is_owner': false, 'grants': ['orders.create', 'receipts.print'], 'permission_version': 1},
  'issued_at': now.toIso8601String(), 'expires_at': now.add(const Duration(minutes: 5)).toIso8601String(),
  'payload': payload, 'payload_sha256': payloadSha256(payload),
};

void main() {
  late Directory dir;
  late PosStore store;
  var n = 0;
  RemoteCommandResult run(String type, Map<String, dynamic> p) =>
      executeRemoteCommand(store, envelope(type, p, 'cmd_list_${++n}'), now: now.add(const Duration(seconds: 2)));
  Map<String, dynamic> order(Map<String, dynamic> customer, {int product = 0, int price = 14000}) => {
    'expectedRevision': 0, 'source': 'Gel-Al', 'table': null, 'pickupChannel': 'Tezgahtan', 'serviceMode': 'Paket',
    'customer': customer,
    'lines': [{'productId': product, 'qty': 1, 'expectedPriceCents': price, 'note': '', 'removed': []}]};
  setUp(() {
    n = 0;
    dir = Directory.systemTemp.createTempSync('nohut-lists');
    store = PosStore(databaseFile: '${dir.path}/db');
    expect(store.replace({
      ...emptyPosState(),
      'localMenu': [{'id': 0, 'name': 'Falafel', 'category': 'wrap', 'price': 140}],
      'qrCampaigns': [
        {'id': 'syn-menu', 'active': true, 'price': 250, 'title': {'tr': 'Sentetik Menü'}, 'items': [{'tr': '2 Falafel'}]},
        {'id': 'syn-old', 'active': true, 'price': 1, 'title': {'tr': 'Eski'}, 'items': [{'tr': 'Falafel'}], 'endsAt': '2020-01-01T00:00:00Z'},
      ],
      'settings': {'autoPrint': false},
    }, store.read().revision).ok, true);
  });
  tearDown(() { store.dispose(); dir.deleteSync(recursive: true); });

  test('extras hold valid campaigns and Ek Lavaş, not the catalogue; the phone can order one', () {
    final extras = orderingExtras(store.read().data);
    expect(extras.map((p) => p['name']), containsAll(['Sentetik Menü', 'Ek Lavaş']));
    expect(extras.map((p) => p['name']), isNot(anyOf(contains('Falafel'), contains('Eski'))));
    final r = run('create_order', order({}, product: campaignProductId('syn-menu'), price: 25000));
    expect(r.outcome, CommandOutcome.confirmed, reason: '${r.result}');
    final line = asMaps(asMaps(asMaps(store.read().data['orders']).single['batches']).single['lines']).single;
    expect(line['campaignId'], 'syn-menu');
    expect(asMaps(line['components']), hasLength(2));
    // The phone can send every product of the menu with its own options.
    final menu = extras.firstWhere((p) => p['name'] == 'Sentetik Menü');
    final parts = asMaps(menu['components']);
    final cut = -(cents(parts.first['price']) / 2).round();
    final sent = order({}, product: menu['id'] as int, price: 25000);
    (sent['lines'] as List).first['components'] = [
      {'slot': 0, 'productId': parts[0]['productId'], 'qty': 1, 'removed': ['Nane'], 'note': 'İndirim %50', 'adjustmentCents': cut},
      {'slot': 1, 'productId': parts[1]['productId'], 'qty': 1, 'removed': <String>[], 'note': 'soğuk'}];
    final r2 = run('create_order', sent);
    expect(r2.outcome, CommandOutcome.confirmed, reason: '${r2.result}');
    final saved = asMaps(asMaps(asMaps(store.read().data['orders']).last['batches']).single['lines']).single;
    expect(cents(saved['price']), 25000 + cut);
    expect([for (final c in asMaps(saved['components'])) c['note']], ['İndirim %50', 'soğuk']);
  });

  test('order screens list the best sellers first; today and cancelled orders do not count', () {
    Json sale(String day, int id, int qty, {bool cancelled = false, String source = 'Masa'}) => {
      'numberDay': day, 'source': source, 'cancelled': cancelled,
      'batches': [{'lines': [{'productId': id, 'qty': qty, 'price': 10}]}],
    };
    final state = <String, dynamic>{
      'localMenu': [for (var i = 1; i <= 4; i++) {'id': i, 'name': 'P$i', 'category': 'plate', 'price': 10, 'active': true}],
      'orders': [
        sale('2026-12-20', 3, 2), sale('2026-12-21', 3, 3, source: 'Gel-Al'), sale('2026-12-21', 2, 4),
        sale('2026-12-22', 1, 50), sale('2026-12-21', 4, 50, cancelled: true), sale('2026-08-01', 4, 50),
      ],
    };
    final now = DateTime.utc(2026, 12, 22, 9);
    expect(bestSellerIds(state, now: now), [3, 2]);
    expect(productsBySales(state, now: now).take(4).map((p) => p['id']), [3, 2, 1, 4]);
  });

  test('a named phone order is an open account; a second one joins it; one slip prints both', () {
    expect(run('create_order', order({'name': 'Sentetik Kişi', 'time': '13:00'})).outcome, CommandOutcome.confirmed);
    expect(run('create_order', order({})).outcome, CommandOutcome.confirmed); // nameless: never an account
    var rows = openAccountRows(store.read().data);
    expect(rows.single['name'], 'Sentetik Kişi');
    final first = (rows.single['orders'] as List).single['id'] as int;
    expect(run('create_order', order({'accountOrderId': first})).outcome, CommandOutcome.confirmed);
    rows = openAccountRows(store.read().data);
    expect(rows.single['orders'], hasLength(2));
    expect(rows.single['dueCents'], 28000);
    expect(savedCustomers(store.read().data), hasLength(1));

    expect(run('print_account', {'orderId': first, 'expectedDueCents': 14000}).outcome, CommandOutcome.rejected);
    expect(run('print_account', {'orderId': first, 'expectedDueCents': 28000}).outcome, CommandOutcome.confirmed);
    final slip = asMaps(store.read().data['printJobs']).where((j) => j['kind'] == 'paymentReceipt').single;
    expect(slip['text'], allOf(contains('Sentetik Kişi'), contains('2 ödenmemiş sipariş')));
    expect(openAccountRows(store.read().data).single['dueCents'], 28000); // nothing paid
  });

  test('an unknown account is refused', () {
    expect(run('create_order', order({'accountOrderId': 99})).outcome, CommandOutcome.rejected);
    expect(asMaps(store.read().data['orders']), isEmpty);
  });

  test('the lists are sent once per change and never carry a phone number', () async {
    store.command('seed_account', {}, (s) {
      final id = savePickupCustomer(s, name: 'Sentetik Kişi', phone: '0000 111 2233');
      newLocalOrder(state: s, source: 'Gel-Al', table: null, cashier: 'Test', customer:
          {'id': id, 'name': 'Sentetik Kişi', 'phone': '0000 111 2233'},
          productLines: [{'productId': 0, 'name': 'Falafel', 'price': 140, 'qty': 1, 'removed': [], 'note': ''}]);
      return {'ok': true};
    });
    final sent = <String>[], bodies = <String>[], reporter = PhoneListsReporter();
    Future<void> push() async {
      final s = store.read();
      await reporter.push(state: s.data, revision: s.revision, now: now,
          report: (k, p) async { sent.add(k); bodies.add(jsonEncode(p)); });
    }
    await push();
    await push();
    expect(sent, ['ordering_menu', 'open_accounts']);
    expect(bodies.join(), contains('Sentetik Kişi'));
    expect(bodies.join().replaceAll(' ', ''), isNot(contains('0001112233')));
  });
}
