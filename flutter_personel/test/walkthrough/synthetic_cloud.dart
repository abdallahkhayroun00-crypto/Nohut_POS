// A small synthetic restaurant behind the real cloud app: every read the app
// makes is answered, every command is accepted and confirmed "by the POS".
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/cloud_link.dart';
import 'package:nohut_personel/cloud_session.dart';
import 'package:nohut_personel/offline.dart' show CopyStore, OfflineCopies;

class MemStore implements SessionStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String key) async => m[key];
  @override
  Future<void> write(String key, String? value) async => value == null ? m.remove(key) : m[key] = value;
}

class MemCopies implements CopyStore {
  final m = <String, (String, DateTime)>{};
  @override
  Future<(String, DateTime)?> get(String name) async => m[name];
  @override
  Future<void> put(String name, String text) async => m[name] = (text, DateTime.now());
  @override
  Future<void> touch(String name) async { if (m[name] case final x?) m[name] = (x.$1, DateTime.now()); }
  @override
  Future<void> clear() async => m.clear();
}

String _two(int v) => v.toString().padLeft(2, '0');

class SyntheticCloud {
  /// Personel may change amounts too (the owner decides it per role).
  bool staffEdits = false;
  final commands = <Map<String, dynamic>>[];
  /// What was planned for somebody, as the week view gives it back.
  final staffPlans = <Map<String, dynamic>>[];
  final unknown = <String>{};
  final decided = <String, String>{};
  final edits = <String, Map<String, dynamic>>{};
  final cancelled = <String>[];
  final now = DateTime.now().toUtc();
  bool varim = true;
  String? appLanguage;
  final claims = <Map<String, dynamic>>[], parts = <Map<String, dynamic>>[];
  final profile = <String, dynamic>{'name': 'Test Personel'};
  Map<String, dynamic> _claim(String id, String kind, int cents, String what, {String? place, String name = 'Test Personel', String state = 'open', String? method}) => {
        'id': id, 'employeeId': 3, 'name': name, 'kind': kind, 'date': day(-1), 'amountCents': cents, 'what': what, 'place': place,
        'state': state, 'method': method, 'createdAt': ago(300), 'decidedAt': state == 'open' ? null : ago(60)};

  DateTime get _local => now.add(const Duration(hours: 3));
  String day([int offset = 0]) {
    final d = _local.add(Duration(days: offset));
    return '${d.year}-${_two(d.month)}-${_two(d.day)}';
  }
  int get _wd => _local.weekday - 1;
  String ago(int minutes) => now.subtract(Duration(minutes: minutes)).toIso8601String();

  Map<String, dynamic> _order(int id, String source, int cents, int minutes, {int? table, int paid = 0, String status = 'Hazırlanıyor'}) => {
        'id': id, 'dailyNumber': id, 'numberDay': day(), 'source': source, if (table != null) 'table': table,
        'createdAt': ago(minutes), 'serviceStatus': status, 'customer': source == 'Gel-Al' ? {'time': '20:30', 'channel': 'Telefon'} : null,
        'totalCents': cents, 'paidCents': paid, 'dueCents': cents - paid,
        'batches': [{'id': 1, 'at': ago(minutes), 'staff': 'Test Personel', 'lines': [
          {'key': 'l1', 'productId': 1, 'name': 'Falafel Dürüm', 'qty': 2, 'price': (cents - 4000) / 200, 'voided': false, 'note': '', 'removed': []},
          {'key': 'l2', 'productId': 2, 'name': 'Ayran', 'qty': 1, 'price': 40, 'voided': false, 'note': '', 'removed': []},
          if (table == 3) {'key': 'l3', 'productId': -100007, 'name': 'Öğrenci Menüsü', 'qty': 1, 'price': 0, 'voided': false, 'note': '', 'removed': [],
            'components': [{'name': 'Falafel Dürüm', 'removed': ['Nane'], 'note': 'Acısız'}, {'name': 'Ayran', 'removed': [], 'note': ''}]}]}],
        'guestChecks': [],
      };

  Map<String, dynamic> _done(String source, int cents, int minutes, {String? status, int? table, bool closed = true}) => {
        'source': source, 'totalCents': cents, 'createdAt': ago(minutes), 'closed': closed, 'cancelled': false, 'dailyNumber': minutes % 50,
        if (table != null) 'table': table, if (status != null) 'status': status,
        if (source == 'Masa' || source == 'Gel-Al') ...{'paidCents': closed ? cents : 0, 'dueCents': closed ? 0 : cents},
      };

  late final liveOrders = [
    {'source': 'Trendyol Go', 'packageId': 'p1', 'orderNumber': '900112', 'status': 'Created', 'createdAt': ago(3), 'totalCents': 31000,
      'customerNote': 'Acılı olsun', 'lines': [{'name': 'Falafel Dürüm', 'qty': 2, 'options': ['Büyük'], 'removed': ['Soğan'], 'extras': []}]},
    {'source': 'Trendyol Go', 'packageId': 'p2', 'orderNumber': '900113', 'status': 'Picking', 'createdAt': ago(12), 'totalCents': 22000,
      'lines': [{'name': 'Humus Tabağı', 'qty': 1}]},
  ];

  Map<String, dynamic> get staffState => {
        'floorPlan': {}, 'platformWritable': {}, 'staffNotices': [],
        'employees': [{'id': 3, 'localId': 3, 'name': 'Test Personel', 'active': true}, {'id': 4, 'localId': 4, 'name': 'İkinci Personel', 'active': true}],
        'localMenu': [
          {'id': 1, 'name': 'Falafel Dürüm', 'category': 'Dürümler', 'price': 140.0, 'active': true, 'soldOut': false},
          {'id': 2, 'name': 'Ayran', 'category': 'İçecekler', 'price': 40.0, 'active': true, 'soldOut': false},
          {'id': 3, 'name': 'Humus Tabağı', 'category': 'Tabaklar', 'price': 165.0, 'active': true, 'soldOut': true}],
        'orders': [_order(41, 'Masa', 32000, 25, table: 3), _order(42, 'Gel-Al', 18000, 8), _order(43, 'Masa', 50000, 70, table: 5, paid: 20000)],
        'onlineOrders': [],
        'waitingOrders': [if (posOff) for (final c in commands) if (const {'create_order', 'add_order_items'}.contains(c['p_action'])) {
          ...(c['p_payload'] as Map), 'requestId': c['p_request_id'], 'action': c['p_action'] == 'create_order' ? 'create' : 'add',
          'by': 'Test Personel', 'issuedAt': ago(0), 'state': 'waiting'}],
      };
  /// Synthetic Tarifler.
  late final recipes = <String, Map<String, dynamic>>{'11111111-1111-4111-8111-111111111101': {
    'id': '11111111-1111-4111-8111-111111111101', 'name': 'Deneme Sosu', 'version': 1, 'deleted': false, 'note': 'Hepsini karıştır.',
    'updatedAt': ago(500), 'updatedBy': 'İkinci Personel', 'madeAt': null, 'madeBy': null,
    'items': [{'text': 'Yoğurt', 'amount': '1 kase'}, {'text': 'Tuz', 'amount': '2 kaşık'}, {'text': 'Maydanoz', 'part': 'Üst'}]}};
  /// Nohut POS is off: commands stay pending.
  bool posOff = false;

  Map<String, dynamic> overview(String d) {
    final today = d == day();
    final orders = [
      _done('Masa', 42000, 200), _done('Gel-Al', 16500, 150), _done('Yemeksepeti', 22400, 160, status: 'Delivered'),
      _done('Migros Yemek', 18900, 120, status: 'Delivered'), _done('Trendyol Go', 26000, 100, status: 'Delivered'),
      if (today) _done('Masa', 31500, 25, table: 3, closed: false)];
    return {
      'day': d, 'cashCents': 42000, 'cardCents': 16500, 'orderCount': orders.length, 'orders': orders,
      'openAccounts': orders.where((o) => o['closed'] == false).toList(),
      'online': orders.where((o) => o['status'] != null).toList(),
      'employees': [{'name': 'Test Personel', 'active': true, 'role': 'Personel'}, {'name': 'İkinci Personel', 'active': true}],
      'products': [], 'hourly': [], 'team': {'week': {'start': day(-_wd), 'end': day(6 - _wd), 'people': [
        {'id': 'a', 'name': 'Test Personel', 'payType': 'Saatlik', 'rateCents': 10000, 'plannedMinutes': 600, 'workedMinutes': 420,
          'earnedCents': 70000, 'open': true, 'days': {for (var i = 0; i < 7; i++) day(i - _wd): {
            'plans': [{'start': '11:00', 'end': '16:00'}],
            'shifts': i <= _wd ? [{'start': '11:05', 'end': '16:02', 'minutes': 297}] : []}}}]}},
    };
  }

  Map<String, dynamic> ownWeek(String start) => start.compareTo(day(-_wd)) > 0 ? {
        // A coming week: five planned days, nothing worked, no pay yet.
        'status': 'ok', 'today': day(), 'employee': {'id': 3, 'name': 'Test Personel', 'active': true},
        'week': {'weekStart': start, 'weekEnd': _plus(start, 6), 'work': [],
          'plans': [for (final i in [0, 1, 2, 4, 5]) {'id': 'f$i', 'updatedAt': ago(9000), 'date': _plus(start, i), 'start': '10:30', 'end': '21:30',
              'endsNextDay': false, 'dayOff': false, 'breakMinutes': 0, 'note': null, 'cancelled': false},
            {'id': 'f3', 'updatedAt': ago(9000), 'date': _plus(start, 3), 'start': '00:00', 'end': '00:00', 'endsNextDay': false, 'dayOff': true, 'breakMinutes': 0, 'cancelled': false}],
          'status': {'submission': 'Taslak', 'submittedAt': null, 'workedMinutes': 0, 'plannedMinutes': 3300}},
      } : {
        'status': 'ok', 'today': day(),
        'employee': {'id': 3, 'name': 'Test Personel', 'active': true},
        'week': {
          'weekStart': start, 'weekEnd': _plus(start, 6),
          'plans': [{'id': 'p1', 'updatedAt': ago(9000), 'date': _plus(start, 1), 'start': '10:00', 'end': '18:00',
            'endsNextDay': false, 'dayOff': false, 'breakMinutes': 0, 'note': null, 'cancelled': false}],
          'work': [{'id': 's1', 'updatedAt': ago(9000), 'start': '${start}T07:00:00Z', 'end': '${start}T15:30:00Z',
            'source': 'manual', 'breakMinutes': 0, 'note': 'öğle', 'voided': false}],
          'status': {'submission': 'Taslak', 'submittedAt': null, 'workedMinutes': 510, 'plannedMinutes': 480},
          'pay': {'payrollEligible': true, 'payType': 'Saatlik', 'rateCents': 15000, 'earnedCents': 127500, 'paidCents': 0,
            'remainingCents': 127500, 'financialStatus': 'Ödenmedi', 'overdue': false, 'lastPaidOn': null},
        },
      };
  /// Three synthetic people; a Yönetici's answer also has the rate.
  Map<String, dynamic> teamWeek(String start, bool boss) {
    String at(String d, String hm) => DateTime.parse('${d}T$hm:00+03:00').toUtc().toIso8601String();
    Map<String, dynamic> plan(String id, int i, String a, String b, {bool off = false}) => {'id': id, 'updatedAt': ago(9000), 'date': _plus(start, i),
      'start': off ? '00:00' : a, 'end': off ? '00:00' : b, 'endsNextDay': !off && b.compareTo(a) <= 0, 'dayOff': off, 'breakMinutes': 0};
    final here = start == day(-_wd), past = start.compareTo(day(-_wd)) < 0;
    bool done(int i) => past || here && i < _wd;
    Map<String, dynamic> person(int id, String name, List<Map<String, dynamic>> plans, List<Map<String, dynamic>> work, {List<Object> writes = const []}) => {
      'id': id, 'name': name, 'photoUrl': null, 'me': !boss && id == 3, 'plans': plans, 'work': work, 'writes': [...writes, ...staffPlans.where((w) => (w['payload'] as Map)['employeeId'] == id)],
      if (boss) ...{'payType': 'Saatlik', 'rateCents': 12000}};
    return {'status': 'ok', 'today': day(), 'weekStart': start, 'people': [
      person(2, 'İkinci Personel', [for (final i in [0, 1, 3, 4, 5, 6]) plan('b$i', i, '18:00', '01:00'), plan('b2', 2, '', '', off: true)],
        [for (final i in [0, 1, 3]) if (done(i)) {'start': at(_plus(start, i), '18:05'), 'end': at(_plus(start, i + 1), '00:50'), 'breakMinutes': 0},
          if (here) {'start': ago(125), 'end': null, 'breakMinutes': 0}]),
      person(3, 'Test Personel', [for (final i in [0, 1, 2, 3, 4]) plan('a$i', i, '10:00', '18:00')],
        [for (var i = 0; i < 5; i++) if (done(i)) {'start': at(_plus(start, i), '10:00'), 'end': at(_plus(start, i), '18:30'), 'breakMinutes': 0}],
        // Written while Nohut POS is off, for Saturday of next week.
        writes: [{'requestId': 'r9', 'issuedAt': ago(9), 'state': 'pending', 'payload': {'action': 'plan_save', 'date': day(12 - _wd), 'start': '12:00', 'end': '20:00', 'dayOff': false}}]),
      person(4, 'Üçüncü Personel', const [], const []),
    ]};
  }
  static String _plus(String d, int n) => DateTime.parse('${d}T00:00:00Z').add(Duration(days: n)).toIso8601String().substring(0, 10);

  Object? _answer(String name, Map<String, dynamic> b, String role) {
    final boss = role == 'yonetici';
    switch (name) {
      case 'login' || 'unlock' || 'join' || 'join-status':
        return {'accessToken': 'jwt', 'expiresIn': 3600, 'session': {
          'status': 'ok', 'username': boss ? 'syn-yonetici' : 'syn-personel', 'role': boss ? 'Yönetici' : 'Personel', 'is_owner': boss,
          'has_pin': true, 'employee_id': 3, 'permission_version': 1,
          'grants': ['tables.view', 'menu.view', 'orders.create', 'orders.modify', 'orders.release', 'payments.take', 'online.view', 'online.act',
            'shifts.self', 'performance.self', 'reviews.view',
            if (boss || staffEdits) 'orders.edit',
            if (boss) ...['dashboard.view', 'staff.manage', 'sales.view', 'finance.view', 'google.view', 'reviews.reply', 'platform.view']]}};
      case 'logout': return {'ok': true};
      case 'nohut_recipes_view': return {'status': 'ok', 'recipes': [...recipes.values.where((r) => r['deleted'] != true)]};
      case 'nohut_recipe_save':
        final old = recipes[b['p_id']];
        if (old != null && old['version'] != b['p_version']) return {'status': 'changed', 'recipe': old};
        final r = {...?old, 'id': b['p_id'], 'name': b['p_name'], 'items': b['p_items'], 'note': b['p_note'], 'deleted': b['p_deleted'] == true,
          'version': (b['p_version'] as int) + 1, 'updatedAt': ago(0), 'updatedBy': 'Test Personel'};
        return {'status': 'ok', 'recipe': recipes['${b['p_id']}'] = r};
      case 'nohut_recipe_made':
        return {'status': 'ok', 'recipe': recipes['${b['p_id']}'] = {...recipes[b['p_id']]!, 'madeAt': ago(0), 'madeBy': 'Test Personel'}};
      case 'nohut_staff_state': return {'status': 'ok', 'state': staffState};
      case 'nohut_trendyol_live_view':
        return b['p_part'] == 'orders' ? {'status': 'ok', 'fresh': true, 'rev': 1, 'orders': liveOrders}
            : {'status': 'ok', 'updatedAt': ago(2), 'reviews': [{'platform': 'trendyol_go', 'reviewId': 't2', 'createdAt': ago(90),
                'average': 30, 'flavor': 40, 'service': 30, 'delivery': 20, 'comment': 'Kurye biraz geç kaldı.', 'products': ['Humus'], 'replyStatus': 'waiting'}]};
      case 'nohut_owner_overview': return {'status': 'ok', 'overview': overview('${b['p_day'] ?? day()}')};
      case 'nohut_staff_money_view':
        final base = [_claim('22222222-2222-4222-8222-222222222201', 'masraf', 34500, 'Domates ve limon', place: 'Pazar'),
          _claim('22222222-2222-4222-8222-222222222202', 'avans', 100000, 'Avans'),
          _claim('22222222-2222-4222-8222-222222222203', 'avans', 50000, 'Avans', state: 'paid', method: 'Havale/EFT')];
        final mine = [for (final c in [...claims, ...base]) {...c, if (decided[c['id']] != null) 'state': decided[c['id']], ...?edits[c['id']]}];
        final advances = [{'requestId': 'a1', 'employeeId': 3, 'name': 'Test Personel', 'kind': 'Avans', 'method': 'Nakit', 'amountCents': 100000,
          'paidOn': day(-1), 'weekStart': day(-_wd), 'note': null}];
        return {'status': 'ok', 'linked': true, 'manage': boss, 'canEdit': true, 'canReplace': true, 'today': day(), 'claims': mine, 'team': boss ? mine : null,
          'teamPayments': boss ? advances : null, 'teamReceived': boss ? <Object>[] : null,
          'payments': [...advances, {'kind': 'Ödeme', 'method': 'Nakit', 'amountCents': 420000, 'paidOn': day(-7), 'weekStart': day(-_wd - 14), 'note': null}],
          'received': [{'requestId': 'r1', 'kind': 'Ödeme', 'method': 'Havale/EFT', 'amountCents': 90000, 'paidOn': day(), 'weekStart': day(-_wd - 7), 'state': 'pending', 'message': null}]};
      case 'nohut_staff_claim_save':
        claims.add({..._claim('${b['p_id']}', '${b['p_kind']}', b['p_amount'] as int, '${b['p_what']}', place: b['p_place'] as String?), 'date': b['p_day']});
        return {'status': 'ok'};
      case 'nohut_staff_claim_edit':
        edits['${b['p_id']}'] = {'date': b['p_day'], 'amountCents': b['p_amount'], 'what': b['p_what'], 'place': b['p_place'],
          if (b['p_state'] != null) 'state': b['p_state']};
        return {'status': 'ok'};
      case 'nohut_staff_claim_part':
        parts.add(b);
        final rest = (b['p_expected'] as int) - (b['p_amount'] as int);
        edits['${b['p_id']}'] = {...?edits['${b['p_id']}'], 'amountCents': rest};
        claims.add({..._claim('${b['p_part_id']}', 'masraf', b['p_amount'] as int, 'Domates ve limon', place: 'Pazar', state: 'paid', method: '${b['p_method']}'), 'partOf': b['p_id'], 'byPerson': role != 'yonetici'});
        return {'status': 'ok'};
      case 'nohut_staff_received_cancel': cancelled.add('${b['p_request_id']}'); return {'status': 'ok'};
      case 'nohut_staff_claim_decide':
        if (decided.containsKey(b['p_id'])) return {'status': 'already_decided'};
        decided['${b['p_id']}'] = '${b['p_state']}';
        return {'status': 'ok'};
      case 'nohut_staff_profile_view':
        final p = {...profile, 'employeeId': 3, 'username': 'syn-personel', 'role': 'Personel', 'active': true};
        return {'status': 'ok', 'linked': true, 'manage': boss, 'mine': p, 'team': boss ? [
          {...p, 'phone': '+90 500 000 00 00', 'iban': 'TR330006100519786457841326', 'ibanName': 'Test Personel', 'birthDate': '2000-05-31'}] : null};
      case 'nohut_staff_profile_save':
        profile.addAll((b['p_profile'] as Map).cast<String, dynamic>());
        return {'status': 'ok', 'mine': profile};
      case 'account': return {'ok': true};
      case 'nohut_owner_orders_view':
        return {'status': 'ok', 'from': b['p_from'], 'to': b['p_to'], 'orders': [
          {'id': 'o1', 'channel': 'masa', 'number': 12, 'day': day(), 'time': '19:20', 'table': 'Masa 3', 'status': 'closed', 'cancelled': false, 'grossCents': 42000, 'paidCents': 42000, 'cut': 0, 'items': '2× Falafel Dürüm, 1× Ayran'},
          {'id': 'o2', 'channel': 'trendyol', 'number': 900112, 'day': day(), 'time': '18:05', 'table': null, 'status': 'Delivered', 'cancelled': false, 'grossCents': 26000, 'paidCents': null, 'cut': 0.354, 'items': '1× Humus Tabağı'},
          {'id': 'o3', 'channel': 'gel_al', 'number': 13, 'day': day(-1), 'time': '14:10', 'table': null, 'status': 'open', 'cancelled': false, 'grossCents': 18000, 'paidCents': 5000, 'cut': 0, 'items': '1× Falafel Dürüm'},
          {'id': 'o4', 'channel': 'migros', 'number': 7, 'day': day(-1), 'time': '13:00', 'table': null, 'status': 'Cancelled', 'cancelled': true, 'grossCents': 18900, 'paidCents': null, 'cut': 0.3, 'items': '1× Ayran'}]};
      case 'nohut_owner_overview_totals':
        return {'status': 'ok', 'totals': {'monthNetCents': 2010000, 'cuts': {'Trendyol Go': .354, 'Yemeksepeti': .34, 'Migros Yemek': .3},
          'service': {
            'today': {'deliveryMinutes': 12, 'deliveryOrders': 9, 'stayMinutes': 64, 'stayOrders': 5, 'tables': [{'table': 'Masa 3', 'orders': 4, 'cents': 96000}]},
            'month': {'deliveryMinutes': 14, 'deliveryOrders': 120, 'stayMinutes': 71, 'stayOrders': 69, 'tables': [{'table': 'Masa 5', 'orders': 24, 'cents': 1450000}]}},
          'monthCents': 2450000, 'monthOrders': 180, 'openAccountCents': 259500, 'openAccountOrders': 9}};
      case 'nohut_workforce_own_week': return ownWeek('${b['p_week_start'] ?? day(-_wd)}');
      case 'nohut_team_week_view': return teamWeek('${b['p_week_start'] ?? day(-_wd)}', boss);
      case 'nohut_work_writes': return {'status': 'ok', 'items': [for (final c in commands) if (posOff && c['p_action'] != 'pay_received')
        {'requestId': c['p_request_id'], 'issuedAt': '2026-01-01T10:00:00.123456+00:00', 'state': 'pending', 'payload': c['p_payload']}]};
      case 'nohut_app_language': return {'status': 'ok', 'lang': appLanguage = b['p_lang'] as String? ?? appLanguage};
      case 'nohut_staff_presence':
        if (b['p_on'] is bool) varim = b['p_on'] as bool;
        return {'status': 'ok', 'always': boss, 'on': boss || varim};
      case 'nohut_personal_performance_view':
        return {'status': 'ok', 'today': day(), 'performance': {'range': b['p_range'], 'from': day(), 'to': day(), 'orders': 3, 'tables': 2, 'pickups': 1,
          'additions': 4, 'cancelled': 0, 'openOrders': 1, 'salesCents': 31000, 'averageCents': 10333, 'activeDays': 1, 'workedMinutes': 450, 'note': '',
          'online': {'orders': 5, 'cents': 142000, 'channels': [{'source': 'trendyol', 'orders': 4, 'cents': 121000}, {'source': 'yemeksepeti', 'orders': 1, 'cents': 21000}]}}};
      case 'nohut_notifications_list':
        return {'status': 'ok', 'unreadCount': 1, 'syncMeta': {'stale': false, 'syncedAt': ago(150)}, 'items': [
          {'id': 'n1', 'category': 'order.table', 'title': 'Yeni sipariş · Masa 3', 'body': 'Test Personel', 'createdAt': ago(25), 'read': false},
          {'id': 'n2', 'category': 'review', 'title': 'Yeni Yorum · Google', 'body': '5', 'createdAt': ago(300), 'read': true}]};
      case 'nohut_notification_mark_read': return {'status': 'ok', 'marked': 1};
      case 'nohut_sync_watermark': return {'status': 'ok', 'marks': {'orders': '1'}};
      case 'nohut_link_requests':
        return {'status': 'ok', 'requests': boss ? [{'requestId': '11111111-1111-4111-8111-111111111111', 'username': 'yeni', 'client': 'personel',
          'role': 'Personel', 'label': 'Android', 'requestedAt': ago(5)}] : []};
      case 'nohut_decide_link': return {'status': b['p_approve'] == true ? 'approved' : 'rejected'};
      case 'nohut_payroll_week':
        return {'status': 'ok', 'ok': true, 'weekStart': b['p_week_start'] ?? day(-_wd - 7), 'today': day(), 'rows': [
          {'employeeId': 3, 'name': 'Test Personel', 'rate': {'payType': 'Saatlik', 'rateCents': 12000}, 'minutes': 960, 'earnedCents': 176000,
            'paidCents': 0, 'remainingCents': 176000, 'financialStatus': 'Ödenmedi', 'overdue': true, 'legacy': false}], 'payments': []};
      case 'nohut_sales_analytics_view':
        return {'status': 'ok', 'ok': true, 'sales': {'range': b['p_range'] ?? 'week', 'from': day(-4), 'to': day(), 'daily': [
          for (var i = -4; i <= 0; i++) {'day': day(i), 'netCents': 180000 + i * 9000, 'orderCount': 20 + i}],
          'totals': {'netCents': 1245000, 'cashCents': 520000, 'cardCents': 745000, 'refundCents': 20000, 'orderCount': 118, 'averageCents': 10551},
          'topProducts': [{'name': 'Falafel Dürüm', 'qty': 84, 'grossCents': 1176000}], 'online': {'orders': 14, 'grossCents': 238000}, 'note': ''}};
      case 'nohut_team_performance_view':
        return {'status': 'ok', 'ok': true, 'team': {'range': b['p_range'] ?? 'day', 'from': day(), 'to': day(), 'people': [
          {'employeeId': 3, 'name': 'Test Personel', 'active': true, 'orders': 6, 'tables': 5, 'pickups': 1, 'additions': 3, 'cancelled': 0,
            'openOrders': 1, 'salesCents': 84000, 'averageCents': 14000, 'activeDays': 1, 'workedMinutes': 450,
            'online': {'orders': 5, 'cents': 142000, 'channels': [{'source': 'trendyol', 'orders': 5, 'cents': 142000}]}}],
          'unassigned': {'orders': 0, 'salesCents': 0}, 'totals': {'orders': 6, 'salesCents': 84000, 'workedMinutes': 450}, 'note': ''}};
      case 'nohut_platform_cards_view':
        return {'cards': [{'provider': 'trendyol_go', 'connection': 'connected', 'working': 'open', 'verifiedStoreId': '1', 'verifiedStoreName': 'Örnek',
          'lastVerifiedAt': ago(3), 'canToggleStore': false}, {'provider': 'yemeksepeti', 'connection': 'notConnected', 'note': 'Bağlı değil.'}]};
      case 'nohut_finance_month_view':
        return {'status': 'ok', 'syncMeta': {'updatedAt': ago(10), 'sourceRevision': 10}, 'view': {'month': b['p_month'],
          'summary': {'localReceiptsCents': 900000, 'onlineKnownNetCents': 200000, 'onlineUnpricedGrossCents': 0, 'totalExpensesCents': 312000,
            'estimateCents': 788000, 'materialsCents': 12000, 'fixedCents': 300000, 'otherCents': 0},
          'materials': [{'id': 'm1', 'title': 'Domates', 'totalCents': 12000, 'date': day(), 'market': 'Örnek Market', 'recordType': 'quick', 'updatedAt': ago(60)}],
          'monthlyFixed': [{'id': 'f1', 'name': 'Kira', 'amountCents': 300000, 'category': 'Kira', 'updatedAt': ago(6000)}], 'fixedPayments': [],
          'platforms': [{'source': 'Trendyol Go', 'grossCents': 260000, 'netCents': 200000, 'deductionCents': 60000}], 'manualPlatformSales': [], 'other': [],
          'weeklyPayroll': []}};
      case 'nohut_owner_projection_view':
        return switch (b['p_kind']) {
          'market_prices' => {'status': 'ok', 'updatedAt': ago(20), 'payload': {'items': [
            {'key': 'nohut', 'title': 'Nohut 1 kg', 'market': 'Örnek Market', 'unit': '1 kg', 'priceCents': 8950, 'previousPriceCents': 7990, 'lastCheckedAt': ago(30)}]}},
          'google_profile' => {'status': 'ok', 'canReply': true, 'updatedAt': ago(8), 'payload': {'profile': {'title': 'Örnek'}, 'averageRating': 4.7,
            'totalReviewCount': 128, 'reviews': [{'reviewId': 'r2', 'starRating': 'THREE', 'comment': 'Paket geç geldi.', 'createTime': ago(600)}]}},
          'ordering_menu' => {'status': 'ok', 'updatedAt': ago(3), 'payload': {'kitchen': {'day': day(), 'falafel': 146, 'wraps': 31, 'onlineFalafel': 42, 'onlineWraps': 9, 'unlinked': 1,
              'history': {for (var i = 1; i <= 14; i++) day(-i): [120 + i * 3, 26 + i, 30, 6]}, 'before': [[0, 120, 26]], 'lastWeek': [[0, 160, 36]]}, 'popular': [3, 1, 2], 'products': [
            {'id': -100007, 'name': 'Öğrenci Menüsü', 'category': 'campaign', 'price': 180.0, 'active': true, 'description': {'tr': 'Falafel Dürüm + Ayran'},
              'components': [{'slot': 0, 'productId': 1, 'name': 'Falafel Dürüm', 'qty': 1, 'price': 140.0, 'description': {'tr': 'Falafel, humus, marul, domates, nane'}},
                {'slot': 1, 'productId': 2, 'name': 'Ayran', 'qty': 1, 'price': 40.0}]}],
            'descriptions': {'1': 'Falafel, humus, marul, domates, salatalık, nane, tarator sosu', '3': '4 falafel, 2 ıspanaklı sembusek, 3 sarma, babagannuş, humus'}}},
          'open_accounts' => {'status': 'ok', 'updatedAt': ago(3), 'payload': {'accounts': [
            {'name': 'Örnek Esnaf', 'dueCents': 18000, 'orders': [{'id': 42}]}]}},
          _ => {'status': 'empty'},
        };
      case 'nohut_enqueue_command':
        // The same request again is the same command.
        if (b['p_action'] == 'staff_plan_save' && !commands.any((c) => c['p_request_id'] == b['p_request_id'])) {
          staffPlans.add({'requestId': b['p_request_id'], 'issuedAt': DateTime.now().toUtc().toIso8601String(), 'state': 'confirmed', 'payload': b['p_payload']});
        }
        commands.add(b);
        return {'status': 'accepted', 'request_id': b['p_request_id']};
      case 'nohut_command_status':
        if (!commands.any((c) => c['p_request_id'] == b['p_request_id'])) return {'state': 'not_found'};
        if (refuse != null) return {'request_id': b['p_request_id'], 'state': 'rejected', 'result': {'message': refuse}};
        if (posOff) return {'request_id': b['p_request_id'], 'state': 'pending'};
        return {'request_id': b['p_request_id'], 'state': 'confirmed', 'result': {'ok': true, 'orderNumber': 44, 'orderId': 44}};
      case 'nohut_app_push_key': return {'status': 'ok', 'key': 'synthetic'};
    }
    return null;
  }

  /// The phone has no connection / the answer of the next command is lost.
  bool cut = false, loseAnswer = false;
  /// The account was closed by the Yönetici.
  bool closed = false;
  /// What Nohut POS says no to.
  String? refuse;

  CloudLink link(String role, {SessionStore? store, OfflineCopies? copies}) => CloudLink(
        copies: copies,
        config: CloudConfig(base: Uri.parse('https://nohut-$role.pages.dev'),
            supabase: Uri.parse('https://synthetic.supabase.co'), publishableKey: 'sb_publishable_${'x' * 24}'),
        client: role, store: store ?? MemStore(),
        http: MockClient((r) async {
          final name = r.url.pathSegments.last;
          final body = r.body.isEmpty ? <String, dynamic>{} : (jsonDecode(r.body) as Map).cast<String, dynamic>();
          if (cut) throw const SocketException('Failed host lookup: synthetic.supabase.co');
          if (closed && name == 'unlock') return http.Response(jsonEncode({'error': 'inactive'}), 403);
          final a = _answer(name, body, role);
          if (loseAnswer && name == 'nohut_enqueue_command') {
            loseAnswer = false;
            throw http.ClientException('Connection closed before full header was received');
          }
          if (a == null) unknown.add(name);
          return http.Response.bytes(utf8.encode(jsonEncode(a ?? {'message': 'not found'})), a == null ? 404 : 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }));
}
