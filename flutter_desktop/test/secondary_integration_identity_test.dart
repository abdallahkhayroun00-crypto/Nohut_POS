import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/secondary_integration_identity.dart';
import 'package:nohut_falafel_desktop/windows_vault.dart';
class FakeVault implements SecretRecordVault {
 Map<String,dynamic>? fields;
 @override bool get exists=>fields!=null;
 @override Map<String,dynamic>? read()=>fields;
 @override void write(Map<String,dynamic> f){fields=Map.of(f);}
 @override String? setAside(String suffix)=>null;
}
void main(){
 test('secondary proof persists and only fingerprint is copied',(){
  final vault=FakeVault();
  final first=SecondaryIntegrationIdentity.loadOrCreate(vault);
  final second=SecondaryIntegrationIdentity.loadOrCreate(vault);
  expect(first.deviceId,second.deviceId);
  expect(first.proof,second.proof);
  expect(first.proof.length,64);
  expect(first.approvalCode.contains(first.proof),false);
  expect(SecondaryIntegrationIdentity.parseApprovalCode(first.approvalCode).fingerprint,first.fingerprint);
  expect(SecondaryIntegrationIdentity.loadOrCreate(FakeVault()).proof,isNot(first.proof));
 });
 test('malformed vault fails closed rather than replacing existing proof',(){
  final vault=FakeVault()..fields={'deviceId':'bad','token':'bad'};
  expect(()=>SecondaryIntegrationIdentity.loadOrCreate(vault),throwsFormatException);
  expect(vault.fields!['token'],'bad');
  expect(()=>SecondaryIntegrationIdentity.parseApprovalCode('invalid'),throwsFormatException);
 });
}
