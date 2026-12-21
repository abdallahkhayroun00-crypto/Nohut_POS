import 'local_name.dart';
import 'operations.dart';
import 'floor_plan.dart' show positionsFromJson;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'staff_commands.dart';
import 'pos_logic.dart';
import 'reservation_checkin.dart' show staffReservationProjection;
import 'campaign_menu.dart';
import 'customer_accounts.dart';
import 'pos_store.dart';
import 'mobile_pairing.dart';
import 'finance_sync_server.dart';
import 'google_business.dart';
import 'lan_auth_gate.dart';
import 'yonetici_api.dart';
import 'workforce_api.dart';
import 'qr_menu_lan_api.dart';
import 'qr_menu_remote.dart';
import 'notification_events.dart';
import 'platform_management.dart';

/// Native Flutter Windows HTTP server for employee phones. No Python process.
class PosLanServer extends ChangeNotifier {
  PosLanServer(this.store, {this.port = 8787, String? staffHtml, String? yoneticiHtml,
      this.googleProvider, this.platformAction, this.platformWritable, this.authGate, this.menuRemote, this.platforms,
      String? webRoot})
    : _staffHtml = staffHtml, _yoneticiHtml = yoneticiHtml,
      webRoot = webRoot ?? '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}web';
  /// Folder with the browser builds of the phone apps, next to the exe:
  /// web/personel, served at /app/ (Personel + Yönetim in one browser app).
  final String webRoot;
  static const _webApps = {'/app/': 'personel'};
  static const _webTypes = {
    'html': 'text/html; charset=utf-8', 'js': 'text/javascript; charset=utf-8', 'mjs': 'text/javascript; charset=utf-8',
    'json': 'application/json', 'wasm': 'application/wasm', 'png': 'image/png', 'ico': 'image/x-icon',
    'otf': 'font/otf', 'ttf': 'font/ttf', 'webp': 'image/webp', 'css': 'text/css; charset=utf-8',
    'svg': 'image/svg+xml', 'txt': 'text/plain; charset=utf-8', 'symbols': 'application/octet-stream', 'bin': 'application/octet-stream',
    'frag': 'application/octet-stream',
  };

  /// The app folder for [name] when its build is installed.
  bool webAppInstalled(String name) =>
      File('$webRoot${Platform.pathSeparator}$name${Platform.pathSeparator}index.html').existsSync();

  /// Serves one file of a browser app. Restaurant network only; no path
  /// can leave the app folder.
  Future<bool> _serveWebApp(HttpRequest request, String resource) async {
    // Personel and Yönetim are one app now; old Yönetim links open its sign-in.
    if ((resource == '/yonetim-app' || resource.startsWith('/yonetim-app/')) && webAppInstalled('personel')) {
      request.response.statusCode = HttpStatus.movedTemporarily;
      request.response.headers.set(HttpHeaders.locationHeader, '/app/?rol=yonetici');
      await request.response.close();
      return true;
    }
    for (final e in _webApps.entries) {
      final prefix = e.key;
      if (resource != prefix.substring(0, prefix.length - 1) && !resource.startsWith(prefix)) continue;
      if (request.method != 'GET' && request.method != 'HEAD') return false;
      final addr = request.connectionInfo?.remoteAddress.address ?? '';
      if (!_privateIp(addr) && addr != '127.0.0.1' && addr != '::1') {
        _json(request.response, 403, {'error': 'lan_only'});
        return true;
      }
      if (resource == prefix.substring(0, prefix.length - 1)) {
        request.response.statusCode = HttpStatus.movedTemporarily;
        request.response.headers.set(HttpHeaders.locationHeader, prefix);
        await request.response.close();
        return true;
      }
      var rel = resource.substring(prefix.length);
      if (rel.isEmpty) rel = 'index.html';
      final parts = rel.split('/');
      if (parts.any((p) => p.isEmpty || p == '.' || p == '..' || p.contains('\\') || p.contains(':'))) {
        _json(request.response, 404, {'error': 'not_found'});
        return true;
      }
      final root = '$webRoot${Platform.pathSeparator}${e.value}';
      var file = File([root, ...parts].join(Platform.pathSeparator));
      if (!file.existsSync()) {
        // Unknown paths inside the app open the app itself.
        if (rel.contains('.')) {
          _json(request.response, 404, {'error': 'not_found'});
          return true;
        }
        file = File('$root${Platform.pathSeparator}index.html');
        if (!file.existsSync()) {
          _json(request.response, 404, {'error': 'web_app_missing'});
          return true;
        }
      }
      final ext = file.path.split('.').last.toLowerCase();
      request.response.headers.set(HttpHeaders.contentTypeHeader, _webTypes[ext] ?? 'application/octet-stream');
      request.response.headers.set('X-Content-Type-Options', 'nosniff');
      // index.html, the service worker and the version file always fresh;
      // the rest is versioned by each build.
      final fresh = const {'index.html', 'flutter_service_worker.js', 'version.json', 'flutter_bootstrap.js', 'manifest.json'}
          .contains(parts.last);
      if (fresh) {
        request.response.headers.set('Cache-Control', 'no-store');
      } else {
        // Revalidate every time (a new Setup never leaves old code behind);
        // an unchanged file costs one tiny 304 instead of megabytes.
        final stat = file.statSync();
        final tag = '"${stat.modified.millisecondsSinceEpoch.toRadixString(36)}-${stat.size.toRadixString(36)}"';
        request.response.headers.set('Cache-Control', 'no-cache');
        request.response.headers.set(HttpHeaders.etagHeader, tag);
        if (request.headers.value(HttpHeaders.ifNoneMatchHeader) == tag) {
          request.response.statusCode = HttpStatus.notModified;
          await request.response.close();
          return true;
        }
      }
      if (request.method == 'HEAD') {
        await request.response.close();
        return true;
      }
      await request.response.addStream(file.openRead());
      await request.response.close();
      return true;
    }
    return false;
  }
  String? _yoneticiHtml;
  late final YoneticiApi? yonetici = authGate == null ? null : YoneticiApi(store, authGate!, platforms: platforms);
  late final WorkforceApi? workforce = authGate == null ? null : WorkforceApi(store, authGate!, google: googleProvider);
  late final QrMenuLanApi? menuApi =
      authGate == null ? null : QrMenuLanApi(store, authGate!, remote: menuRemote);
  /// Phones' QR publish / photo / POS sync, done with Windows' own key.
  final QrMenuRemoteService? menuRemote;
  /// Platform Yönetimi control shared with the Windows page.
  final PlatformControl? platforms;
  late final LanNotificationsApi? notifications =
      authGate == null ? null : LanNotificationsApi(store, authGate!.auth);
  /// Individual LAN logins (spec §23.4). Null = legacy shared panel only.
  final LanAuthGate? authGate;
  final PosStore store;
  /// Runs a staff phone's Trendyol Go Kabul Et / Hazır through the laptop's
  /// own integration (same validation and platform pre-check as the POS).
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> request)?
      platformAction;
  final bool Function()? platformWritable;
  final GoogleBusiness Function()? googleProvider;
  late final MobilePairing pairing = MobilePairing(store);
  late final FinanceSyncServer financeSync = FinanceSyncServer(store, menuRemote: menuRemote, platforms: platforms, staffProjection: _staffState,
      platformAction: platformAction, platformWritable: platformWritable,
      googleProvider: googleProvider, ownerEmployeeIds: () => authGate?.auth.ownerEmployeeIds() ?? const []);
  HttpServer? _server;
  RawDatagramSocket? _discovery;
  LocalNameResponder? _localName;
  String? error;
  int port;
  String? selectedIp;
  List<String> addresses = const [];
  String? _staffHtml;
  bool _starting = false, _disposed = false;
  int _generation = 0;
  bool get starting => _starting;

  bool get running => _server != null;
  bool get available => addresses.any((a) => a != '127.0.0.1');
  String get staffUrl => 'http://${selectedIp ?? '127.0.0.1'}:$port/personel';

  /// Same address every day, whatever IP the router gives (needs the phone on
  /// the same Wi-Fi; iPhone and Android 12+ resolve .local names).
  String get stableUrl => 'http://${LocalNameResponder.defaultName}:$port';
  bool get stableNameActive => _localName?.running ?? false;
  String get adminBrowserUrl => 'Windows Yönetici Paneli';

  Future<void> discover() async {
    if (_disposed) return;
    error = null;
    List<NetworkInterface> list;
    try {
      list = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
    } on SocketException catch (e) {
      if (_disposed) return;
      addresses = const [];
      selectedIp = '127.0.0.1';
      error = 'Wi-Fi adresi okunamadı; yerel bağlantı korunuyor: $e';
      notifyListeners();
      return;
    }
    if (_disposed) return;
    final found = <String>[];
    final ranked = <(String, String)>[];
    for (final interface in list) {
      for (final address in interface.addresses) {
        final ip = address.address;
        if (!_privateIp(ip) || found.contains(ip)) continue;
        found.add(ip);
        ranked.add((interface.name.toLowerCase(), ip));
      }
    }
    ranked.sort((a, b) {
      int rank(String x) {
        if (x.contains('wi-fi') ||
            x.contains('wlan') ||
            x.contains('wireless')) {
          return 0;
        }
        if (x.contains('ethernet')) return 1;
        return 2;
      }

      return rank(a.$1).compareTo(rank(b.$1));
    });
    addresses = ranked.map((v) => v.$2).toList(growable: false);
    if (selectedIp == null || !addresses.contains(selectedIp)) {
      selectedIp = addresses.isEmpty ? '127.0.0.1' : addresses.first;
    }
    notifyListeners();
  }

  static bool _privateIp(String ip) {
    final bytes = InternetAddress.tryParse(ip)?.rawAddress;
    if (bytes == null || bytes.length != 4) return false;
    return bytes[0] == 10 ||
        (bytes[0] == 192 && bytes[1] == 168) ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31);
  }

  void chooseIp(String value) {
    if (addresses.contains(value)) {
      selectedIp = value;
      notifyListeners();
    }
  }

  Future<void> start() async {
    if (_disposed || _server != null || _starting) return;
    _starting = true;
    final generation = _generation;
    error = null;
    notifyListeners();
    try {
      await discover();
      if (_disposed || generation != _generation) return;
      _staffHtml ??= await rootBundle.loadString('assets/staff.html');
      if (authGate != null && _yoneticiHtml == null) {
        try {
          _yoneticiHtml = await rootBundle.loadString('assets/yonetici.html');
        } catch (e) {
          debugPrint('Yönetici page unavailable: $e'); // Personel keeps working.
        }
      }
      if (_disposed || generation != _generation) return;
      final bound = await HttpServer.bind(InternetAddress.anyIPv4, port);
      if (_disposed || generation != _generation) {
        await bound.close(force: true);
        return;
      }
      // gzip for phones that accept it: the web app (≈11 MB) shrinks to ≈4 MB
      // and JSON replies to a fraction, which matters on busy restaurant Wi-Fi.
      bound.autoCompress = true;
      _server = bound;
      port = _server!.port;
      // Broadcast discovery works only on the local restaurant network.
      // A paired phone compares the stable opaque serverId before reconnecting.
      try {
        _discovery = await RawDatagramSocket.bind(
            InternetAddress.anyIPv4, 8788);
        _discovery!.listen((event) {
          if (event != RawSocketEvent.read) return;
          final packet = _discovery?.receive();
          if (packet == null) return;
          final ip = packet.address.address;
          if (!_privateIp(ip) && ip != '127.0.0.1') return;
          final message = utf8.decode(packet.data, allowMalformed: true);
          // A paired phone asks for its own serverId; a new phone (no QR any
          // more) asks with `*` and lists the laptops that answer.
          if (message != 'NOHUT_DISCOVER_V1:${pairing.serverId}' && message != 'NOHUT_DISCOVER_V1:*') return;
          final reply = utf8.encode(
              'NOHUT_HERE_V1:${pairing.serverId}:$port');
          _discovery?.send(reply, packet.address, packet.port);
        });
      } catch (e) {
        debugPrint('Optional Android LAN discovery unavailable: $e');
      }
      final responder = LocalNameResponder(addresses: () => [
            if (selectedIp != null && selectedIp != '127.0.0.1') selectedIp!,
            ...addresses.where((a) => a != selectedIp),
          ]);
      await responder.start();
      _localName = responder;
      _server!.listen(
        (r) => _handle(r).catchError((Object e, StackTrace stack) {
          debugPrint('LAN server error: $e');
          try {
            _json(r.response, 500, {'error': 'server_error'});
          } catch (_) {
            try {
              r.response.close();
            } catch (_) {}
          }
        }),
        onError: (Object e) {
          if (_disposed) return;
          error = 'Local Server error: $e';
          notifyListeners();
        },
      );
    } catch (e) {
      if (_disposed || generation != _generation) return;
      error = 'Port $port kullanılamıyor: $e';
    } finally {
      _starting = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> stop() async {
    _generation++;
    final server = _server;
    _server = null;
    _discovery?.close();
    _discovery = null;
    _localName?.stop();
    _localName = null;
    await server?.close(force: true);
    if (!_disposed) notifyListeners();
  }

  void _json(HttpResponse response, int status, Map<String, dynamic> data) {
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    response.headers.set('Cache-Control', 'no-store');
    response.headers.set('X-Content-Type-Options', 'nosniff');
    response.write(jsonEncode(data));
    response.close();
  }

  // Hide unpublished products from staff phones without touching SQLite or
  // archived order snapshots used for accounting and reprints.
  Map<String, dynamic> _staffState(Map<String, dynamic> source) {
    // Phone ordering does not need the cash book, settings, old receipts,
    // payments, reconciliation records or the closed-order archive.
    return {
      'floorPlan': {
        for (final entry in positionsFromJson(source['floorPositions']).entries)
          '${entry.key}': {
            'x': entry.value.left,
            'y': entry.value.top,
            'width': entry.value.width,
            'height': entry.value.height,
          },
      },
      'reservations': staffReservationProjection(source, DateTime.now().toUtc()),
      // Saved customers (owner 2026-12-18): staff phones suggest a guest
      // after a few digits when taking a reservation or Gel-Al.
      'customers': [
        for (final c in asMaps(source['customers']))
          {'id': c['id'], 'name': c['name'], 'phone': c['phone']},
      ],
      'employees': asMaps(source['employees'])
          .map(
            (e) => {
              for (final key in ['id', 'name', 'active']) key: e[key],
            },
          )
          .toList(),
      'openAccounts': openAccountRows(source),
      'localMenu': productsBySales(source)
          .where((p) => p['active'] != false)
          .toList(),
      // Send only sanitized order information to the staff panel.
      // API credentials, customer address, contact and financial internals stay on the laptop.
      'trendyolGoOrders': asMaps(source['trendyolGoOrders']).reversed
          .where((order) => const {'created', 'picking', 'invoiced', 'shipped'}
              .contains('${order['status'] ?? ''}'.trim().toLowerCase()))
          .map(
            (o) => {
              for (final key in [
                'dailyNumber',
                'numberDay',
                'orderNumber',
                'orderCode',
                'status',
                'createdAt',
                'totalCents',
                'paymentType',
                'customerNote',
                'pickup',
                'testPackage',
                'packageId',
                'preparationMinutes',
                'kitchenPrintState',
              ])
                key: o[key],
              'lines': [
                for (final l in asMaps(o['lines']))
                  {
                    for (final key in [
                      'name',
                      'qty',
                      'unitPriceCents',
                      'options',
                      'removed',
                      'extras',
                    ])
                      key: l[key],
                  },
              ],
            },
          )
          .toList(),
      'orders': asMaps(source['orders'])
          .where(
            (o) =>
                ['Masa', 'Gel-Al'].contains(o['source']) &&
                o['closed'] != true &&
                o['cancelled'] != true &&
                o['tableReleased'] != true,
          )
          .map(
            (o) => {
              for (final key in [
                'id',
                'dailyNumber',
                'numberDay',
                'source',
                'table',
                'createdAt',
                'serviceStatus',
                'customer',
                'batches',
                'discount',
              ])
                key: o[key],
              'grossCents': orderGrossCents(o),
              'totalCents': orderTotalCents(o),
              'paidCents': orderPaidCents(o),
              'dueCents': orderDueCents(o),
              'guestChecks': [
                for (final guest in asMaps(o['guestChecks']))
                  {
                    ...guest,
                    'balanceCents': guestBalance(o, guest['id'] as int),
                  },
              ],
              'serviceStartedAt': o['serviceStartedAt'],
              'readyAt': o['readyAt'],
              'deliveredAt': o['deliveredAt'],
            },
          )
          .toList(),
    };
  }

  String? _token(HttpRequest r, {String? client}) => LanAuthGate.tokenFrom(
      cookie: r.headers.value(HttpHeaders.cookieHeader),
      authorization: r.headers.value(HttpHeaders.authorizationHeader),
      client: client ?? _clientOf(r));

  /// Which browser app a request belongs to (each has its own session cookie).
  static String _clientOf(HttpRequest r, [Json? body]) {
    final path = r.uri.path;
    if (path.startsWith('/api/owner/') || path.startsWith('/api/yonetici/')) return 'yonetici';
    final c = body?['client'] ?? r.uri.queryParameters['client'];
    return c == 'yonetici' ? 'yonetici' : 'personel';
  }

  bool _sameOrigin(HttpRequest r) {
    final origin = r.headers.value('origin');
    return origin == null || Uri.tryParse(origin)?.authority == r.headers.value('host');
  }

  /// Applies the LAN auth gate; writes the refusal and returns null when denied.
  GateDecision? _guard(HttpRequest r, String operation, {bool touch = true}) {
    final gate = authGate;
    if (gate == null) return const GateDecision.allow(null);
    final d = gate.guard(token: _token(r), client: 'personel', operation: operation, touch: touch);
    if (d.allowed) return d;
    _json(r.response, d.status, {'error': d.error});
    return null;
  }

  /// LAN-only, same-origin JSON body for the authenticated browser APIs.
  /// Writes the refusal and returns null when the request is not acceptable.
  Future<Json?> _lanJsonBody(HttpRequest request, int limit) async {
    final addr = request.connectionInfo?.remoteAddress.address ?? '';
    if (!_privateIp(addr) && addr != '127.0.0.1' && addr != '::1') {
      _json(request.response, 403, {'error': 'lan_only'});
      return null;
    }
    if (!_sameOrigin(request)) {
      _json(request.response, 403, {'error': 'origin'});
      return null;
    }
    Json body = {...request.uri.queryParameters};
    if (request.method == 'POST') {
      final chunks = <int>[];
      await for (final part in request) {
        chunks.addAll(part);
        if (chunks.length > limit) {
          _json(request.response, 413, {'error': 'payload_size'});
          return null;
        }
      }
      try {
        final decoded = chunks.isEmpty ? const {} : jsonDecode(utf8.decode(chunks));
        if (decoded is! Map) throw const FormatException('invalid');
        body = Map<String, dynamic>.from(decoded);
      } on FormatException {
        _json(request.response, 422, {'error': 'invalid_request'});
        return null;
      }
    }
    return body;
  }

  void _reply(HttpRequest request, GateReply reply, {String? client}) {
    final c = client ?? _clientOf(request);
    if (reply.setToken != null) {
      request.response.headers.add(HttpHeaders.setCookieHeader,
          LanAuthGate.cookieHeader(reply.setToken!, client: c));
    } else if (reply.clearToken) {
      request.response.headers.add(HttpHeaders.setCookieHeader, LanAuthGate.clearCookieFor(c));
    }
    _json(request.response, reply.status, reply.body);
  }

  Future<void> _handleYonetici(HttpRequest request, String path) async {
    final api = yonetici;
    if (api == null) {
      _json(request.response, 404, {'error': 'not_found'});
      return;
    }
    final body = await _lanJsonBody(request, 64 * 1024);
    if (body == null) return;
    _reply(request, await api.handle(request.method, path,
        request.uri.queryParameters, body, token: _token(request)));
  }

  Future<void> _handleNotifications(HttpRequest request, bool markRead) async {
    final api = notifications, gate = authGate;
    if (api == null || gate == null) {
      _json(request.response, 404, {'error': 'not_found'});
      return;
    }
    final body = await _lanJsonBody(request, 16 * 1024);
    if (body == null) return;
    if ((request.method == 'POST') != markRead) {
      _json(request.response, 405, {'error': 'method_not_allowed'});
      return;
    }
    final client = body['client'] == 'yonetici' ? 'yonetici' : 'personel';
    final d = gate.guard(token: _token(request, client: client), client: client,
        operation: client == 'yonetici' ? 'dashboard.view' : 'tables.view',
        touch: markRead, forceRequired: true);
    if (!d.allowed) {
      _json(request.response, d.status, {'error': d.error});
      return;
    }
    _json(request.response, 200, markRead ? api.markRead(d.context!, body) : api.list(d.context!));
  }

  Future<void> _handleAuth(HttpRequest request, String path) async {
    final gate = authGate;
    if (gate == null) {
      _json(request.response, 404, {'error': 'not_found'});
      return;
    }
    final body = await _lanJsonBody(request, 8 * 1024);
    if (body == null) return;
    final addr = request.connectionInfo?.remoteAddress.address ?? '';
    final client = _clientOf(request, body);
    final reply = await gate.handle(request.method, path, body,
        token: _token(request, client: client), ip: addr);
    _reply(request, reply, client: client);
  }

  Future<void> _handle(HttpRequest request) async {
    final uri = request.uri;
    final resource = uri.path;
    if (await _serveWebApp(request, resource)) return;
    if (resource.startsWith('/api/auth/')) {
      await _handleAuth(request, resource.substring('/api/auth/'.length));
      return;
    }
    if (resource == '/api/notifications' || resource == '/api/notifications/read') {
      await _handleNotifications(request, resource.endsWith('/read'));
      return;
    }
    if (resource.startsWith('/api/work/')) {
      final api = workforce;
      if (api == null) {
        _json(request.response, 404, {'error': 'not_found'});
        return;
      }
      final body = await _lanJsonBody(request, 32 * 1024);
      if (body == null) return;
      _reply(request, await api.handle(request.method, resource.substring('/api/work/'.length),
          request.uri.queryParameters, body, token: _token(request)));
      return;
    }
    if (resource.startsWith('/api/menu/')) {
      final api = menuApi;
      if (api == null) {
        _json(request.response, 404, {'error': 'not_found'});
        return;
      }
      // A product photo (≤ 6 MB) travels base64-encoded; everything else is small.
      final sub = resource.substring('/api/menu/'.length);
      final body = await _lanJsonBody(request, sub == 'image' ? 8400 * 1024 : 32 * 1024);
      if (body == null) return;
      _reply(request, await api.handle(request.method, sub,
          request.uri.queryParameters, body, token: _token(request)));
      return;
    }
    if (resource.startsWith('/api/yonetici/')) {
      await _handleYonetici(request, resource.substring('/api/yonetici/'.length));
      return;
    }
    if (request.method == 'GET' && ['/yonetici', '/yonetici/'].contains(resource) &&
        _yoneticiHtml != null && authGate != null) {
      request.response.headers.contentType = ContentType.html;
      request.response.headers.set('Cache-Control', 'no-store');
      request.response.headers.set('X-Content-Type-Options', 'nosniff');
      request.response.headers.set('X-Frame-Options', 'DENY');
      request.response.headers.set('Referrer-Policy', 'no-referrer');
      request.response.write(_yoneticiHtml);
      await request.response.close();
      return;
    }
    if (request.method == 'POST' && resource == '/api/owner/v1') {
      // Yönetim app in the restaurant browser: the owner's own LAN session
      // (username + PIN) instead of the phone's paired owner key.
      final gate = authGate;
      final addr = request.connectionInfo?.remoteAddress.address ?? '';
      if (gate == null || (!_privateIp(addr) && addr != '127.0.0.1' && addr != '::1')) {
        _json(request.response, 403, {'error': 'lan_only'});
        return;
      }
      final origin = request.headers.value('origin');
      if (origin != null && Uri.tryParse(origin)?.authority != request.headers.value('host')) {
        _json(request.response, 403, {'error': 'origin'});
        return;
      }
      final d = gate.guard(token: _token(request), client: 'yonetici', operation: 'dashboard.view', forceRequired: true);
      if (!d.allowed || d.context?.ok != true) {
        _json(request.response, d.allowed ? 401 : d.status, {'error': d.allowed ? 'auth_required' : d.error});
        return;
      }
      if (d.context!.isOwner != true) {
        _json(request.response, 403, {'error': 'owner_only', 'message': 'Yönetim uygulaması yalnızca işletme sahibi içindir.'});
        return;
      }
      final body = await _lanJsonBody(request, 256 * 1024);
      if (body == null) return;
      try {
        _json(request.response, 200, await financeSync.handleOwnerSession(body, pairing.serverId));
      } on FormatException catch (e) {
        _json(request.response, 422, {'ok': false, 'error': 'invalid', 'message': e.message});
      }
      return;
    }
    if (request.method == 'POST' && resource == '/api/finance/v1') {
      final addr = request.connectionInfo?.remoteAddress.address ?? '';
      if (!_privateIp(addr) && addr != '127.0.0.1') {
        _json(request.response, 403, {'error': 'lan_only'});
        return;
      }
      try {
        final bytes = <int>[];
        await for (final chunk in request.timeout(const Duration(seconds: 10))) {
          bytes.addAll(chunk);
          if (bytes.length > 256 * 1024) {
            _json(request.response, 413, {'error': 'payload_size'});
            return;
          }
        }
        final incoming = jsonDecode(utf8.decode(bytes));
        if (incoming is! Map) throw const FormatException('invalid');
        final result = await financeSync.handle(
          Map<String, dynamic>.from(incoming), pairing.serverId);
        _json(request.response, 200, result);
      } catch (_) {
        _json(request.response, 403, {'error': 'finance_authorization_required'});
      }
      return;
    }
    const brandFonts = [
      'Barlow-Regular.ttf',
      'Barlow-SemiBold.ttf',
      'Barlow-Bold.ttf',
      'BreeSerif-Regular.ttf',
    ];
    if (request.method == 'GET' &&
        brandFonts.any((font) => resource == '/assets/fonts/$font')) {
      final font = resource.substring('/assets/fonts/'.length);
      final bytes = await rootBundle.load('assets/brand/fonts/$font');
      request.response.headers.set('Content-Type', 'font/ttf');
      request.response.headers.set('Cache-Control', 'public, max-age=86400');
      request.response.add(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
      await request.response.close();
      return;
    }
    if (request.method == 'GET' && resource == '/assets/nohut-logo.webp') {
      final bytes = await rootBundle.load('assets/brand/nohut-logo.webp');
      request.response.headers.set('Content-Type', 'image/webp');
      request.response.headers.set('Cache-Control', 'public, max-age=86400');
      request.response.add(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
      await request.response.close();
      return;
    }
    if (request.method == 'GET' && ['/', '/personel', '/personel/'].contains(resource) &&
        authGate != null && webAppInstalled('personel')) {
      // Owner request 2026-12-18: phones in the restaurant get the same
      // Personel app as the Android phones. The old page stays at /personel/eski.
      request.response.statusCode = HttpStatus.movedTemporarily;
      request.response.headers.set(HttpHeaders.locationHeader, '/app/');
      await request.response.close();
      return;
    }
    if (request.method == 'GET' &&
        ['/', '/personel', '/personel/', '/personel/eski', '/personel/eski/'].contains(resource)) {
      request.response.headers.contentType = ContentType.html;
      request.response.headers.set('Cache-Control', 'no-store');
      request.response.headers.set('X-Content-Type-Options', 'nosniff');
      request.response.write(_staffHtml);
      await request.response.close();
      return;
    }
    if (request.method == 'GET' && resource == '/api/health') {
      _json(request.response, 200, {
        'online': true,
        'revision': store.read().revision,
        'serverId': pairing.serverId,
      });
      return;
    }
    // Restaurant state and staff APIs are for the restaurant network only,
    // and follow Bireysel giriş zorunlu like every other staff read.
    if (resource == '/api/state' || resource == '/api/bootstrap' ||
        resource == '/api/mobile/bootstrap' || resource.startsWith('/api/staff/')) {
      final addr = request.connectionInfo?.remoteAddress.address ?? '';
      if (!_privateIp(addr) && addr != '127.0.0.1' && addr != '::1') {
        _json(request.response, 403, {'error': 'lan_only'});
        return;
      }
    }
    if (request.method == 'GET' &&
        (resource == '/api/state' || resource == '/api/bootstrap') &&
        _guard(request, 'tables.view', touch: false) == null) {
      return;
    }
    if (request.method == 'GET' && resource == '/api/state') {
      final current = store.read();
      _json(request.response, 200, {
        'revision': current.revision,
        'state': {
          ..._staffState(current.data),
          'tgoCanWrite': platformWritable?.call() ?? false,
        },
      });
      return;
    }
    if (request.method == 'GET' && resource == '/api/bootstrap') {
      final current = store.read();
      _json(request.response, 200, {
        'online': true,
        'revision': current.revision,
        'state': {
          ..._staffState(current.data),
          'tgoCanWrite': platformWritable?.call() ?? false,
        },
        'ip': selectedIp,
        'port': port,
        'staffUrl': staffUrl,
        'adminUrl': adminBrowserUrl,
        'storage': 'SQLite (Flutter Desktop)',
        'updatedAt': current.updatedAt,
      });
      return;
    }
    if (request.method == 'GET' && resource == '/api/mobile/bootstrap') {
      if (!pairing.authorized(request.headers.value('authorization'))) {
        _json(request.response, 401, {'error': 'pairing_required'});
        return;
      }
      if (_guard(request, 'tables.view', touch: false) == null) return;
      final snapshot = store.read();
      final state = _staffState(snapshot.data);
      state['tgoCanWrite'] = platformWritable?.call() ?? false;
      state['staffNotices'] = [
        for (final notice in asMaps(snapshot.data['staffNotices']).take(30))
          {
            for (final key in ['id', 'staff', 'action', 'table', 'orderId', 'at'])
              key: notice[key],
          },
      ];
      _json(request.response, 200, {
        'revision': snapshot.revision,
        'serverId': pairing.serverId,
        'state': state,
      });
      return;
    }

    if (request.method == 'POST' &&
        ['/api/mobile/pair', '/api/mobile/orders', '/api/mobile/actions', '/api/mobile/platform']
            .contains(resource)) {
      final addr = request.connectionInfo?.remoteAddress.address ?? '';
      if (!_privateIp(addr) && addr != '127.0.0.1' && addr != '::1') {
        _json(request.response, 403, {'error': 'lan_only'});
        return;
      }
      if (resource != '/api/mobile/pair' &&
          !pairing.authorized(request.headers.value('authorization'))) {
        _json(request.response, 401, {'error': 'device_revoked_or_unpaired'});
        return;
      }
      if (request.contentLength > 256 * 1024) {
        _json(request.response, 413, {'error': 'payload_size'});
        return;
      }
      final chunks = <int>[];
      await for (final chunk in request) {
        chunks.addAll(chunk);
        if (chunks.length > 256 * 1024) {
          _json(request.response, 413, {'error': 'payload_size'});
          return;
        }
      }
      try {
        final payload = jsonDecode(utf8.decode(chunks));
        if (payload is! Map) throw const FormatException('İstek geçersiz');
        final decoded = Map<String, dynamic>.from(payload);
        final Json result;
        if (resource == '/api/mobile/pair') {
          if (decoded['pin'] == null) {
            // No QR, no pairing code: username + PIN already signed this person in.
            final gate = authGate;
            final session = gate?.guard(
                token: _token(request), client: 'personel', operation: 'tables.view',
                touch: false, forceRequired: true);
            if (session == null || !session.allowed || session.context?.ok != true) {
              _json(request.response, 401, {'error': 'auth_required'});
              return;
            }
            result = pairing.pairWithSession(decoded);
          } else {
            result = pairing.pair(addr, decoded);
          }
        } else {
          // A paired device is not a person. The same gate as the browser
          // app applies: with Bireysel giriş zorunlu an individual session
          // is required, and a session always fixes the acting employee.
          final isOrder = resource == '/api/mobile/orders';
          final isPlatform = resource == '/api/mobile/platform';
          final decision = _guard(request,
              isOrder ? 'orders.create' : isPlatform ? 'online.act' : LanAuthGate.operationForAction(decoded));
          if (decision == null) return;
          final acting = LanAuthGate.withIdentity(decoded, decision.context);
          if (isPlatform) {
            final handler = platformAction;
            if (handler == null) throw const FormatException('Trendyol Go işlemleri bu cihazda kapalı.');
            result = await handler(acting);
          } else {
            result = isOrder ? submitStaffOrder(store, acting) : submitStaffAction(store, acting);
          }
        }
        _json(request.response, 200, result);
      } on StaffConflict {
        _json(request.response, 409, {
          'error': 'conflict', 'revision': store.read().revision,
        });
      } on FormatException catch (e) {
        _json(request.response, 422, {
          'error': 'invalid_request', 'message': e.message,
        });
      } catch (e) {
        _json(request.response, 500, {'error': 'request_failed'});
      }
      return;
    }

    if (request.method == 'POST' && resource == '/api/staff/platform') {
      final origin = request.headers.value('origin');
      if (origin != null &&
          Uri.tryParse(origin)?.authority != request.headers.value('host')) {
        _json(request.response, 403, {'error': 'origin'});
        return;
      }
      final platformDecision = _guard(request, 'online.act');
      if (platformDecision == null) return;
      final chunks = <int>[];
      await for (final part in request) {
        chunks.addAll(part);
        if (chunks.length > 16 * 1024) {
          _json(request.response, 413, {'error': 'payload_size'});
          return;
        }
      }
      final handler = platformAction;
      if (handler == null) {
        _json(request.response, 503, {'error': 'unavailable',
          'message': 'Trendyol Go işlemleri bu cihazda kapalı.'});
        return;
      }
      try {
        final incoming = jsonDecode(utf8.decode(chunks));
        if (incoming is! Map) throw const FormatException('Geçersiz istek');
        final result = await handler(LanAuthGate.withIdentity(
            Map<String, dynamic>.from(incoming), platformDecision.context));
        _json(request.response, 200, result);
      } on FormatException catch (e) {
        _json(request.response, 422, {'error': 'invalid_action',
          'message': e.message});
      } catch (_) {
        _json(request.response, 502, {'error': 'platform_failed',
          'message': 'Trendyol Go işlemi tamamlanamadı. Partner Paneli’ni kontrol edin.'});
      }
      return;
    }
    if (request.method == 'POST' &&
        ['/api/staff/orders', '/api/staff/actions'].contains(resource)) {
      // Reject browser requests from unrelated origins (prototype has no login).
      final origin = request.headers.value('origin');
      if (origin != null &&
          Uri.tryParse(origin)?.authority != request.headers.value('host')) {
        _json(request.response, 403, {'error': 'origin'});
        return;
      }
      if (request.contentLength > 256 * 1024) {
        _json(request.response, 413, {'error': 'payload_size'});
        return;
      }
      final chunks = <int>[];
      await for (final part in request) {
        chunks.addAll(part);
        if (chunks.length > 256 * 1024) {
          _json(request.response, 413, {'error': 'payload_size'});
          return;
        }
      }
      try {
        final incoming = jsonDecode(utf8.decode(chunks));
        if (incoming is! Map) throw const FormatException('Geçersiz istek');
        final payload = Map<String, dynamic>.from(incoming);
        final isOrder = resource == '/api/staff/orders';
        final decision = _guard(request,
            isOrder ? 'orders.create' : LanAuthGate.operationForAction(payload));
        if (decision == null) return;
        final acting = LanAuthGate.withIdentity(payload, decision.context);
        final result = isOrder
            ? submitStaffOrder(store, acting)
            : submitStaffAction(store, acting);
        _json(request.response, 200, result);
      } on StaffConflict {
        _json(request.response, 409, {
          'error': 'conflict',
          'revision': store.read().revision,
        });
      } on FormatException catch (e) {
        _json(request.response, 422, {
          'error': 'invalid_order',
          'message': e.message,
        });
      }
      return;
    }
    if (request.method != 'GET') {
      _json(request.response, 405, {'error': 'method_not_allowed'});
      return;
    }
    _json(request.response, 404, {'error': 'not_found'});
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _server?.close(force: true);
    _discovery?.close();
    _localName?.stop();
    pairing.dispose();
    super.dispose();
  }
}
