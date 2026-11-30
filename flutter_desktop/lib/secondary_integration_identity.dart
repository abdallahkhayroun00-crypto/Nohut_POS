// Native Windows secondary integration identity. Never copies the primary agent.
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'order_sync_identity.dart' show newSyncUuid;
import 'windows_vault.dart';

class SecondaryIntegrationIdentity {
 const SecondaryIntegrationIdentity._(this.deviceId,this._token);
 final String deviceId,_token;
 String get fingerprint=>sha256.convert(utf8.encode(_token)).toString();
 // Use only in a direct authenticated request to the configured server.
 String get proof=>_token;
 static final _uuid=RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
 static final _hex=RegExp(r'^[0-9a-f]{64}$');
 static SecondaryIntegrationIdentity loadOrCreate(SecretRecordVault vault){
  final saved=vault.read();
  if(saved!=null){
   final d=saved['deviceId'],t=saved['token'];
   if(d is! String||t is! String||!_uuid.hasMatch(d)||!_hex.hasMatch(t))throw const FormatException('Cihaz kasası geçersiz.');
   return SecondaryIntegrationIdentity._(d,t);
  }
  final random=Random.secure();
  final token=List.generate(32,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
  final device=newSyncUuid();
  vault.write({'deviceId':device,'token':token});
  return SecondaryIntegrationIdentity._(device,token);
 }
 String get approvalCode=>'$deviceId:$fingerprint';
 static ({String deviceId,String fingerprint}) parseApprovalCode(String text){
  final parts=text.trim().split(':');
  if(parts.length!=2||!_uuid.hasMatch(parts[0])||!_hex.hasMatch(parts[1]))throw const FormatException('Cihaz onay kodu geçersiz.');
  return(deviceId:parts[0],fingerprint:parts[1]);
 }
}
