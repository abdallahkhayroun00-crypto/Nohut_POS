import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:path/path.dart' as paths;

import 'pos_logic.dart';
import 'windows_vault.dart';
import 'test_build.dart';

/// The publisher answered with an HTTP error: the request was refused and
/// nothing was written (e.g. 409 when the GitHub revision changed).
class QrPublisherRefused extends FormatException {
  const QrPublisherRefused(super.message, this.statusCode);
  final int statusCode;
}

/// The request may have reached GitHub but no answer came back (timeout,
/// dropped connection, unreadable reply). A publish must be reconciled
/// against GitHub before it is retried.
class QrPublisherNoAnswer extends FormatException {
  const QrPublisherNoAnswer(super.message);
}

/// QR publishing credentials are scoped to this Windows user via DPAPI.
/// GitHub App private keys never enter the POS or its SQLite order database.
class QrPublisherClient {
  QrPublisherClient(this.databasePath, {this.testToken, WindowsVault? vaultOverride})
      : _vaultOverride = vaultOverride;
  final String databasePath;
  final String? testToken;
  final WindowsVault? _vaultOverride;

  /// Set when the last local access code could not be read and was replaced
  /// (the unreadable file was kept beside it). Shown once by the service.
  String? lastRepair;

  /// The employee LAN panel owns :8787; publisher uses its own localhost port.
  static const String defaultLocalEndpoint = 'http://127.0.0.1:18787';

  /// Older installs incorrectly saved the staff HTTP port as publisher URL.
  /// Migrate only that exact legacy local endpoint; preserve custom HTTPS URLs.
  static String configuredEndpoint(Object? saved) {
    final value=(saved??'').toString().trim();
    if(value.isEmpty)return defaultLocalEndpoint;
    final old=Uri.tryParse(value);
    if(old!=null&&old.scheme=='http'&&
        (old.host=='127.0.0.1'||old.host=='localhost')&&
        old.port==8787&&(old.path.isEmpty||old.path=='/')&&
        !old.hasQuery&&!old.hasFragment) {
      return defaultLocalEndpoint;
    }
    return value;
  }
  File get credentialFile => File(paths.join(
    Platform.environment['APPDATA'] ?? paths.dirname(databasePath),
    'NohutFalafel','qr-publisher-credentials.dpapi',
  ));
  WindowsVault get vault => _vaultOverride ?? WindowsVault(credentialFile);

  static Uri checkEndpoint(String value) {
    final url=Uri.tryParse(value.trim());
    if(url==null||url.userInfo.isNotEmpty||url.hasQuery||url.hasFragment||
        (url.path.isNotEmpty&&url.path!='/')||url.host.isEmpty||
        !(url.scheme=='https'||(url.scheme=='http'&&
          (url.host=='127.0.0.1'||url.host=='localhost'))))
      throw const FormatException(
        'HTTPS adresi veya http://127.0.0.1:18787 gerekli.');
    return url;
  }

  Future<void> saveToken(String value) async {
    if(value.trim().length<32||value.trim().length>512)
      throw const FormatException('Yayınlama anahtarı en az 32 karakter olmalı.');
    await vault.save({'token':value.trim()});
  }

  /// The access code POS and its local publisher share. Kept only in this
  /// Windows user's DPAPI vault; created once with a secure random source.
  Future<String> localAccessCode() async {
    if (testToken != null) return testToken!;
    Object? saved;
    try {
      saved = (await vault.load())?['token'];
    } on FormatException catch (e) {
      // The file exists but this Windows user cannot open it (other profile,
      // reinstalled Windows, damaged file). The local code only links POS to
      // its own localhost publisher, so a fresh one is safe; the old file is
      // kept beside it, never deleted. The GitHub key is a separate file.
      final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(RegExp(r'[^0-9]'), '');
      final moved = vault.setAside('unreadable-$stamp');
      lastRepair = moved == null
          ? 'Yerel yayınlama kodu okunamadı (${e.message}).'
          : 'Yerel yayınlama kodu okunamadı (${e.message}); dosya yanına ayrıldı, yeni kod üretildi.';
      saved = null;
    }
    if (saved is String && saved.length >= 32) return saved;
    final r = Random.secure();
    final code = base64Url.encode(List<int>.generate(48, (_) => r.nextInt(256))).replaceAll('=', '');
    await vault.save({'token': code});
    return code;
  }

  Future<bool> hasToken() async =>
      testToken!=null||(await vault.load())?['token'] is String;

  Future<void> deleteToken() => vault.clear();

  Future<Map<String,dynamic>> call(
    String method, String endpoint, String path, [Json? data]
  ) async {
    // A TEST build must never reach the real publisher (live QR menu).
    if(nohutTestBuild)throw const FormatException('TEST sürümünde QR yayınlama kapalı.');
    final base=checkEndpoint(endpoint);
    final url=base.resolve(path.replaceFirst(RegExp(r'^/'), ''));
    if(url.host!=base.host||url.port!=base.port||url.scheme!=base.scheme)
      throw const FormatException('Yayınlama adresi geçersiz.');
    final token=testToken??(await vault.load())?['token'];
    if(token is! String||token.length<32)
      throw const FormatException('Önce yayınlama anahtarını kaydedin.');
    final client=HttpClient()..connectionTimeout=const Duration(seconds:10);
    try{
      final request=await (method=='GET'?client.getUrl(url):
          client.postUrl(url)).timeout(const Duration(seconds:15));
      request.followRedirects=false;
      request.headers.set(HttpHeaders.authorizationHeader,'Bearer $token');
      request.headers.set(HttpHeaders.acceptHeader,'application/json');
      if(data!=null){
        request.headers.contentType=ContentType.json;
        request.write(jsonEncode(data));
      }
      final response=await request.close().timeout(const Duration(seconds:45));
      if(response.statusCode>=300&&response.statusCode<400)
        throw const FormatException('Yönlendirme kabul edilmez.');
      final raw=await utf8.decoder.bind(response).join().timeout(
        const Duration(seconds:45));
      Object? decoded;
      try{decoded=jsonDecode(raw);}catch(_){decoded=null;}
      if(decoded is! Map){
        if(response.statusCode>=400)throw QrPublisherRefused(
          'Yayınlama başarısız (HTTP ${response.statusCode}).',response.statusCode);
        throw const QrPublisherNoAnswer('Yayınlama hizmetinin yanıtı okunamadı.');
      }
      final map=Map<String,dynamic>.from(decoded);
      if(response.statusCode>=400){
        final message=(map['error']??'').toString();
        throw QrPublisherRefused(message.length<=220&&message.isNotEmpty
          ?message:'Yayınlama başarısız (HTTP '+
            response.statusCode.toString()+').',response.statusCode);
      }
      return map;
    }on SocketException{
      throw const QrPublisherNoAnswer(
        'QR yayınlama hizmetine bağlanılamadı. Hizmet çalışıyor mu?');
    }on HttpException{
      throw const QrPublisherNoAnswer('Yayınlama hizmeti bağlantıyı kesti.');
    }on TimeoutException{
      throw const QrPublisherNoAnswer(
        'Yayınlama isteği zaman aşımına uğradı. Yeniden göndermeden önce GitHub kontrol edin.');
    }finally{client.close(force:true);}
  }
  /// Unauthenticated liveness check: is the local publisher running at
  /// [endpoint]? Answers true only for the publisher's own reply, so the
  /// staff panel on :8787 is never mistaken for it.
  Future<bool> health(String endpoint) async {
    final base=checkEndpoint(endpoint);
    final client=HttpClient()..connectionTimeout=const Duration(seconds:4);
    try{
      final request=await client.getUrl(base.resolve('health'))
          .timeout(const Duration(seconds:5));
      request.followRedirects=false;
      final response=await request.close().timeout(const Duration(seconds:5));
      final raw=await utf8.decoder.bind(response).join()
          .timeout(const Duration(seconds:5));
      final body=jsonDecode(raw);
      return response.statusCode==200&&body is Map&&
          body['service']=='Nohut QR Publisher';
    }catch(_){
      return false;
    }finally{client.close(force:true);}
  }
  Future<Map<String,dynamic>> catalog(String endpoint)=>
      call('GET',endpoint,'catalog');
  Future<Map<String,dynamic>> publish(
    String endpoint, String revision, Json menu,
  )=>call('POST',endpoint,'publish',{'revision':revision,'catalog':menu});
  Future<Map<String,dynamic>> uploadImage(
    String endpoint, String mime, List<int> bytes,
  ){
    if(bytes.isEmpty||bytes.length>6000000)
      throw const FormatException('Resim boyutu en fazla 6 MB.');
    return call('POST',endpoint,'image',
      {'mime':mime,'base64':base64Encode(bytes)});
  }
}
