import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'expense_drafts.dart';
import 'cloud_notifications.dart';
import 'demand_page.dart' show cloudDemand;
import 'pos_api.dart';
import 'trendyol_live.dart' show cloudPlatformReviews;

/// Owner-only native client. No staff PIN, staff bearer or employee selector.
const _financeCloud = {'other_create', 'other_void', 'fixed_save', 'fixed_paid', 'manual_save', 'manual_void',
  'quick_save', 'quick_void', 'material_save', 'material_void',
  'payroll_rate', 'payroll_reverse', 'payroll_unpaid', 'payroll_eligible', 'payroll_save', 'payroll_paid'};

class OwnerApi extends NohutApi {
  final _ownerStorage = const FlutterSecureStorage();
  ExpenseDraftStore? get _lanFinance {
    final id = serverId;
    if (id == null) return null;
    final store = ExpenseDraftStore.forServer(id);
    store.cloudMonth = null;
    store.sessionRequest = kIsWeb ? _ownerSession : null;
    return store;
  }

  // ---- Yönetim app in the restaurant browser (served by Windows at
  // /yonetim-app/): the owner signs in with username + PIN; the browser
  // keeps the LAN session cookie and every request goes to /api/owner/v1.
  bool webSignedIn = false;

  Future<Json> _webJson(String method, String path, [Json? body]) async {
    final uri = Uri.parse(host!).replace(path: path,
        queryParameters: method == 'GET' ? {'client': 'yonetici'} : null);
    final r = method == 'GET'
        ? await http.get(uri).timeout(const Duration(seconds: 10))
        : await http.post(uri, headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body ?? const {})).timeout(const Duration(seconds: 30));
    final decoded = r.body.isEmpty ? null : jsonDecode(utf8.decode(r.bodyBytes));
    final data = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
    if (r.statusCode == 401) {
      webSignedIn = false;
      throw const FormatException('Giriş gerekli. Kullanıcı adı ve PIN ile girin.');
    }
    if (r.statusCode >= 400) {
      throw FormatException('${data['message'] ?? switch ('${data['error']}') {
        'invalid_credentials' => 'Kullanıcı adı veya PIN hatalı.',
        'too_many_attempts' || 'locked_out' => 'Çok fazla hatalı deneme. Biraz sonra tekrar deneyin.',
        'owner_only' => 'Yönetim uygulaması yalnızca işletme sahibi içindir.',
        _ => 'Bağlantı hatası',
      }}');
    }
    return data;
  }

  Future<Json> _ownerSession(Json payload) async {
    final r = await _webJson('POST', '/api/owner/v1', payload);
    return r;
  }

  // The owner's browser session is the identity (no Personel login inside).
  @override
  bool get signedIn => cloudMode || (kIsWeb ? webSignedIn : super.signedIn);
  @override
  bool get loginRequired => kIsWeb && !cloudMode ? false : super.loginRequired;
  @override
  int? get sessionEmployeeId => kIsWeb && !cloudMode ? int.tryParse(employeeId ?? '') : super.sessionEmployeeId;
  @override
  Future<Json> refreshSession() async => kIsWeb && !cloudMode
      ? sessionInfo = {'required': false, 'session': {'status': webSignedIn ? 'ok' : 'unknown',
          'employeeId': int.tryParse(employeeId ?? '')}}
      : super.refreshSession();

  @override
  Future<List<Json>> notificationFeed() async {
    // Cloud app on the web too (owner 2026-12-20: Yönetici saw no
    // notifications; /api/notifications is the restaurant Wi-Fi address).
    if (!kIsWeb || cloudMode) return super.notificationFeed();
    final r = await _webJson('GET', '/api/notifications');
    final raw = r['notifications'] is List ? r['notifications'] as List : const [];
    return [
      for (final e in raw.whereType<Map>())
        if (e['eventId'] != null)
          {'id': '${e['eventId']}', 'category': '${e['category'] ?? ''}',
           'title': '${e['title'] ?? ''}', 'body': '${e['body'] ?? ''}',
           'createdAt': '${e['createdAt'] ?? ''}', 'read': e['read'] == true},
    ];
  }

  Future<void> _webHello() async {
    final health = await _webJson('GET', '/api/health');
    serverId = '${health['serverId']}';
    final hello = await request({'operation': 'ownerHello'});
    if (hello['ownerId'] is! int) throw const FormatException('İşletme sahibi yetkisi gerekli.');
    employeeId = '${hello['ownerId']}';
    ownerName = hello['ownerName'] is String ? hello['ownerName'] as String : null;
    webSignedIn = true;
  }

  Future<String> _webDeviceId() async {
    var id = await _ownerStorage.read(key: 'owner_web_device');
    if (id == null || !RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(id)) {
      final r = Random.secure();
      id = 'web-yonetim-${List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join()}';
      await _ownerStorage.write(key: 'owner_web_device', value: id);
    }
    return id;
  }

  Future<void> webLogin(String username, String pin) async {
    host = NohutApi.webOrigin.toString();
    final r = await _webJson('POST', '/api/auth/login', {
      'client': 'yonetici', 'username': username.trim(), 'password': pin,
      'deviceId': await _webDeviceId(), 'label': 'Yönetim Tarayıcı'});
    final session = r['session'];
    if (session is! Map || session['isOwner'] != true) {
      try { await _webJson('POST', '/api/auth/logout', {'client': 'yonetici'}); } catch (_) {}
      throw const FormatException('Yönetim uygulaması yalnızca işletme sahibi içindir.');
    }
    await _webHello();
  }
  ExpenseDraftStore? get finance {
    if (!cloudMode) return _lanFinance;
    // Do not reuse a remembered LAN store or its credentials for signed-in
    // cloud finance. Unsupported writes remain refused, not silently local.
    final store = ExpenseDraftStore.forServer('cloud');
    store.host = null;
    store.cloudMonth = _cloudMonth;
    return store;
  }

  /// Finans month from the cloud projection the Windows authority publishes.
  Future<Json> _cloudMonth(String month) async {
    final r = await cloud!.read('nohut_finance_month_view', {'p_month': month});
    final status = r['status'];
    if (status == 'forbidden') throw const FormatException('Finans için yetkiniz yok.');
    if (status != 'ok') throw const FormatException('Bulut verisi alınamadı.');
    final view = r['view'];
    if (view is! Map) throw const FormatException('Bu ay için bulutta henüz veri yok. Windows eşitledikten sonra görünür.');
    if (view['month'] != month) throw const FormatException('Bulut ay bilgisi uyuşmuyor.');
    final meta = r['syncMeta'] is Map ? r['syncMeta'] as Map : const {};
    return {...Map<String, dynamic>.from(view), 'snapshotAt': meta['updatedAt'], 'revision': meta['sourceRevision']};
  }
  Future<CloudNotificationFeed> cloudNotificationFeed() async {
    if (!cloudMode) throw const FormatException('Bulut bağlantısı gerekli.');
    return CloudNotificationFeed.parse(await cloud!.read('nohut_notifications_list', {'p_limit': 50}));
  }

  /// Marks the given notifications read for this user (server keeps read state).
  Future<int> markNotificationsRead(List<String> ids) async {
    if (!cloudMode || ids.isEmpty) return 0;
    final r = await cloud!.read('nohut_notification_mark_read', {'p_notification_ids': ids});
    return r['marked'] is int ? r['marked'] as int : 0;
  }

  /// Display name from the Windows owner profile (never hardcoded).
  String? ownerName;
  bool get ownerLanPaired => kIsWeb ? webSignedIn : host != null && serverId != null && employeeId != null;
  /// An authenticated owner session takes precedence over an old LAN pairing.
  @override
  bool get cloudMode => cloud?.signedIn == true &&
      (cloud?.info?.isOwner == true || const {'Yönetici', 'Müdür'}.contains(cloud?.info?.role));
  @override
  bool get paired => ownerLanPaired || cloudMode;
  @override
  String? get sessionUser => cloudMode ? cloud!.info!.username : null;
  @override
  Future<void> restore() async {
    if (kIsWeb) {
      host = NohutApi.webOrigin.toString();
      try { await _webHello(); } catch (_) { webSignedIn = false; }
      return;
    }
    final raw = await _ownerStorage.read(key:'owner_pairing_v1');
    if (raw == null) return;
    final data = Map<String,dynamic>.from(jsonDecode(raw) as Map);
    host = data['host'] as String;
    serverId = data['serverId'] as String;
    employeeId = data['ownerId'].toString();
    ownerName = data['ownerName'] as String?;
    final f = _lanFinance!;
    f.host = host;
    if (!await f.configured()) {
      host = null; serverId = null; employeeId = null;
    }
  }
  Future<void> _persist() => _ownerStorage.write(key:'owner_pairing_v1',
    value:jsonEncode({'host':host,'serverId':serverId,'ownerId':employeeId,'ownerName':ownerName}));
  Future<void> enroll(String raw) async {
    if (paired) throw const FormatException('Önce mevcut cihaz bağlantısını kaldırın.');
    final data = Map<String,dynamic>.from(jsonDecode(raw.trim()) as Map);
    final url = NohutApi.normalizeQr(data['host'].toString());
    if (url == null || data['serverId'] is! String || data['key'] is! String) {
      throw const FormatException('Windows Yönetim QR kodu gerekli.');
    }
    host = url.toString(); serverId = data['serverId'] as String;
    final f = _lanFinance!;
    f.host = host;
    try {
      await f.configure(data['key'] as String);
      final hello = await f.managerRequest({'operation':'ownerHello'});
      if (hello['ownerId'] is! int) {
        throw const FormatException('İşletme sahibi yetkisi gerekli.');
      }
      employeeId = hello['ownerId'].toString();
      ownerName = hello['ownerName'] is String ? hello['ownerName'] as String : null;
      await _persist();
    } catch (_) {
      await f.disconnect();
      host = null; serverId = null; employeeId = null;
      rethrow;
    }
  }
  // The owner phone is enrolled only with the Yönetim QR (owner key), never
  // by a staff username + PIN that would also register a Personel device.
  @override
  Future<void> login(String username,String pin) async {
    final c = cloud;
    if (c == null) throw const FormatException('Bulut bağlantısı yapılandırılmadı.');
    await c.login(username, pin);
    if (c.info?.isOwner != true) {
      await c.logout();
      throw const FormatException('Yönetim uygulaması yalnızca işletme sahibi içindir.');
    }
  }
  Future<void> loginOwnerDevice(String username, String password, String code, String pin) async {
    final c = cloud;
    if (c == null) throw const FormatException('Bulut bağlantısı yapılandırılmadı.');
    await c.ownerLogin(username, password, code, pin);
    if (c.info?.isOwner != true) {
      await c.logout();
      throw const FormatException('İşletme sahibi yetkisi gerekli.');
    }
  }
  Future<void> unlockOwnerDevice(String pin) async {
    final c = cloud;
    if (c == null) throw const FormatException('Bulut bağlantısı yapılandırılmadı.');
    await c.unlock(pin);
    if (c.info?.isOwner != true) {
      await c.logout();
      throw const FormatException('İşletme sahibi yetkisi gerekli.');
    }
  }
  @override
  Future<void> activate({required String username,required String code,required String pin}) async {
    throw const FormatException('Yönetim hesabı Windows’ta oluşturulur; kullanıcı adı ve PIN ile girin.');
  }
  @override
  Future<void> saveEmployee(int id) async {
    if (id.toString()!=employeeId) throw const FormatException('Yönetici değiştirilemez.');
  }
  Future<Json> request(Json payload) async {
    if (cloudMode) return _cloudRequest(payload);
    if (kIsWeb) {
      final r = await _ownerSession(payload);
      if (r['ok'] != true) throw FormatException('${r['message'] ?? 'İşlem yapılamadı.'}');
      return r;
    }
    final f = finance;
    if (f == null || !paired) throw const FormatException('Yönetim eşleştirmesi gerekli.');
    f.host=host;
    return f.managerRequest(payload);
  }
  /// Owner operations that already have an authorised cloud read. The rest
  /// still need Windows and say so.
  Future<Json> _cloudRequest(Json payload) async {
    final c = cloud!;
    final op = '${payload['operation']}';
    if (op == 'managerWrite') {
      // Windows validates and records every Finans write; the app never
      // claims it is saved before Windows confirms.
      final action = '${payload['action']}';
      if (payload['data'] is! Map) throw const FormatException('Finans işlemi geçersiz.');
      final key = '${payload['requestId'] ?? ''}';
      if (key.isEmpty) throw const FormatException('İşlem kimliği eksik.');
      final data = Map<String, dynamic>.from(payload['data'] as Map);
      final id = c.requestIdFor(key);
      final r = action == 'payroll_payment'
          ? await c.enqueue('payroll_payment', {...data, 'requestId': id})
          : _financeCloud.contains(action)
              ? await c.enqueue('finance_write', {'action': action, 'data': data, 'requestId': id})
              : throw const FormatException('Bu işlem bulutta henüz yok; restoran Wi-Fi’sinde Windows ile kullanın.');
      return {...r, 'queued': true};
    }
    if (op == 'ownerGoogleReply') {
      // Nohut POS holds the Google sign-in and publishes the reply; the phone
      // only queues it (reviews.reply is checked by the server and by Windows).
      final id = '${payload['reviewId'] ?? ''}';
      final comment = '${payload['comment'] ?? ''}'.trim();
      if (id.isEmpty || comment.isEmpty) throw const FormatException('Yanıt boş olamaz.');
      final r = await c.enqueue('google_review_reply', {'reviewId': id, 'comment': comment, 'confirmed': true});
      return {...r, 'queued': true};
    }
    if (op == 'ownerPlatformReviews') return cloudPlatformReviews(c);
    if (op == 'ownerGoogle' || op == 'ownerMarket') {
      final kind = switch (op) {
        'ownerGoogle' => 'google_profile', _ => 'market_prices'};
      final r = await c.read('nohut_owner_projection_view', {'p_kind': kind});
      final status = r['status'];
      if (status == 'forbidden') throw const FormatException('Bu bölüm için yetkiniz yok.');
      if (status == 'empty') {
        return {'ok': true, 'connected': false, 'empty': true, if (kind == 'market_prices') 'items': const []};
      }
      if (status != 'ok' || r['payload'] is! Map) throw const FormatException('Bulut verisi alınamadı.');
      return {...Map<String, dynamic>.from(r['payload'] as Map), 'ok': true, 'connected': true,
          'canReply': r['canReply'] == true, 'updatedAt': r['updatedAt']};
    }
    if (op == 'ownerDemand') {
      final now = DateTime.now().toUtc().add(const Duration(hours: 3)), today = DateTime.utc(now.year, now.month, now.day);
      final range = '${payload['range']}';
      String iso(DateTime d) => d.toIso8601String().substring(0, 10);
      final from = iso(switch (range) {
        'last4' => today.subtract(const Duration(days: 27)),
        'month' => DateTime.utc(today.year, today.month),
        _ => today.subtract(Duration(days: today.weekday - 1)),
      });
      final r = await c.read('nohut_owner_orders_view', {'p_from': from, 'p_to': iso(today)});
      if (r['status'] == 'forbidden') throw const FormatException('Bu bölüm için yetkiniz yok.');
      if (r['status'] != 'ok' || r['orders'] is! List) throw const FormatException('Siparişler alınamadı.');
      return {'ok': true, 'demand': cloudDemand(rows(r['orders']), range, from, iso(today))};
    }
    String? range() { final r = '${payload['range'] ?? ''}'; return r.isEmpty ? null : r; }
    Json args;
    String fn;
    switch (op) {
      case 'ownerPayroll':
        fn = 'nohut_payroll_week';
        final w = '${payload['weekStart'] ?? ''}';
        args = {if (w.isNotEmpty) 'p_week_start': w};
      case 'ownerSales':
        fn = 'nohut_sales_analytics_view';
        args = {if (range() != null) 'p_range': range()};
      case 'ownerPlatforms':
        // Read only: Aç/Kapat is a live provider write and stays on the Windows channel.
        fn = 'nohut_platform_cards_view';
        args = {};
      case 'ownerTeamPerformance':
        fn = 'nohut_team_performance_view';
        args = {if (range() != null) 'p_range': range()};
      case 'ownerPlatform':
        // Windows does not yet execute platform_store_status_* commands; queuing
        // one would hold the provider's pending lock without any provider call.
        throw const FormatException('Aç / Kapat buluttan yapılmaz: Nohut POS › Platform Yönetimi’nden yapın.');
      case 'ownerMenu':
        final r = await c.read('nohut_qr_menu_view', {});
        if (r['status'] == 'forbidden') throw const FormatException('Menü için yetkiniz yok.');
        return {'ok': true, 'menu': r};
      case 'ownerMenuWrite':
      case 'ownerMenuPublish':
      case 'ownerMenuReconcile':
      case 'ownerMenuSync':
      case 'ownerMenuImage':
        // Read works from anywhere; edits wait for the Windows qr_menu_* executor.
        throw const FormatException('Menü düzenleme şimdilik restoran Wi-Fi’sinde Windows ile yapılır.');
      default:
        throw const FormatException('Bu bölüm bulutta henüz yok; restoran Wi-Fi’sinde Windows ile kullanın.');
    }
    final r = await c.read(fn, args);
    final status = r['status'];
    if (status == 'forbidden') throw const FormatException('Bu bölüm için yetkiniz yok.');
    if (status != null && status != 'ok') throw const FormatException('Bulut verisi alınamadı.');
    if (op == 'ownerPlatforms') {
      if (r['cards'] is! List) throw const FormatException('Bulut platform verisi alınamadı.');
      return {'ok': true, 'cards': r['cards'], 'canToggle': false,
          'toggleNote': 'Aç / Kapat buluttan yapılmaz: Nohut POS › Platform Yönetimi’nden yapın.'};
    }
    if (r['sales'] == null && op == 'ownerSales' || r['team'] == null && op == 'ownerTeamPerformance') {
      return {'ok': false, 'message': 'Bulutta henüz veri yok. İlk eşitleme sonrası görünür.'};
    }
    return r;
  }
  /// Menü Yönetimi over the paired owner channel (owner: every edit).
  @override
  Future<(int, Json)> menu(String method, String path, {Json? body}) async {
    if (method == 'GET') {
      final r = await request({'operation': 'ownerMenu'});
      final view = r['menu'];
      if (view is! Map) throw const FormatException('Menü yanıtı geçersiz.');
      return (200, Map<String, dynamic>.from(view));
    }
    final op = switch (path) {
      'publish' => 'ownerMenuPublish',
      'reconcile' => 'ownerMenuReconcile',
      'sync' => 'ownerMenuSync',
      'image' => 'ownerMenuImage',
      _ => 'ownerMenuWrite',
    };
    final r = await request({'operation': op, 'data': {...?body}});
    if (r['ok'] == false && r['error'] == 'conflict') return (409, r);
    return (200, r);
  }
  @override
  Future<Json> bootstrap() async {
    if (cloudMode) return cloud!.staffBootstrap();
    try { return await request({'operation':'ownerBootstrap'}); }
    catch (_) {
      if (await discover()) return request({'operation':'ownerBootstrap'});
      rethrow;
    }
  }
  // In the cloud a manager's order, payment or change goes the same way as a
  // Personel's: queued for Nohut POS.
  @override
  Future<Json> submitOrder(Json payload) => cloudMode ? super.submitOrder(payload)
    : request({'operation':'ownerOrder','data':payload});
  @override
  Future<Json> submitAction(Json payload) => cloudMode ? super.submitAction(payload)
    : request({'operation':'ownerAction','data':payload});
  @override
  Future<Json> submitPlatform(Json payload) => cloudMode ? super.submitPlatform(payload)
    : request({'operation':'ownerPlatformAct','data':payload});

  @override
  Future<bool> discover() async {
    if (kIsWeb || !ownerLanPaired || cloudMode) return false;
    RawDatagramSocket? socket;
    StreamSubscription<RawSocketEvent>? sub;
    final old = host;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4,0);
      socket.broadcastEnabled = true;
      final found = Completer<Uri>();
      sub = socket.listen((event){
        if(event != RawSocketEvent.read) return;
        final packet=socket?.receive();
        if(packet==null || !NohutApi.isLocalHost(packet.address.address)) return;
        final p=utf8.decode(packet.data,allowMalformed:true).split(':');
        if(p.length!=3 || p[0]!='NOHUT_HERE_V1' || p[1]!=serverId || found.isCompleted) return;
        final port=int.tryParse(p[2]);
        if(port==null || port<1024 || port>65535) return;
        found.complete(Uri(scheme:'http',host:packet.address.address,port:port));
      });
      socket.send(utf8.encode('NOHUT_DISCOVER_V1:' + serverId!),InternetAddress('255.255.255.255'),8788);
      host=(await found.future.timeout(const Duration(seconds:3))).toString();
      final hello=await request({'operation':'ownerHello'});
      if(hello['ownerId'].toString()!=employeeId) {
        throw const FormatException('Yönetici doğrulanamadı.');
      }
      if (hello['ownerName'] is String) ownerName = hello['ownerName'] as String;
      await _persist();
      return true;
    } catch (_) {
      host=old;
      _lanFinance?.host=old;
      return false;
    } finally {
      await sub?.cancel();
      socket?.close();
    }
  }
  Future<Json?> cachedOverview(String day) async {
    if(cloudMode) return null;
    if(!paired || !await finance!.configured()) return null;
    final raw=await _ownerStorage.read(key:'owner_view_' + serverId! + '_' + day);
    return raw==null?null:Map<String,dynamic>.from(jsonDecode(raw) as Map);
  }
  Future<Json> overview(String day) async {
    if (cloudMode) {
      final v = await cloud!.ownerOverview(day);
      if (v == null) throw const FormatException('Bulut özeti şu an alınamadı.');
      return v;
    }
    final response=await request({'operation':'ownerOverview','day':day});
    final data=Map<String,dynamic>.from(response['view'] as Map);
    await _ownerStorage.write(key:'owner_view_' + serverId! + '_' + day,value:jsonEncode(data));
    return data;
  }
  @override
  Future<void> forget() async {
    if (cloud?.info != null) { try { await cloud!.logout(); } catch (_) {} }
    if (kIsWeb) {
      try { await _webJson('POST', '/api/auth/logout', {'client': 'yonetici'}); } catch (_) {}
      webSignedIn = false;
    }
    final id=serverId;
    if(id!=null) {
      await _lanFinance?.disconnect();
      final all=await _ownerStorage.readAll();
      for(final k in all.keys.where((k)=>k.startsWith('owner_view_' + id + '_'))) {
        await _ownerStorage.delete(key:k);
      }
    }
    await _ownerStorage.delete(key:'owner_pairing_v1');
    host=null;serverId=null;employeeId=null;
  }
}
