import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart' show AppLifecycleState, Color, WidgetsBinding;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'cloud_link.dart';
import 'cloud_command_channel.dart';
import 'cloud_work.dart' show cloudWork;
import 'event_alert.dart' show AlertBody;
import 'expense_drafts.dart';
import 'offline.dart' show noInternet;
import 'open_accounts.dart';
import 'tr.dart' show tr;

typedef Json = Map<String, dynamic>;

List<Json> rows(Object? value) {
  if (value is! List) return [];
  return value.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
}

/// Turkish lira from exact kuruş, e.g. 447500 → "4.475,00 ₺" (integer math).
String money(int cents) {
  final a = cents.abs();
  final lira = '${a ~/ 100}'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');
  return '${cents < 0 ? '-' : ''}$lira,${(a % 100).toString().padLeft(2, '0')} ₺';
}
int asCents(Object? amount) => amount is num ? (amount * 100).round() : 0;

class NohutApi {
  NohutApi({http.Client? client, FlutterSecureStorage? storage})
      : _client = client ?? http.Client(),
        _storage = storage ?? const FlutterSecureStorage();

  final http.Client _client;
  final FlutterSecureStorage _storage;
  String? host;
  String? token;
  String? serverId;
  String? employeeId;
  /// Individual LAN session (cookie value). Identity on the server always
  /// comes from this session, never from a picker on the phone.
  String? session;
  /// Last `/api/auth/session` reply: {required, session: {status, username, employeeId, …}}.
  Json sessionInfo = const {};
  /// Cloud mode (sign-in from anywhere): set when no laptop answers on the Wi-Fi.
  CloudLink? cloud;
  bool get cloudMode => cloud?.signedIn == true && !(host != null && token != null);
  bool get lanPaired => host != null && token != null && serverId != null;
  bool get paired => lanPaired || cloudMode;
  bool get signedIn => cloudMode || sessionInfo['session'] is Map && (sessionInfo['session'] as Map)['status'] == 'ok';
  bool get loginRequired => sessionInfo['required'] == true;
  int? get sessionEmployeeId => cloudMode ? cloud!.info!.employeeId : signedIn ? (sessionInfo['session'] as Map)['employeeId'] as int? : null;
  String? get sessionUser => cloudMode ? cloud!.info!.username : signedIn ? '${(sessionInfo['session'] as Map)['username']}' : null;
  String? get sessionStatus => sessionInfo['session'] is Map ? '${(sessionInfo['session'] as Map)['status']}' : null;

  static const _cookie = 'nohut_lan';
  // In the browser app (served by the Windows POS itself) the browser keeps
  // the HttpOnly session cookie; a Cookie header cannot be set there.
  static const browserSession = 'browser';
  Map<String, String> _headers({bool json = false}) => {
    if (token != null) 'Authorization': 'Bearer $token',
    if (json) 'Content-Type': 'application/json',
    if (session != null && !kIsWeb) 'Cookie': '$_cookie=$session',
  };

  /// The restaurant PC that served this browser app (web build only).
  static Uri? get webOrigin => kIsWeb
      ? Uri(scheme: Uri.base.scheme, host: Uri.base.host, port: Uri.base.hasPort ? Uri.base.port : null)
      : null;

  /// Private IPv4 only (no dart:io, so it also works in the browser app).
  static bool isLocalHost(String host) {
    // Fixed restaurant name answered by the Windows POS on the Wi-Fi.
    if (host.toLowerCase() == 'nohut.local') return true;
    final parts = host.split('.');
    if (parts.length != 4) return false;
    final b = [for (final p in parts) int.tryParse(p) ?? -1];
    if (b.any((v) => v < 0 || v > 255) || parts.any((p) => p.isEmpty || p.length > 3)) return false;
    return b[0] == 10 || b[0] == 192 && b[1] == 168 ||
        b[0] == 172 && b[1] >= 16 && b[1] <= 31 ||
        host == '127.0.0.1';
  }

  /// Accepts the *existing* PC QR payload, e.g. http://192.168.1.5:8787/personel
  /// but refuses public destinations to prevent sending the pairing PIN off LAN.
  static Uri? normalizeQr(String value) {
    final incoming = Uri.tryParse(value.trim());
    if (incoming == null || incoming.scheme != 'http' ||
        !isLocalHost(incoming.host) || incoming.userInfo.isNotEmpty) return null;
    if (incoming.path.isNotEmpty &&
        incoming.path != '/personel' && incoming.path != '/personel/') {
      return null;
    }
    return Uri(scheme: 'http', host: incoming.host,
        port: incoming.hasPort ? incoming.port : 8787);
  }

  /// Turns on sign-in from anywhere when the build has the public cloud config.
  Future<void> enableCloud(String client, {CloudLink? link}) async {
    final config = CloudConfig.fromEnvironment(client);
    cloud = link ?? (config == null ? null : CloudLink(config: config, client: client));
    await cloud?.restore();
  }

  Future<void> restore() async {
    host = webOrigin?.toString() ?? await _storage.read(key: 'lanUrl');
    token = await _storage.read(key: 'deviceToken');
    serverId = await _storage.read(key: 'serverId');
    employeeId = await _storage.read(key: 'employeeId');
    session = await _storage.read(key: 'lanSession');
    if (kIsWeb) session ??= browserSession;
  }

  Future<String> _deviceId() async {
    var id = await _storage.read(key: 'authDeviceId');
    if (id == null) {
      final r = Random.secure();
      id = '${kIsWeb ? 'web' : 'android'}-${List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join()}';
      await _storage.write(key: 'authDeviceId', value: id);
    }
    return id;
  }

  Future<Json> _auth(String method, String path, [Json? body]) async {
    if (host == null) throw const FormatException('Önce restoran bilgisayarını bulun.');
    final uri = Uri.parse(host!).replace(path: '/api/auth/$path',
        queryParameters: method == 'GET' ? {'client': 'personel'} : null);
    final response = method == 'GET'
        ? await _client.get(uri, headers: _headers()).timeout(const Duration(seconds: 8))
        : await _client.post(uri, headers: _headers(json: true),
            body: jsonEncode({'client': 'personel', ...?body})).timeout(const Duration(seconds: 12));
    if (kIsWeb) {
      // The browser stored (or cleared) the cookie itself.
      if (response.statusCode < 400 && method == 'POST' && (path == 'login' || path == 'activate')) session = browserSession;
      if (method == 'POST' && path == 'logout') session = null;
    }
    final setCookie = response.headers['set-cookie'] ?? '';
    final m = RegExp('$_cookie=([^;]*)').firstMatch(setCookie);
    if (m != null) {
      final v = m.group(1)!;
      if (v.isEmpty || setCookie.contains('Max-Age=0')) {
        session = null;
        await _storage.delete(key: 'lanSession');
      } else {
        session = v;
        await _storage.write(key: 'lanSession', value: v);
      }
    }
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    final result = data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
    if (response.statusCode >= 400) {
      throw FormatException(_authMessage('${result['error'] ?? ''}', result['message']));
    }
    return result;
  }

  static String _authMessage(String code, Object? message) => message is String && message.isNotEmpty
      ? message
      : switch (code) {
          'invalid_credentials' => 'Kullanıcı adı veya PIN hatalı.',
          'locked_out' || 'too_many_attempts' => 'Çok fazla hatalı deneme. Biraz sonra tekrar deneyin.',
          'invalid_pin' => 'PIN hatalı.',
          'invalid_activation' => 'Kullanıcı adı veya aktivasyon kodu hatalı ya da kodun süresi dolmuş.',
          'weak_password' => 'PIN 5 haneli rakam olmalı.',
          'weak_pin' => 'PIN 5 haneli rakam olmalı.',
          'password_required' => 'Mevcut PIN’inizi girin.',
          'inactive' => 'Hesap devre dışı.',
          'device_revoked' || 'revoked' => 'Bu cihazın oturumu kaldırıldı. Yeniden giriş yapın.',
          _ => 'Giriş yapılamadı.',
        };

  Future<Json> refreshSession() async {
    if (cloudMode) {
      return sessionInfo = {'required': true, 'session': {'status': 'ok',
        'username': cloud!.info!.username, 'employeeId': cloud!.info!.employeeId}};
    }
    return sessionInfo = await _auth('GET', 'session');
  }

  /// Username + 5-digit PIN. The first time this phone signs in, it also pairs
  /// itself with the laptop by that signed-in session: no QR, no pairing code.
  Future<void> login(String username, String pin) async {
    await _auth('POST', 'login', {'username': username.trim(), 'password': pin,
      'deviceId': await _deviceId(), 'label': kIsWeb ? 'Personel Tarayıcı' : 'Android Personel'});
    await _pairWithSession();
    await refreshSession();
    if (sessionEmployeeId != null) await saveEmployee(sessionEmployeeId!);
  }

  /// İlk Aktivasyon: one-time code from Windows › Kullanıcılar and the
  /// person's own 5-digit PIN (also this phone's unlock PIN).
  Future<void> activate({required String username, required String code,
      required String pin}) async {
    await _auth('POST', 'activate', {'username': username.trim(), 'code': code.trim(),
      'password': pin, 'pin': pin, 'deviceId': await _deviceId(), 'label': kIsWeb ? 'Personel Tarayıcı' : 'Android Personel'});
    await _pairWithSession();
    await refreshSession();
    if (sessionEmployeeId != null) await saveEmployee(sessionEmployeeId!);
  }

  /// Sets the laptop address (found by broadcast or typed) before signing in.
  /// Not persisted until the sign-in succeeds.
  void useServer(Uri url) {
    host = url.toString().replaceAll(RegExp(r'/$'), '');
  }

  Future<void> unlock({String? pin, String? password}) async {
    await _auth('POST', 'unlock', pin != null ? {'pin': pin} : {'password': password ?? ''});
    await refreshSession();
  }

  /// Sets or replaces this device's 5-digit PIN. The account password is
  /// always sent and checked on Windows (LocalAuth.setPin).
  Future<void> setPin(String pin, String password) async {
    await _auth('POST', 'pin', {'pin': pin, 'password': password});
  }

  Future<void> logout() async {
    if (cloud?.info != null) { try { await cloud!.logout(); } catch (_) {} }
    try { if (host != null) await _auth('POST', 'logout'); } catch (_) {}
    session = null;
    sessionInfo = const {};
    await _storage.delete(key: 'lanSession');
  }

  Future<void> saveEmployee(int id) async {
    employeeId = '$id';
    await _storage.write(key: 'employeeId', value: employeeId);
  }

  Future<void> _pairWithSession() async {
    if (token != null && serverId != null) return;
    if (host == null || session == null) throw const FormatException('Giriş yapılamadı.');
    final url = Uri.parse(host!);
    if (!isLocalHost(url.host)) throw const FormatException('Yalnızca restoran Wi-Fi ağı.');
    final response = await _client.post(
      url.replace(path: '/api/mobile/pair'),
      headers: _headers(json: true),
      body: jsonEncode({'deviceName': kIsWeb ? 'Nohut Personel Tarayıcı' : 'Nohut Personel Android'}),
    ).timeout(const Duration(seconds: 10));
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map || response.statusCode != 200 ||
        decoded['token'] is! String || decoded['serverId'] is! String) {
      throw FormatException(decoded is Map
          ? '${decoded['message'] ?? 'Cihaz bağlanamadı'}'
          : 'Cihaz bağlanamadı');
    }
    token = decoded['token'] as String;
    serverId = decoded['serverId'] as String;
    await _storage.write(key: 'lanUrl', value: host);
    await _storage.write(key: 'deviceToken', value: token);
    await _storage.write(key: 'serverId', value: serverId);
  }

  /// First-time discovery: asks every laptop on the Wi-Fi (`*`) and takes the
  /// first answer. Null when none answers.
  Future<Uri?> findServer() async {
    if (kIsWeb) return webOrigin;
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      final found = Completer<Uri>();
      final subscription = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final packet = socket?.receive();
        if (packet == null || !isLocalHost(packet.address.address)) return;
        final parts = utf8.decode(packet.data, allowMalformed: true).split(':');
        if (parts.length != 3 || parts[0] != 'NOHUT_HERE_V1') return;
        final port = int.tryParse(parts[2]);
        if (port == null || port < 1024 || port > 65535 || found.isCompleted) return;
        found.complete(Uri(scheme: 'http', host: packet.address.address, port: port));
      });
      socket.send(utf8.encode('NOHUT_DISCOVER_V1:*'), InternetAddress('255.255.255.255'), 8788);
      final uri = await found.future.timeout(const Duration(seconds: 3));
      await subscription.cancel();
      return uri;
    } catch (_) {
      return null;
    } finally {
      socket?.close();
    }
  }

  Future<Json> _jsonRequest(String path, {Json? body}) async {
    if (!paired) throw const FormatException('Önce cihazı eşleştirin.');
    final uri = Uri.parse(host!).replace(path: path);
    final response = body == null
        ? await _client.get(uri, headers: _headers())
            .timeout(const Duration(seconds: 8))
        : await _client.post(uri, headers: _headers(json: true),
            body: jsonEncode(body)).timeout(const Duration(seconds: 12));
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    if (data is! Map) throw const FormatException('Geçersiz sunucu yanıtı');
    final result = Map<String, dynamic>.from(data);
    if (response.statusCode == 401) {
      final code = '${result['error'] ?? ''}';
      if (code == 'auth_required' || code == 'expired' || code == 'locked' || code == 'unknown') {
        throw const FormatException('Giriş gerekli. Kullanıcı adınızla giriş yapın.');
      }
      throw const FormatException('Bu cihazın yetkisi kaldırılmış. Yeniden eşleştirin.');
    }
    if (response.statusCode == 409) {
      throw const FormatException('Başka cihaz siparişi değiştirdi. Önce yenileyin.');
    }
    if (response.statusCode >= 400) {
      throw FormatException('${result['message'] ?? result['error'] ?? 'Bağlantı hatası'}');
    }
    return result;
  }

  /// `/api/work/*` (Vardiya, Mesai, own pay). Needs an individual session;
  /// the server decides whose week it is. Returns the status with the body
  /// so the screen can tell an overlap warning (409) from a hard error.
  Future<(int, Json)> work(String method, String path,
      {Map<String, String>? query, Json? body}) async {
    if (!paired) throw const FormatException('Önce cihazı eşleştirin.');
    // Cloud app: there is no Windows address here (owner 2026-12-20).
    if (cloudMode) return cloudWork(cloud!, method, path, query: query, body: body);
    final uri = Uri.parse(host!).replace(path: '/api/work/$path',
        queryParameters: {'client': 'personel', ...?query});
    final response = method == 'GET'
        ? await _client.get(uri, headers: _headers()).timeout(const Duration(seconds: 8))
        : await _client.post(uri, headers: _headers(json: true),
            body: jsonEncode({'client': 'personel', ...?body}))
            // Publishing and photos go through Windows to GitHub: allow longer.
            .timeout(Duration(seconds: const {'publish', 'reconcile', 'image'}.contains(path) ? 90 : 12));
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    final result = data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
    if (response.statusCode == 401) {
      throw const FormatException('Giriş gerekli. Kullanıcı adınızla giriş yapın.');
    }
    return (response.statusCode, result);
  }

  /// `/api/menu/*` (QR menu draft). The server checks each `menu.*` grant
  /// and binds every edit to the draft it was based on; no keys on the phone.
  Future<(int, Json)> menu(String method, String path, {Json? body}) async {
    if (!paired) throw const FormatException('Önce cihazı eşleştirin.');
    if (cloudMode) {
      throw const FormatException('QR Menü Yönetimi bulutta Yönetici bölümünden veya restoran Wi-Fi’sinden yapılır.');
    }
    final uri = Uri.parse(host!).replace(path: '/api/menu/$path',
        queryParameters: method == 'GET' ? {'client': 'personel'} : null);
    final response = method == 'GET'
        ? await _client.get(uri, headers: _headers()).timeout(const Duration(seconds: 8))
        : await _client.post(uri, headers: _headers(json: true),
            body: jsonEncode({'client': 'personel', ...?body}))
            // Publishing and photos go through Windows to GitHub: allow longer.
            .timeout(Duration(seconds: const {'publish', 'reconcile', 'image'}.contains(path) ? 90 : 12));
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    final result = data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
    if (response.statusCode == 401) {
      throw const FormatException('Giriş gerekli. Kullanıcı adınızla giriş yapın.');
    }
    return (response.statusCode, result);
  }

  Future<Json> bootstrap() async {
    if (cloudMode) return cloud!.staffBootstrap();
    try {
      final data = await _jsonRequest('/api/mobile/bootstrap');
      if (data['serverId'] != serverId) {
        throw const FormatException('Başka restoran sunucusu tespit edildi.');
      }
      return data;
    } on SocketException {
      final found = await discover();
      if (!found) rethrow;
      return _jsonRequest('/api/mobile/bootstrap');
    } on TimeoutException {
      final found = await discover();
      if (!found) rethrow;
      return _jsonRequest('/api/mobile/bootstrap');
    }
  }

  /// Unified notification feed (same events on Windows and in the cloud),
  /// normalised to {id, category, title, body, createdAt, read}.
  Future<List<Json>> notificationFeed() async {
    final List raw;
    if (cloudMode) {
      final r = await cloud!.read('nohut_notifications_list', {'p_limit': 50});
      raw = r['items'] is List ? r['items'] as List : const [];
    } else {
      final r = await _jsonRequest('/api/notifications');
      raw = r['notifications'] is List ? r['notifications'] as List : const [];
    }
    return [
      for (final e in raw.whereType<Map>())
        if ((e['id'] ?? e['eventId']) != null)
          {'id': '${e['id'] ?? e['eventId']}', 'category': '${e['category'] ?? ''}',
           'title': '${e['title'] ?? ''}', 'body': '${e['body'] ?? ''}',
           'createdAt': '${e['createdAt'] ?? ''}', 'read': e['read'] == true},
    ];
  }

  Future<Json> submitOrder(Json payload) => cloudMode
      ? cloud!.enqueue(payload['orderId'] == null ? 'create_order' : 'add_order_items', payload)
      : _jsonRequest('/api/mobile/orders', body: payload);

  Future<Json> submitAction(Json payload) => cloudMode
      ? _cloudAction(payload)
      : _jsonRequest('/api/mobile/actions', body: payload);

  /// Trendyol Go Kabul Et / Hazır, performed by the laptop (online.act).
  Future<Json> submitPlatform(Json payload) => cloudMode
      ? cloud!.enqueue('platform_action', {...payload, 'action': payload['operation'] ?? payload['action']}..remove('operation')..remove('platform')..remove('orderNumber'))
      : _jsonRequest('/api/mobile/platform', body: payload);

  static const _cloudRoutes = {
    'pay': 'record_payment', 'payMixed': 'record_payment', 'payProducts': 'record_payment', 'discount': 'record_payment',
    'splitEqual': 'split_bill', 'addGuest': 'split_bill', 'allocate': 'split_bill', 'resetGuests': 'split_bill',
    'move': 'move_order', 'close': 'close_order', 'status': 'mark_delivered',
    'editLine': 'edit_order_line', 'delete': 'delete_order',
    'printProductPayment': 'print_payment_receipt', 'printOrder': 'print_payment_receipt',
    'printAccount': 'print_account',
  };

  Future<Json> _cloudAction(Json payload) {
    final route = _cloudRoutes['${payload['action']}'];
    if (route == null) throw const FormatException('Bu uzaktan işlem henüz desteklenmiyor.');
    if (route == 'print_account') {
      return cloud!.enqueue(route, {for (final k in ['requestId', 'orderId', 'expectedDueCents']) k: payload[k]});
    }
    return cloud!.enqueue(route, payload);
  }

  /// LAN UDP broadcast: reconnect after DHCP IP changes without QR rescanning.
  Future<bool> discover() async {
    if (serverId == null || kIsWeb) return false;
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      final found = Completer<Uri>();
      final subscription = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final packet = socket?.receive();
        if (packet == null || !isLocalHost(packet.address.address)) return;
        final parts = utf8.decode(packet.data, allowMalformed: true).split(':');
        if (parts.length != 3 || parts[0] != 'NOHUT_HERE_V1' ||
            parts[1] != serverId) return;
        final port = int.tryParse(parts[2]);
        if (port == null || port < 1024 || port > 65535 || found.isCompleted) return;
        found.complete(Uri(scheme: 'http', host: packet.address.address, port: port));
      });
      final ping = utf8.encode('NOHUT_DISCOVER_V1:$serverId');
      socket.send(ping, InternetAddress('255.255.255.255'), 8788);
      final uri = await found.future.timeout(const Duration(seconds: 3));
      await subscription.cancel();
      // Probe authenticated endpoint before replacing the trusted URL.
      final response = await _client.get(uri.replace(path: '/api/mobile/bootstrap'),
        headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 5));
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (response.statusCode != 200 || data is! Map ||
          data['serverId'] != serverId) return false;
      host = uri.toString().replaceAll(RegExp(r'/$'), '');
      await _storage.write(key: 'lanUrl', value: host);
      return true;
    } catch (_) {
      return false;
    } finally {
      socket?.close();
    }
  }

  Future<void> forget() async {
    if (serverId != null) await ExpenseDraftStore.forServer(serverId!).disconnect();
    for (final key in ['lanUrl', 'deviceToken', 'serverId', 'employeeId', 'lanSession']) {
      await _storage.delete(key: key);
    }
    host = null;
    token = null;
    serverId = null;
    employeeId = null;
    session = null;
    sessionInfo = const {};
  }

  void close() => _client.close();
}

class StaffNotifications {
  final FlutterLocalNotificationsPlugin plugin = FlutterLocalNotificationsPlugin();
  bool initialized = false;

  Future<void> init() async {
    try {
      initialized = await plugin.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('ic_nohut_alert'),
        ),
      ) ?? false;
      if (initialized) {
        await plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      }
    } catch (_) {
      initialized = false;
    }
  }

  /// A unified feed event (payroll, print error, daily report, platform order…).
  Future<void> feedEvent(Json event) async {
    if (!initialized) return;
    final title = tr('${event['title']}'), body = AlertBody.parse('${event['body'] ?? ''}');
    final order = '${event['category']}'.startsWith('order');
    try {
      _logo ??= ByteArrayAndroidBitmap((await rootBundle.load('assets/nohut-logo.webp')).buffer.asUint8List());
    } catch (_) {}
    try {
      await plugin.show(
        '${event['id']}'.hashCode & 0x7fffffff,
        title, body.summary.isEmpty ? null : body.summary,
        NotificationDetails(android: AndroidNotificationDetails(
          order ? 'nohut_orders_v2' : 'nohut_events_v2', tr(order ? 'Yeni siparişler' : 'Bildirimler'),
          channelDescription: tr(order ? 'Masa, Gel-Al ve online siparişler' : 'Yorum, Mesai, rezervasyon ve uyarılar'),
          importance: order ? Importance.max : Importance.high, priority: order ? Priority.max : Priority.high,
          // Nohut's own look: green, logo, every product under each other.
          color: const Color(0xff12382B), largeIcon: _logo, subText: 'Nohut Falafel',
          category: order ? AndroidNotificationCategory.message : null,
          vibrationPattern: Int64List.fromList(order ? [0, 250, 120, 250, 120, 450] : [0, 250, 150, 250]),
          enableLights: true, ledColor: const Color(0xffC9A24B), ledOnMs: 800, ledOffMs: 1200,
          styleInformation: BigTextStyleInformation(body.html, htmlFormatBigText: true,
            contentTitle: title, summaryText: body.total.isEmpty ? null : body.total),
        )),
      );
    } catch (_) {}
  }
  AndroidBitmap<Object>? _logo;

  Future<void> newStaffOrder(Json notice) async {
    if (!initialized) return;
    final title = notice['action'] == 'Ek sipariş'
        ? 'Nohut · ${tr('Ek sipariş')}' : 'Nohut · ${tr('Yeni sipariş')}';
    final place = notice['table'] == null
        ? tr('Gel-Al') : tr('Masa ${notice['table']}');
    try {
      await plugin.show(
        (DateTime.now().millisecondsSinceEpoch ~/ 1000) % 100000,
        title,
        '${notice['staff'] ?? 'Personel'} · $place',
        const NotificationDetails(android: AndroidNotificationDetails(
          'nohut_staff_orders_v1',
          'Personel Siparişleri',
          channelDescription: 'Restoran personelinden yeni sipariş bildirimleri',
          importance: Importance.high,
          priority: Priority.high,
        )),
      );
    } catch (_) {
      // Notifications are supplementary: the full order remains in the app.
    }
  }
}

class PersonelController extends ChangeNotifier {
  PersonelController(this.api, this.notifications);
  final NohutApi api;
  final StaffNotifications notifications;
  Timer? _poller;
  Json state = {};
  int revision = -1;
  bool busy = false;
  bool online = false;
  bool firstLoad = true;
  String? error;
  final Set<String> seen = {};
  bool _disposed = false;
  // A slower poll must never overwrite a newer read or a completed write.
  int _refreshGeneration = 0;
  bool _current(int generation) => !_disposed && generation == _refreshGeneration;

  List<Json> get employees => rows(state['employees'])
      .where((e) => e['active'] == true && e['id'] is int).toList();
  List<Json> get products => rows(state['localMenu'])
      .where((p) => p['active'] != false && p['id'] is int &&
          p['price'] is num).toList();
  List<Json> get orders => rows(state['orders']);
  List<OpenAccount> get accounts => openAccountsOf(state);
  List<Json> get notices => rows(state['staffNotices']);

  /// The screens show the copy on this phone: reading only.
  bool get _copy => api.cloudMode && api.cloud?.offline.value == true;
  String get _noLink => api.cloudMode ? noInternet : 'Laptop bağlantısı gerekli.';

  Future<void> start() async {
    await api.restore();
    await notifications.init();
    if (api.paired) await refresh();
    if (_disposed) return;
    var tick = 0;
    _poller = Timer.periodic(const Duration(seconds: 9), (_) {
      // In the background (APK alerts) ask less often: every 27 s.
      final life = WidgetsBinding.instance.lifecycleState;
      final away = life != null && life != AppLifecycleState.resumed && life != AppLifecycleState.inactive;
      if (++tick % 3 != 0 && away) return;
      if (api.paired && !busy) unawaited(refresh());
    });
    notifyListeners();
  }

  Future<void> refresh() async {
    if (_disposed || !api.paired || busy) return;
    final generation = ++_refreshGeneration;
    try {
      final result = await api.bootstrap();
      if (!_current(generation)) return;
      try { await api.refreshSession(); } catch (_) {}
      if (!_current(generation)) return;
      final next = Map<String, dynamic>.from(result['state'] as Map);
      final incoming = rows(next['staffNotices']);
      if (!firstLoad) {
        final me = rows(next['employees']).where((x) => x['id'] == api.sessionEmployeeId).firstOrNull?['name'];
        for (final n in incoming) {
          if (me != null && n['staff'] == me) continue;
          final id = '${n['id'] ?? ''}';
          if (id.isNotEmpty && !seen.contains(id) &&
              (n['action'] == 'Yeni sipariş' || n['action'] == 'Ek sipariş')) {
            unawaited(notifications.newStaffOrder(n));
          }
        }
      }
      seen.addAll(incoming.map((n) => '${n['id']}'));
      await _feed(notify: !firstLoad, generation: generation);
      if (!_current(generation)) return;
      firstLoad = false;
      revision = result['revision'] as int;
      state = next;
      online = !_copy;
      error = null;
      final restaurant = api.serverId;
      if (restaurant != null && api.host != null) {
        final finance = ExpenseDraftStore.forServer(restaurant);
        finance.host = api.host;
        unawaited(finance.sync());
      }
    } catch (e) {
      if (!_current(generation)) return;
      online = false;
      error = '$e';
      // With Bireysel giriş zorunlu the server refuses the bootstrap until
      // someone signs in: learn that, so the Giriş Yap button appears.
      if (e is FormatException && e.message.startsWith('Giriş gerekli')) {
        try { await api.refreshSession(); } catch (_) {}
      }
    }
    if (_current(generation)) notifyListeners();
  }

  final Set<String> seenFeed = {};
  /// New feed events waiting to be shown as a pop-up in the open app.
  final List<Json> popups = [];

  int _presenceAge = 0;
  /// Personel with Varım off are not alerted (owner 2026-12-21). Until the
  /// server has answered, nothing is held back.
  Future<bool> _quiet() async {
    final cloud = api.cloudMode ? api.cloud : null;
    if (cloud == null) return false;
    if (cloud.presence.value == null || ++_presenceAge >= 6) {
      _presenceAge = 0;
      try { await cloud.syncPresence(); } catch (_) {}
    }
    return cloud.presence.value?.on == false;
  }

  /// Pulls the unified feed; the first pull only remembers what exists so an
  /// old backlog never floods the phone. Failures never break the refresh.
  Future<void> _feed({required bool notify, required int generation}) async {
    try {
      final items = await api.notificationFeed();
      final quiet = await _quiet();
      if (!_current(generation)) return;
      // The cloud list can catch up on a whole day at once: alert only news.
      final fresh = DateTime.now().toUtc().subtract(const Duration(hours: 1));
      for (final e in items) {
        final id = '${e['id']}';
        final at = DateTime.tryParse('${e['createdAt']}');
        final old = api.cloudMode && at != null && at.isBefore(fresh);
        if (seenFeed.add(id) && notify && (!quiet || e['category'] == 'personal') && !old && e['read'] != true) {
          // Neither alert is for an order this person sent (owner 2026-12-24).
          final me = api.sessionEmployeeId;
          final own = me == null ? null
              : '${rows(state['employees']).where((x) => x['id'] == me).firstOrNull?['name'] ?? ''}';
          final mine = (e['category'] == 'order.table' || e['category'] == 'order.pickup') &&
              own != null && AlertBody.sentBy('${e['body']}', own);
          if (mine) continue;
          unawaited(notifications.feedEvent(e));
          // Owner request 2026-12-18: also a pop-up in the open app (same
          // card as the Windows POS).
          if (popups.length < 20) popups.add(e);
        }
      }
    } catch (_) {}
  }

  bool _waits(Object? request) => rows(state['waitingOrders']).any((w) => w['requestId'] == request && w['state'] == 'waiting');

  /// The order number, or '' when the order waits for Nohut POS ([waited]).
  Future<String> sendOrder(Json order) async {
    if (_disposed || !online || busy) throw FormatException(_noLink);
    waited = false;
    busy = true;
    ++_refreshGeneration;
    notifyListeners();
    try {
      var result = await api.submitOrder(order);
      if (api.cloudMode && result['pending'] == true) {
        try {
          result = await api.cloud!.confirmOrder('${result['requestId']}');
        } on CloudCommandException catch (_) {
          // Nohut POS is off: the server keeps the order until it opens.
          await refreshAfterWrite();
          if (!_waits(result['requestId'])) rethrow;
          waited = true;
          return '';
        }
      }
      await refreshAfterWrite();
      return '${result['orderNumber'] ?? result['orderId'] ?? '—'}';
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Fiş Yazdır / other order action on the laptop. Returns an error text or null.
  Future<String?> orderAction(Json payload) => _write(() => api.submitAction(payload));

  /// Trendyol Go Kabul Et / Hazır. Returns an error text or null.
  Future<String?> platformAction(Json payload) => _write(() => api.submitPlatform(payload));

  /// The last action is kept by the server until Nohut POS opens.
  bool waited = false;

  Future<String?> _write(Future<Json> Function() send) async {
    if (_disposed || !online || busy) return _noLink;
    waited = false;
    busy = true;
    ++_refreshGeneration;
    notifyListeners();
    try {
      var result = await send();
      if (api.cloudMode && result['pending'] == true && result['requestId'] is String) {
        // Wait for Nohut POS like an order does; a POS refusal (for example
        // "Veriler değişti") comes back as its message, never as success.
        try {
          result = await api.cloud!.confirmOrder(result['requestId'] as String);
        } on CloudCommandException catch (_) {}
      }
      await refreshAfterWrite();
      if (result['pending'] == true && _waits(result['requestId'])) {
        waited = true;
        return null;
      }
      if (result['pending'] == true) return 'İşlem kasaya iletildi; henüz onaylanmadı. Tekrar göndermeden kontrol edin.';
      return null;
    } on FormatException catch (e) {
      return e.message;
    } catch (e) {
      return '$e';
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> refreshAfterWrite() async {
    if (_disposed) return;
    final generation = ++_refreshGeneration;
    try {
      final result = await api.bootstrap();
      if (!_current(generation)) return;
      state = Map<String, dynamic>.from(result['state'] as Map);
      revision = result['revision'] as int;
      seen.addAll(rows(state['staffNotices']).map((e) => '${e['id']}'));
      online = !_copy;
      error = null;
      final restaurant = api.serverId;
      if (restaurant != null && api.host != null) {
        final finance = ExpenseDraftStore.forServer(restaurant);
        finance.host = api.host;
        unawaited(finance.sync());
      }
    } catch (e) {
      if (!_current(generation)) return;
      error = '$e';
      online = false;
    }
    if (_current(generation)) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _poller?.cancel();
    api.close();
    super.dispose();
  }
}

String requestId() {
  return newCloudRequestId();
}

