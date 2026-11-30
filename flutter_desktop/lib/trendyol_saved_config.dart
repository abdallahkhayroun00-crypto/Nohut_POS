/// Owner-triggered import of the existing Windows DPAPI Trendyol record.
/// Never displays, retypes, logs, exports or deletes local credentials.
/// The transport must authenticate a fresh cloud owner MFA session and
/// authorized Windows device. No automatic upload on startup or retry.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'supabase_agent_transport.dart';
import 'trendyol_go_readonly.dart';
import 'windows_vault.dart';
import 'package:path/path.dart' as paths;

typedef SavedConfigRead = Future<TgoCredentials?> Function();
typedef SharedConfigSend = Future<({int status, String body})> Function(
    Uri endpoint, Map<String,String> headers, String body);
typedef OwnerAccess = Future<String> Function();

class SavedConfigFailure implements Exception {
  const SavedConfigFailure(this.code);
  final String code;
  @override
  String toString() => 'Trendyol cloud: $code';
}

Future<({int status,String body})> _httpsSend(
    Uri endpoint, Map<String,String> headers, String body) async {
  final client=HttpClient()..connectionTimeout=const Duration(seconds:10);
  try {
    final req=await client.postUrl(endpoint).timeout(const Duration(seconds:15));
    req.followRedirects=false;
    headers.forEach(req.headers.set);
    req.write(body);
    final res=await req.close().timeout(const Duration(seconds:30));
    final bytes=<int>[];
    await for(final chunk in res.timeout(const Duration(seconds:30))) {
      if(bytes.length+chunk.length>16384) throw const SavedConfigFailure('invalid_response');
      bytes.addAll(chunk);
    }
    return (status:res.statusCode,body:utf8.decode(bytes));
  } finally {
    client.close(force:true);
  }
}

class TrendyolSavedConfigImport {
  TrendyolSavedConfigImport({
    required this.agent, required this.readSaved,
    required this.ownerAccess, required this.deviceId,
    SharedConfigSend? send,
    this.readGoogle,
  }):_send=send??_httpsSend {
    final base=agent.url;
    // Existing verified cloud agent origin, never a caller-provided URL.
    if(base.scheme!='https'||base.host.isEmpty||base.userInfo.isNotEmpty||
      base.hasQuery||base.hasFragment||(base.path.isNotEmpty&&base.path!='/')||
      !SupabaseAgentTransport.isPublishableKey(agent.publishableKey)||
      !RegExp(r'^[0-9a-f]{64}$').hasMatch(agent.token)||
      !RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(deviceId)) {
      throw const SavedConfigFailure('invalid_configuration');
    }
  }
  /// Existing Windows vault, not an export or another credential entry form.
  factory TrendyolSavedConfigImport.fromVault({required AgentCredentials agent,
    required TgoWindowsVault vault, required OwnerAccess ownerAccess,
    required String deviceId, SharedConfigSend? send}) => TrendyolSavedConfigImport(
      agent:agent,readSaved:vault.load,ownerAccess:ownerAccess,deviceId:deviceId,send:send);

  factory TrendyolSavedConfigImport.google({required AgentCredentials agent,
    required String databaseFile, required OwnerAccess ownerAccess,
    required String deviceId, SharedConfigSend? send}) => TrendyolSavedConfigImport(
      agent:agent,readSaved:() async => null,ownerAccess:ownerAccess,deviceId:deviceId,send:send,
      readGoogle:WindowsVault(File(paths.join(paths.dirname(databaseFile),'google-business.dpapi'))).load);

  final Future<Map<String,dynamic>?> Function()? readGoogle;
  final AgentCredentials agent;
  final SavedConfigRead readSaved;
  final OwnerAccess ownerAccess;
  final String deviceId;
  final SharedConfigSend _send;
  bool _busy=false;

  Future<Map<String,dynamic>> _call(String token,Map<String,Object?> body) async {
    try {
      final result=await _send(agent.url.replace(path:readGoogle==null?'/functions/v1/trendyol-shared-config':'/functions/v1/google-shared-config'),
        {'apikey':agent.publishableKey,'Authorization':'Bearer $token',
        'x-nohut-agent-token':agent.token,'x-nohut-device-id':deviceId,
        'Content-Type':'application/json'},jsonEncode({'version':1,...body}));
      final decoded=jsonDecode(result.body);
      if(result.status==409) throw const SavedConfigFailure('conflict');
      if(result.status==401||result.status==403) throw const SavedConfigFailure('denied');
      if(result.status==422) throw const SavedConfigFailure('verification_failed');
      if(result.status!=200||decoded is! Map||decoded['version']!=1||
         decoded['status']!='ok'||decoded['configured'] is! bool||
         decoded['revision'] is! int||(decoded['revision'] as int)<0) {
        throw const SavedConfigFailure('unavailable');
      }
      return Map<String,dynamic>.from(decoded);
    } on SavedConfigFailure { rethrow; }
    catch (_) { throw const SavedConfigFailure('unavailable'); }
  }

  /// Default import is first-save only: don't silently overwrite a shared
  /// configuration. Any explicit replacement needs an independent owner UI.
  Future<int> importExisting() async {
    if(_busy) throw const SavedConfigFailure('busy');
    _busy=true;
    try {
      Map<String,Object?> config;
      try {
        final google=readGoogle;
        if(google!=null){
          final saved=await google();
          const keys=['clientId','clientSecret','refresh','account','location'];
          if(saved==null||keys.any((k)=>saved[k] is! String||(saved[k] as String).isEmpty)) {
            throw const SavedConfigFailure('local_config_missing');
          }
          config={for(final k in keys) k:saved[k]};
        }else{
          final saved=await readSaved();
          if(saved==null||!saved.valid) throw const SavedConfigFailure('local_config_missing');
          config={'supplierId':saved.supplierId,'apiKey':saved.apiKey,'apiSecret':saved.apiSecret,'executorUser':saved.email};
        }
      } on SavedConfigFailure { rethrow; } catch (_) {
        throw const SavedConfigFailure('local_vault_unreadable');
      }
      final token=await ownerAccess();
      if(token.isEmpty) throw const SavedConfigFailure('denied');
      final status=await _call(token,{'action':'status'});
      if(status['configured']!=false||status['revision']!=0) {
        throw const SavedConfigFailure('already_configured');
      }
      final result=await _call(token,{'action':'save','expectedRevision':0,
        'config':config});
      if(result['configured']!=true||result['revision']!=1) {
        throw const SavedConfigFailure('unconfirmed');
      }
      return 1;
    } finally { _busy=false; }
  }
}

String savedConfigMessage(Object e) => switch(e is SavedConfigFailure?e.code:'unavailable') {
 'local_vault_unreadable'=>'Yerel API kasası okunamadı. Kayıtlar değiştirilmedi.',
 'local_config_missing'=>'Kayıtlı API bilgisi bulunamadı.',
 'already_configured'=>'Bulutta zaten API bilgisi var. Mevcut kayıt değiştirilmedi.',
 'conflict'=>'Bulut kaydı değişti. Mevcut kayıt değiştirilmedi.',
 'denied'=>'İşletme sahibi doğrulaması gerekli.',
 'verification_failed'=>'Entegrasyon bağlantısı doğrulanamadı. Yerel kayıt korundu.',
 _=>'Buluta kaydetme doğrulanamadı. Yerel API bilgileri korundu.',
};
