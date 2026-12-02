import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/owner_identity_reconciliation.dart';

void main() {
  const localId='synthetic-local-owner';
  const cloudId='11111111-1111-4111-8111-111111111111';
  const owner=<String,dynamic>{
    'userId':localId,'username':'ÖrnekSahip','role':'Yönetici',
    'isOwner':true,'active':true,'employeeId':42,
  };
  const employee=<String,dynamic>{'id':42,'active':true};
  const profile=<String,dynamic>{
    'status':'ok','is_owner':true,'role':'Yönetici','username':'example-owner',
    'mfa':true,'employee_id':42,
  };
  OwnerIdentityMatch match({
    List<Map<String,dynamic>> accounts=const [owner],
    List<Map<String,dynamic>> employees=const [employee],
    Map<String,dynamic> cloud=profile,
    String provider=cloudId,
    String alias='example-owner',
    String localName='ÖrnekSahip',
  }) => reconcileOwnerIdentity(
    localAccounts:accounts,localEmployees:employees,
    expectedLocalUserId:localId,expectedLocalUsername:localName,
    expectedCloudUserId:cloudId,expectedCloudUsername:alias,
    verifiedProviderUserId:provider,verifiedCloudProfile:cloud,
  );

  test('explicit alias and exact existing employee identify the same owner',(){
    expect(match(),OwnerIdentityMatch.matched);
    expect(match(localName:'OrnekSahip'),OwnerIdentityMatch.localOwnerMismatch);
    expect(match(alias:'ÖrnekSahip'),OwnerIdentityMatch.invalidExpectedMapping);
  });

  test('refuse missing, inactive, ambiguous and mismatched local owner',(){
    expect(match(accounts:[]),OwnerIdentityMatch.localOwnerMismatch);
    expect(match(accounts:[{...owner,'active':false}]),OwnerIdentityMatch.localOwnerMismatch);
    expect(match(accounts:[owner,{...owner,'userId':'duplicate'}]),OwnerIdentityMatch.localOwnerMismatch);
    expect(match(accounts:[{...owner,'isOwner':false}]),OwnerIdentityMatch.localOwnerMismatch);
    expect(match(employees:[]),OwnerIdentityMatch.localEmployeeMismatch);
    expect(match(employees:[{...employee,'active':false}]),OwnerIdentityMatch.localEmployeeMismatch);
    expect(match(employees:[employee,employee]),OwnerIdentityMatch.localEmployeeMismatch);
    expect(match(accounts:[owner,{'userId':'another','employeeId':42,'isOwner':false}]),OwnerIdentityMatch.localEmployeeMismatch);
  });

  test('refuse wrong provider, unauthorized session or employee mismatch',(){
    expect(match(provider:'22222222-2222-4222-8222-222222222222'),OwnerIdentityMatch.cloudOwnerMismatch);
    for(final entry in <String,dynamic>{'mfa':false,'status':'revoked','is_owner':false,'role':'Personel','username':'other'}.entries) {
      expect(match(cloud:{...profile,entry.key:entry.value}),OwnerIdentityMatch.cloudOwnerMismatch);
    }
    expect(match(cloud:{...profile,'employee_id':43}),OwnerIdentityMatch.cloudEmployeeMismatch);
    expect(match(cloud:{...profile,'employee_id':'42'}),OwnerIdentityMatch.cloudEmployeeMismatch);
  });
}
