import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_account_link_plan.dart';

void main() {
  Map<String, dynamic> staff({String name = 'sample1', int? id = 12,
      List<String> grants = const ['orders.create', 'shifts.self'],
      bool active = true, bool owner = false, String userId = 'local-1'}) =>
    {'userId': userId, 'username': name, 'employeeId': id,
      'role': 'Personel', 'grants': grants, 'active': active, 'isOwner': owner,
      'devices': 3, 'pinVerifier': 'synthetic-not-exported'};
  final employees = <Map<String, dynamic>>[{'id':12,'name':'Synthetic','active':true}, {'id':13,'active':true}];
  CloudAccountLinkPlan prepare(Map<String, dynamic> user,
      {List<Map<String,dynamic>>? all, String? alias, List<Map<String,dynamic>>? profiles}) =>
    CloudAccountLinkPlan.prepare(user:user, users:all ?? [user],
      employees:profiles ?? employees, explicitAlias:alias);
  Matcher fails(String code) => throwsA(isA<CloudAccountLinkException>()
      .having((e) => e.code, 'code', code));

  test('preserves existing employee ID and explicit grants; no credential or device data', () {
    final user = staff();
    final before = Map<String,dynamic>.of(user);
    final plan = prepare(user);
    expect(plan.invitationArgs(), {
      'p_username':'sample1','p_pos_employee_id':12,
      'p_role_template':'Personel','p_grants':['orders.create','shifts.self'],
      'p_expires_hours':72,
    });
    expect(user, before);
    expect(plan.invitationArgs().toString(), isNot(contains('synthetic-not-exported')));
    expect(plan.invitationArgs().containsKey('email'), isFalse);
  });
  test('empty grant list stays empty, not broader defaults', () {
    expect(prepare(staff(grants:[])).invitationArgs()['p_grants'], isEmpty);
  });
  test('Turkish name needs explicit alias; local username is untouched', () {
    final user = staff(name:'Örnek1');
    expect(() => prepare(user), fails('invalid_cloud_alias'));
    final plan = prepare(user,alias:'ornek1');
    expect(plan.localUsername,'Örnek1');
    expect(plan.cloudUsername,'ornek1');
    expect(user['username'],'Örnek1');
  });
  test('collisions, missing and duplicate employee mappings refused', () {
    final user = staff();
    expect(() => prepare(user,all:[user,staff(name:'other',id:12,userId:'local-2')]),
      fails('ambiguous_employee'));
    expect(() => prepare(user,all:[user,staff(name:'SAMPLE2',id:13,userId:'local-2')],alias:'sample2'),
      fails('alias_collision'));
    expect(() => prepare(staff(id:99)),fails('ambiguous_employee'));
    expect(() => prepare(staff(id:null)),fails('invalid_local_link'));
  });
  test('owner, inactive users and unrecognized/owner-only grants fail closed', () {
    expect(() => prepare(staff(owner:true)),fails('not_active_staff'));
    expect(() => prepare(staff(active:false)),fails('not_active_staff'));
    expect(() => prepare(staff(grants:['unknown'])),fails('unknown_grants'));
    expect(() => prepare(staff(grants:['users.manage'])),fails('owner_only_grant'));
  });
  test('inactive profile and stale account or permissions fail closed', () {
    final user = staff();
    expect(() => prepare(user,profiles:[{'id':12,'active':false}]),fails('stale_or_inactive_link'));
    expect(() => prepare(user,profiles:[{'id':12}]),fails('stale_or_inactive_link'));
    expect(() => prepare(user,all:[staff(active:false)]),fails('stale_or_inactive_link'));
    expect(() => prepare(user,all:[staff(grants:[])]),fails('stale_or_inactive_link'));
    expect(() => prepare(user,all:[{...user,'role':'Yönetici'}]),fails('stale_or_inactive_link'));
    expect(() => prepare(user,all:[user,staff(id:13)]),fails('ambiguous_employee'));
  });

}
