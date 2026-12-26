/// Cloud mode for the Android apps: the same username + PIN, from anywhere.
/// Sign-in goes through the login BFF ([CloudSession]); reads call the
/// authorised `nohut_staff_state` / `nohut_owner_overview` RPCs with the
/// user's own token; writes are queued commands that Windows executes
/// ([CloudCommandChannel]). Nothing here decides who the person is or what
/// they may do: the database does.
library;

import 'dart:async';
import 'dart:convert';

import 'package:nohut_core/kitchen_count.dart' show KitchenDay;
import 'package:flutter/foundation.dart' show ValueNotifier, kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'package:nohut_core/nohut_core.dart' show bestSellersFirst;

import 'cloud_command_channel.dart';
import 'cloud_session.dart';
import 'offline.dart' hide Json;
import 'quick_lock.dart';
import 'trendyol_live.dart';
import 'waiting_orders.dart';
import 'sign_in_people.dart';
export 'trendyol_live.dart' show Json;


/// Build-time configuration (`--dart-define`). Public values only: the
/// Supabase publishable key is public by design; no secret is ever embedded.
class CloudConfig {
  const CloudConfig({required this.base, required this.supabase, required this.publishableKey});
  final Uri base, supabase;
  final String publishableKey;

  static CloudConfig? fromEnvironment(String client) {
    const url = String.fromEnvironment('NOHUT_SUPABASE_URL');
    const key = String.fromEnvironment('NOHUT_SUPABASE_PUBLISHABLE_KEY');
    const personel = String.fromEnvironment('NOHUT_CLOUD_BASE_PERSONEL', defaultValue: 'https://nohut-personel.pages.dev');
    const yonetici = String.fromEnvironment('NOHUT_CLOUD_BASE_YONETICI', defaultValue: 'https://nohut-yonetici.pages.dev');
    if (url.isEmpty || key.isEmpty) return null;
    // The one web app is served by both Pages projects; each has its own
    // login server on the same origin, so both roles use this page's origin.
    final web = kIsWeb && Uri.base.scheme == 'https' ? Uri.parse(Uri.base.origin) : null;
    // The APK signs in through Supabase (Edge Function nohut-auth), not
    // *.pages.dev: owner 2026-12-21, pages.dev is not reachable from the
    // phone's network in Turkey without a VPN, supabase.co is.
    final native = kIsWeb ? null : Uri.parse('${url.replaceAll(RegExp(r'/+$'), '')}/functions/v1/nohut-auth');
    return CloudConfig(
      base: web ?? native ?? Uri.parse(client == 'yonetici' ? yonetici : personel),
      supabase: Uri.parse(url),
      publishableKey: key,
    );
  }
}

class SecureSessionStore implements SessionStore {
  SecureSessionStore(this.client, [FlutterSecureStorage? storage]) : _s = storage ?? const FlutterSecureStorage();
  final String client;
  final FlutterSecureStorage _s;
  String _k(String key) => 'cloud.$client.$key';
  /// Android can restore this store from a backup or after reinstalling with
  /// another signing key; its encryption key is then gone and every read
  /// throws. Before, that surfaced as "Sunucuya ulaşılamadı" on every sign-in
  /// (owner 2026-12-20). An unreadable store is wiped: the phone signs in
  /// again with username + PIN, like a new install.
  @override
  Future<String?> read(String key) async {
    try {
      return await _s.read(key: _k(key));
    } catch (_) {
      await _wipe();
      return null;
    }
  }

  @override
  Future<void> write(String key, String? value) async {
    try {
      value == null ? await _s.delete(key: _k(key)) : await _s.write(key: _k(key), value: value);
    } catch (_) {
      await _wipe();
      if (value != null) await _s.write(key: _k(key), value: value);
    }
  }

  Future<void> _wipe() async {
    try {
      await _s.deleteAll();
    } catch (_) {}
  }
}

String _uuid() => newCloudRequestId();

/// The server answered, but not with the data.
class CloudHttpException extends FormatException {
  const CloudHttpException(this.status, super.message);
  final int status;
}

enum AutoUnlock { ok, offline, refused, none }

class CloudLink {
  CloudLink({required this.config, required this.client, SessionStore? store, http.Client? http, this.copies})
      : _http = http ?? _newClient(),
        session = CloudSession(
          base: config.base, client: client, newDeviceId: _uuid,
          store: store ?? SecureSessionStore(client), http: http),
        _storeRef = store ?? SecureSessionStore(client);

  static http.Client _newClient() => http.Client();
  final CloudConfig config;
  final String client; // 'personel' | 'yonetici'
  final CloudSession session;
  final http.Client _http;
  final SessionStore _storeRef;
  CloudSessionInfo? info;

  // ---- Without internet (owner 2026-12-26), see offline.dart ----

  /// The last answers, kept on the phone. Null in a browser: nothing changes.
  final OfflineCopies? copies;
  /// The server cannot be reached now; copies are shown.
  final offline = ValueNotifier<bool>(false);
  /// How old the shown copy is; the oldest one of the page.
  final copyAt = ValueNotifier<DateTime?>(null);
  final outbox = Outbox();
  /// Changes with everything in [outbox].
  final outboxChanged = ValueNotifier<int>(0);
  /// Opened with the kept sign-in, no token from the server yet.
  bool _opened = false;
  String get _user => info?.username.toLowerCase() ?? '';

  /// Read by themselves every few seconds; they say nothing about the page.
  static const _polled = {'nohut_staff_state', 'nohut_notifications_list', 'nohut_staff_presence', 'nohut_work_writes',
    'nohut_trendyol_live_view', 'nohut_heard_reviews_view'};
  DateTime? _pageRead;
  void _shown(String fn, Json args, DateTime at) {
    final before = copyAt.value, now = DateTime.now();
    if (_polled.contains(fn) || const {'ordering_menu', 'open_accounts'}.contains(args['p_kind'])) {
      copyAt.value ??= at;
      return;
    }
    final same = _pageRead != null && now.difference(_pageRead!) < const Duration(seconds: 2);
    _pageRead = now;
    copyAt.value = same && before != null && before.isBefore(at) ? before : at;
  }

  void _reached() {
    if (copies == null) return;
    if (session.accessToken.isNotEmpty) _opened = false;
    offline.value = false;
    copyAt.value = null;
    unawaited(sendWaiting());
    unawaited(_watchSent());
  }

  void _lost() { if (copies != null) offline.value = true; }

  /// Opens the app with the copies on this phone. [pin]: what the person
  /// typed; it must be the kept one, five wrong ones need the server.
  Future<bool> openOffline([String? pin]) async {
    if (copies == null || info == null) return false;
    if (pin != null) {
      final tries = int.tryParse(await _storeRef.read(_triesKey) ?? '') ?? 0;
      if (tries >= 5) return false;
      if (pin.trim() != await _storeRef.read(_pinKey)) {
        await _storeRef.write(_triesKey, '${tries + 1}');
        throw FormatException(authMessage('invalid_pin'));
      }
    } else if ((await _storeRef.read(_pinKey) ?? '').isEmpty) {
      return false;
    }
    if (await copies!.read(_user, 'nohut_staff_state', const {}) == null) return false;
    await _storeRef.write(_triesKey, null);
    _opened = true;
    _lost();
    return true;
  }
  static const _triesKey = 'offline_tries';

  Future<bool>? _asking;
  DateTime? _asked;
  /// One short question to the server: is it there again?
  Future<bool> reach() => _asking ??= () async {
    _asked = DateTime.now();
    try {
      if (session.accessToken.isEmpty) return await autoUnlock() == AutoUnlock.ok;
      await _ask('nohut_sync_watermark', const {}, const Duration(seconds: 6));
      _reached();
      return true;
    } on CloudHttpException catch (e) {
      // The hourly token ran out meanwhile.
      return e.status < 500 && await autoUnlock() == AutoUnlock.ok;
    } catch (_) {
      return false;
    } finally {
      _asking = null;
    }
  }();
  void _reachSoon() {
    if (_asked == null || DateTime.now().difference(_asked!) >= const Duration(seconds: 8)) unawaited(reach());
  }

  Future<void> _openOutbox() async {
    if (copies == null || _outboxUser == _user) return;
    _outboxUser = _user;
    outbox.items.clear();
    try {
      final raw = await _storeRef.read('outbox.$_user');
      if (raw != null) outbox.items.addAll([for (final x in jsonDecode(raw) as List) OutItem.fromJson(Map<String, dynamic>.from(x as Map))]);
    } catch (_) {}
    outboxChanged.value++;
  }
  String? _outboxUser;

  Future<void> _saveTail = Future.value();
  Future<void> _saveOutbox() {
    final key = 'outbox.$_outboxUser', text = outbox.items.isEmpty ? null : jsonEncode([for (final x in outbox.items) x.toJson()]);
    outboxChanged.value++;
    return _saveTail = _saveTail.catchError((_) {}).then((_) => _storeRef.write(key, text));
  }

  /// Keeps what the person wrote and sends it now if it can. Returns null in
  /// the browser (the caller sends as before). `held`: it waits on the phone.
  /// A refusal is thrown with its reason.
  Future<({bool held, String? id})?> post(String kind, String action, Json payload, String id) async {
    if (copies == null || info == null) return null;
    final item = outbox.put(OutItem(id: id, kind: kind, action: action, payload: payload, at: DateTime.now().toUtc().toIso8601String()));
    await _saveOutbox();
    if (item == null) return (held: false, id: null);
    for (var n = 0; n < 2 && !offline.value && item.state == OutItem.waiting && !(n > 0 && item.tried); n++) { await sendWaiting(); }
    if (item.state == OutItem.failed) {
      outbox.items.remove(item);
      await _saveOutbox();
      throw FormatException(item.message ?? 'Kaydedilemedi.');
    }
    if (item.state == OutItem.waiting) _reachSoon();
    return (held: item.state == OutItem.waiting, id: item.id);
  }

  /// Takes a refused or not yet sent record off the phone.
  Future<void> dropOut(OutItem x) async {
    outbox.items.remove(x);
    await _saveOutbox();
  }

  Future<void>? _sending;
  /// Everything that waits, oldest first, each with its own request id.
  Future<void> sendWaiting() {
    if (copies == null || session.accessToken.isEmpty || info == null || outbox.waiting.isEmpty) return Future.value();
    return _sending ??= _sendAll().whenComplete(() => _sending = null);
  }

  Future<void> _sendAll() async {
    final user = _user;
    for (final x in outbox.waiting.toList()) {
      if (_user != user || !outbox.items.contains(x)) return;
      final before = x.tried;
      try {
        final payload = {...x.payload};
        if (x.base != null) payload['expectedUpdatedAt'] = await _versionOf(x);
        x.tried = true;
        await _saveOutbox();
        await _sendOne(x, payload);
      } on _Refused catch (e) {
        x..state = OutItem.failed..message = e.why;
      } catch (e) {
        if (isTransport(e)) {
          if (surelyNotSent(e)) x.tried = before;
          _lost();
        } else if (e is CloudCommandException && e.code == 'authorization_denied' || e is CloudHttpException && e.status < 500) {
          // Perhaps only an old token: asked again after it is renewed.
          if (++x.denied >= 5) x..state = OutItem.failed..message = 'Bu bölüm için yetkiniz yok.';
        }
        await _saveOutbox();
        return;
      }
      await _saveOutbox();
    }
  }

  Future<void> _sendOne(OutItem x, Json payload) async {
    switch (x.kind) {
      case OutItem.command:
        try {
          if (!await _commands.deliver(x.id, x.action, payload)) throw const _Refused('Kayıt bu arada değişmiş.');
        } on CloudCommandException catch (e) {
          if (e.code == 'invalid_request') throw const _Refused('Bilgileri kontrol edin.');
          rethrow;
        }
        x..state = OutItem.sent..at = DateTime.now().toUtc().toIso8601String();
      case OutItem.claim:
        final Json r;
        try {
          r = await _ask('nohut_staff_claim_save', {...payload, 'p_permission_version': info?.permissionVersion ?? 0, 'p_id': x.id});
        } on CloudHttpException catch (e) {
          if (e.status == 400) throw const _Refused('Bilgileri kontrol edin.');
          rethrow;
        }
        if (r['status'] != 'ok') {
          throw _Refused(switch (r['status']) {
            'not_linked' => 'Hesabınız bir personel kaydına bağlı değil. Yönetici’ye söyleyin.',
            'too_many' => 'Çok fazla bekleyen kayıt var. Önce eskiler sonuçlansın.',
            _ => 'Bilgileri kontrol edin.',
          });
        }
        outbox.items.remove(x);
      default:
        await _ask('nohut_staff_presence', {...payload, 'p_permission_version': info?.permissionVersion ?? 0});
        outbox.items.remove(x);
    }
  }

  /// The version the server gave the record [x] corrects.
  Future<String> _versionOf(OutItem x) async {
    final v = {'p_permission_version': info?.permissionVersion ?? 0};
    final writes = await _ask('nohut_work_writes', v);
    for (final w in (writes['items'] as List? ?? const [])) {
      if (w is Map && w['requestId'] == x.base) return '${w['issuedAt']}';
    }
    final day = DateTime.tryParse('${x.payload['date']}T00:00:00Z');
    final week = await _ask('nohut_workforce_own_week', {...v,
      if (day != null) 'p_week_start': day.subtract(Duration(days: day.weekday - 1)).toIso8601String().substring(0, 10)});
    if (week['week'] case final Map w) {
      for (final k in ['work', 'plans']) {
        for (final row in (w[k] as List? ?? const [])) {
          if (row is Map && row['id'] == x.payload['id']) return '${row['updatedAt']}';
        }
      }
    }
    throw const _Refused('Kayıt bu arada değişmiş.');
  }

  DateTime? _watched;
  /// Nohut POS answers later; a refusal must reach the person then.
  Future<void> _watchSent() async {
    final list = [for (final x in outbox.items) if (x.state == OutItem.sent) x], now = DateTime.now();
    if (list.isEmpty || session.accessToken.isEmpty || _watched != null && now.difference(_watched!) < const Duration(seconds: 30)) return;
    _watched = now;
    for (final x in list) {
      try {
        final r = await _commands.status(x.id);
        switch (r.state) {
          case CloudCommandState.confirmed:
            outbox.items.remove(x);
          case CloudCommandState.rejected || CloudCommandState.reconciliationRequired:
            final why = r.result?['message'];
            x..state = OutItem.failed..message = why is String && why.isNotEmpty ? why : null;
          default:
            if (now.difference(DateTime.parse(x.at)).inDays < 8) continue;
            outbox.items.remove(x);
        }
        await _saveOutbox();
      } catch (_) {
        return;
      }
    }
  }

  static const _infoKey = 'info', _pinKey = 'quick_pin';

  /// Owner 2026-12-21: the APK stays signed in until Çıkış Yap. The PIN is
  /// kept in the Android Keystore (secure storage, no backup) and reopens the
  /// session by itself on restart and before the hourly token runs out.
  /// A browser asks for the PIN once per opened page (see [CloudSession.keepPage]).
  bool rememberPin = !kIsWeb;

  /// Face / fingerprint (Ayarlar). In a browser the PIN of this opened page is
  /// kept in memory only while it is switched on, for the hourly renewal.
  late QuickLock lock = QuickLock.forPlatform(_storeRef, () => _storeRef.read(_pinKey));
  String? _pagePin;

  Future<bool> quickOn() async => info != null && await lock.enabled(info!.username.toLowerCase());
  Future<bool> enableQuick(String pin) async {
    if (!await lock.enable(info!.username.toLowerCase(), pin.trim())) return false;
    await _keepPin(pin);
    return true;
  }

  Future<void> disableQuick() async {
    _pagePin = null;
    await lock.disable(info!.username.toLowerCase());
  }

  /// Checks [pin] against the server without changing anything.
  Future<void> checkPin(String pin) => _apply(session.unlock(pin), pin);

  /// New PIN / username. Returns false when the face / fingerprint could not
  /// follow the change and was switched off.
  Future<bool> changeLogin(String currentPin, {String? pin, String? username}) async {
    final old = info!.username.toLowerCase(), quick = await quickOn(), unsent = outbox.items.toList();
    await _apply(session.account(currentPin, pin: pin, username: username), pin ?? currentPin);
    if (_user != old && unsent.isNotEmpty) {
      outbox.items.addAll(unsent);
      await _saveOutbox();
      await _storeRef.write('outbox.$old', null);
    }
    if (!quick) return true;
    return lock.follow(old, info!.username.toLowerCase(), (pin ?? currentPin).trim());
  }

  Future<void> _keepPin(String pin) async {
    if (!rememberPin && await quickOn()) _pagePin = pin.trim();
    if (rememberPin) await _storeRef.write(_pinKey, pin.trim());
  }

  /// Reopens the session with the kept PIN, without a screen.
  /// [AutoUnlock.offline] keeps the PIN for the next try; a refused PIN is
  /// forgotten so the person types it once.
  Future<AutoUnlock> autoUnlock() => _unlocking ??= () async {
    try {
      final r = await _autoUnlock();
      if (r == AutoUnlock.ok) _reached();
      if (r == AutoUnlock.offline) _lost();
      if (r == AutoUnlock.refused) {
        // The account or the PIN changed: nothing stays readable here.
        _opened = false;
        await copies?.clear();
      }
      return r;
    } finally {
      _unlocking = null;
    }
  }();
  Future<AutoUnlock>? _unlocking;
  Future<AutoUnlock> _autoUnlock() async {
    if (info == null) return AutoUnlock.none;
    // An open browser page renews itself without the PIN.
    if (session.browserCookie && session.accessToken.isNotEmpty) {
      final out = await session.renew();
      if (out is AuthOk) { await _remember(out.session); return AutoUnlock.ok; }
      if (out is AuthRefused && out.code == 'unavailable') return AutoUnlock.offline;
    }
    final pin = rememberPin ? await _storeRef.read(_pinKey) : _pagePin;
    if (pin == null || pin.isEmpty) return AutoUnlock.none;
    try {
      await _apply(session.unlock(pin));
      return AutoUnlock.ok;
    } on FormatException catch (e) {
      if (e.message == authMessage('unavailable')) return AutoUnlock.offline;
      _pagePin = null;
      await _storeRef.write(_pinKey, null);
      return AutoUnlock.refused;
    }
  }

  bool get signedIn => info != null && (session.accessToken.isNotEmpty || _opened);

  Future<void> _remember(CloudSessionInfo i) async {
    info = i;
    await _storeRef.write(_infoKey, jsonEncode({
      'username': i.username, 'role': i.role, 'is_owner': i.isOwner, 'has_pin': i.hasPin,
      'grants': i.grants, 'employee_id': i.employeeId, 'permission_version': i.permissionVersion}));
    await _openOutbox();
  }

  /// Restores a remembered cloud session after an app restart: the refresh
  /// cookie stays in secure storage; a new access token needs the PIN unlock.
  Future<void> restore() async {
    final raw = await _storeRef.read(_infoKey);
    if (raw == null) return;
    try {
      info = CloudSessionInfo.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
      session.deviceUser = info!.username.toLowerCase();
      await _openOutbox();
      final card = await _storeRef.read(_cardKey);
      if (card != null) await rememberCard(jsonDecode(card));
    } catch (_) {
      info = null;
    }
  }

  /// Name and photo for the PIN screen, remembered on this phone.
  String shownName = '';
  String? photo;
  static const _cardKey = 'card';
  /// Changes with the name or photo, so every header draws the new one.
  final card = ValueNotifier<int>(0);
  Future<void> rememberCard(Object? mine) async {
    if (mine is! Map) return;
    shownName = '${mine['name'] ?? ''}'.trim();
    photo = mine['photoUrl'] as String?;
    card.value++;
    await _storeRef.write(_cardKey, jsonEncode({'name': shownName, 'photoUrl': photo}));
  }

  Future<void> loadCard() async {
    try {
      final r = await read('nohut_staff_profile_view', const {});
      if (r['status'] == 'ok') await rememberCard(r['mine']);
    } catch (_) {/* only decoration */}
  }

  bool get needsUnlock => info != null && session.accessToken.isEmpty;

  Future<void> login(String username, String pin) => _apply(session.login(username, pin), pin);

  /// One-app sign-in. Returns false while the POS / a Yönetici phone has not
  /// approved this new username yet (poll [joinStatus]).
  Future<bool> join(String username, String pin) {
    deviceApproval = false;
    codeRequired = false;
    return _joined(() => session.join(username, pin), pin);
  }
  Future<bool> joinStatus(String username, String pin, {String? code}) =>
      _joined(() => session.joinStatus(username, pin, device: deviceApproval, code: code), pin);

  /// Last pending answer: a Yönetici / owner new-device approval (no session
  /// yet), and whether the POS approved and its code is needed now.
  bool deviceApproval = false, codeRequired = false;

  Future<bool> _joined(Future<AuthOutcome> Function() call, String pin) async {
    var out = await call();
    if (out is AuthRefused && out.code == 'device_in_use') {
      await session.resetDevice();
      out = await call();
    }
    switch (out) {
      case AuthOk(:final session):
        await _remember(session);
        await _keepPin(pin);
        return true;
      case AuthPending(:final device, codeRequired: final needCode):
        deviceApproval = deviceApproval || device;
        codeRequired = needCode;
        return false;
      case AuthRefused(:final code):
        throw FormatException(authMessage(code));
    }
  }

  /// First-sign-in requests waiting for approval (owner / Yönetici phones).
  Future<List<Json>> linkRequests() async {
    final r = await _rpc('nohut_link_requests', {});
    if (r['status'] == 'forbidden') throw const FormatException('Cihaz onayı için yetkiniz yok.');
    if (r['status'] != 'ok' || r['requests'] is! List) throw const FormatException('Bulut verisi alınamadı.');
    return [for (final x in r['requests'] as List) if (x is Map) Map<String, dynamic>.from(x)];
  }

  /// A Yönetici's new phone also returns the one-time code to read out.
  Future<({String status, String? code})> decideLink(String requestId, {required bool approve, String? role}) async {
    final r = await _rpc('nohut_decide_link', {'p_request_id': requestId, 'p_approve': approve, 'p_role': role});
    final code = r['code'];
    return (status: '${r['status']}', code: code is String && RegExp(r'^[0-9]{6}$').hasMatch(code) ? code : null);
  }
  Future<void> ownerLogin(String username, String password, String code, String pin) =>
      _apply(session.ownerLogin(username, password, code, pin), pin);
  Future<void> activate(String username, String code, String pin) => _apply(session.activate(username, code, pin), pin);
  Future<void> unlock(String pin) => _apply(session.unlock(pin), pin);

  Future<void> _apply(Future<AuthOutcome> call, [String? pin]) async {
    final out = await call;
    switch (out) {
      case AuthOk(:final session):
        await _remember(session);
        if (pin != null) await _keepPin(pin);
      case AuthPending():
        throw const FormatException('Giriş onay bekliyor.');
      case AuthRefused(:final code):
        throw FormatException(authMessage(code));
    }
  }

  Future<void> logout() async {
    if (info != null) await disableQuick();
    await _storeRef.write(_pinKey, null);
    await session.logout();
    // The copies go; what was not sent yet waits for the same person.
    _opened = false;
    offline.value = false;
    copyAt.value = null;
    await copies?.clear();
    info = null;
    outbox.items.clear();
    _outboxUser = null;
    outboxChanged.value++;
    shownName = '';
    photo = null;
    card.value++;
    await _storeRef.write(_cardKey, null);
    presence.value = null;
    _posLists.clear();
    _posReported.clear();
    _posListAt.clear();
    _bestSellers = const [];
    _liveOrders = const [];
    _liveRev = null;
    _liveAsked = null;
    _liveCall = null;
    await _storeRef.write(_infoKey, null);
  }

  /// People to tap before signing in: the last known list at once, then the
  /// server's. Without a connection the username can still be typed.
  Stream<List<SignInPerson>> signInPeople() async* {
    const key = 'sign_in_people';
    try {
      final kept = await _storeRef.read(key);
      if (kept != null) yield SignInPerson.list(jsonDecode(kept));
    } catch (_) {/* only a shortcut */}
    try {
      final res = await _http.post(config.supabase.replace(path: '/rest/v1/rpc/nohut_sign_in_people'),
        headers: {'apikey': config.publishableKey, 'Content-Type': 'application/json'},
        body: jsonEncode({'p_client': client})).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return;
      final people = (jsonDecode(utf8.decode(res.bodyBytes)) as Map)['people'];
      final all = SignInPerson.list(people);
      yield all;
      await _storeRef.write(key, jsonEncode(people));
    } catch (_) {/* type the username */}
  }

  Future<Json> _rpc(String fn, Json args) async {
    if (!signedIn) throw const FormatException('Giriş gerekli. Kullanıcı adınızla giriş yapın.');
    final kept = copies != null && OfflineCopies.keeps(fn, args);
    Future<Json?> copy() async {
      final c = kept ? await copies!.read(_user, fn, args) : null;
      if (c == null) return null;
      _shown(fn, args, c.$2);
      // The days of a copy are those of its time; today is today.
      return {...c.$1, if (c.$1['today'] is String) 'today': istanbulToday()};
    }
    if (copies != null && offline.value) {
      _reachSoon();
      if (await copy() case final c?) return c;
      if (session.accessToken.isEmpty) throw const FormatException(noInternet);
    }
    try {
      final r = await _ask(fn, args);
      _reached();
      return r;
    } catch (e) {
      if (copies == null || !isTransport(e) && !(e is CloudHttpException && e.status >= 500)) rethrow;
      _lost();
      if (await copy() case final c?) return c;
      rethrow;
    }
  }

  Future<Json> _ask(String fn, Json args, [Duration wait = const Duration(seconds: 15)]) async {
    final user = _user;
    final device = await session.deviceId();
    final res = await _http.post(
      config.supabase.replace(path: '/rest/v1/rpc/$fn'),
      headers: {'apikey': config.publishableKey, 'Authorization': 'Bearer ${session.accessToken}', 'Content-Type': 'application/json'},
      body: jsonEncode({'p_device_id': device, 'p_client': client, ...args}),
    ).timeout(wait);
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw CloudHttpException(res.statusCode, 'Giriş gerekli. Kullanıcı adınızla giriş yapın.');
    }
    if (res.statusCode != 200) throw CloudHttpException(res.statusCode, 'Bulut verisi alınamadı.');
    final text = utf8.decode(res.bodyBytes), data = jsonDecode(text);
    if (data is! Map) throw const FormatException('Geçersiz sunucu yanıtı');
    // "Nothing new" of the Trendyol list is not a list.
    if (copies != null && user == _user && user.isNotEmpty && OfflineCopies.keeps(fn, args) &&
        !(fn == 'nohut_trendyol_live_view' && data['orders'] is! List && data['reviews'] is! List)) {
      unawaited(copies!.save(user, fn, args, text));
    }
    return Map<String, dynamic>.from(data);
  }

  /// Same shape as the LAN bootstrap: {revision, state}.
  Future<Json> staffBootstrap() async {
    final results = await Future.wait([_rpc('nohut_staff_state', {}), liveTrendyolOrders(),
      _posList('ordering_menu', 'products', const Duration(minutes: 1)),
      _posList('open_accounts', 'accounts', const Duration(seconds: 8))]);
    final data = results[0] as Json;
    if (data['status'] != 'ok') throw const FormatException('Bulut verisi alınamadı.');
    final s = data['state'] is Map ? Map<String, dynamic>.from(data['state'] as Map) : <String, dynamic>{};
    for (final k in ['employees', 'localMenu', 'orders', 'staffNotices', 'onlineOrders']) {
      s[k] = s[k] is List ? s[k] : <dynamic>[];
    }
    List<Json> maps(Object? v) => [if (v is List) for (final x in v) if (x is Map) Map<String, dynamic>.from(x)];
    s['trendyolGoOrders'] = results[1];
    s['openAccounts'] = results[3];
    s['openAccountsReported'] = _posReported.contains('open_accounts');
    // Campaigns, internal products and Ek Lavaş (the cloud menu has only the
    // catalogue; owner 2026-12-22 "kampanyalar not shown").
    final known = {for (final p in s['localMenu'] as List) if (p is Map) p['id']}, now = DateTime.now().toUtc();
    s['localMenu'] = bestSellersFirst([
      for (final p in s['localMenu'] as List) if (p is Map && _onSale(p)) Map<String, dynamic>.from(p),
      for (final p in results[2] as List<Json>) if (!known.contains(p['id']) && _validNow(p, now) && _onSale(p)) p], _bestSellers);
    // What is in each dish: from Nohut POS, the cloud menu has names only.
    for (final p in s['localMenu'] as List) {
      final text = _descriptions['${p['id']}'];
      if (p['description'] == null && text is String) p['description'] = text;
    }
    // Before _orderSeen: the next payment of the same bill counts on the ones
    // that wait, and Nohut POS runs them in this order.
    s['orders'] = overlayWaiting(maps(s['orders']), maps(s['waitingOrders']), products: maps(s['localMenu']));
    _orderSeen
      ..clear()
      ..addAll({
        for (final raw in s['orders'] as List)
          if (raw is Map && raw['id'] is int && raw['totalCents'] is int && raw['paidCents'] is int && raw['dueCents'] is int)
            raw['id'] as int: {
              'totalCents': raw['totalCents'], 'paidCents': raw['paidCents'], 'dueCents': raw['dueCents'],
              if (raw['source'] == 'Masa' && raw['table'] is int) 'table': raw['table'],
            },
      });
    return {'revision': 0, 'state': s, 'serverId': 'cloud'};
  }

  static List<int> _ids(Object? v) => [if (v is List) for (final x in v) if (x is int) x];

  static bool _validNow(Json p, DateTime now) {
    final from = DateTime.tryParse('${p['startsAt']}'), to = DateTime.tryParse('${p['endsAt']}');
    return (from == null || !now.isBefore(from.toUtc())) && (to == null || now.isBefore(to.toUtc()));
  }

  final _posLists = <String, List<Json>>{};
  final _posReported = <String>{};
  List<int> _bestSellers = const [];
  /// "Bugün tükendi" in Nohut POS: hidden here until tomorrow.
  Set<int> _soldOut = const {};
  bool _onSale(Map p) => !_soldOut.contains(p['id']) &&
      !(p['components'] is List && (p['components'] as List).any((c) => c is Map && _soldOut.contains(c['productId'])));
  Map _descriptions = const {};
  /// Falafel and dürüm of today, counted by Nohut POS (owner 2026-12-24).
  final kitchen = ValueNotifier<KitchenDay?>(null);
  Future<void> loadKitchen() => _posList('ordering_menu', 'products', const Duration(minutes: 1));
  final _posListAt = <String, DateTime>{};

  /// A list Nohut POS keeps in the cloud for the phones. An older database, a
  /// missing permission or no connection only leaves the last known rows.
  Future<List<Json>> _posList(String kind, String field, Duration every) async {
    final at = _posListAt[kind];
    if (at == null || DateTime.now().difference(at) >= every) {
      _posListAt[kind] = DateTime.now();
      try {
        final r = await read('nohut_owner_projection_view', {'p_kind': kind});
        final list = r['payload'] is Map ? (r['payload'] as Map)[field] : null;
        if (kind == 'ordering_menu' && r['payload'] is Map) {
          kitchen.value = KitchenDay.parse((r['payload'] as Map)['kitchen']);
          _bestSellers = _ids((r['payload'] as Map)['popular']);
          _soldOut = _ids((r['payload'] as Map)['soldOut']).toSet();
          if ((r['payload'] as Map)['descriptions'] case final Map d) _descriptions = d;
        }
        r['status'] == 'ok' ? _posReported.add(kind) : _posReported.remove(kind);
        _posLists[kind] = [if (r['status'] == 'ok' && list is List) for (final x in list) if (x is Map) Map<String, dynamic>.from(x)];
      } catch (_) {}
    }
    return _posLists[kind] ?? const [];
  }

  /// Read RPCs that check a permission version (payroll, sales, performance).
  Future<Json> read(String fn, Json args) async {
    final v = info?.permissionVersion ?? 0;
    Json r;
    try {
      r = await _rpc(fn, {'p_permission_version': v, ...args});
    } catch (_) {
      if (fn != 'nohut_work_writes' || !offline.value) rethrow;
      r = {'status': 'ok', 'items': const []};
    }
    if (outbox.items.isEmpty) return r;
    // What still waits on this phone belongs to the page too.
    if (fn == 'nohut_staff_money_view') return outbox.money(r);
    if (fn == 'nohut_work_writes') {
      final items = r['items'] is List ? r['items'] as List : const [];
      return {...r, 'items': [...items, ...outbox.workWrites({for (final x in items) if (x is Map) '${x['requestId']}'}, DateTime.now())]};
    }
    return r;
  }

  /// The newest day before [day] whose Genel Bakış is on this phone.
  Future<String?> keptOverviewDay(String day) async {
    for (var n = 0; n < 14; n++) {
      final d = DateTime.parse('${day}T00:00:00Z').subtract(Duration(days: n)).toIso8601String().substring(0, 10);
      if (await copies?.read(_user, 'nohut_owner_overview', {'p_day': d}) != null) return d;
    }
    return null;
  }

  /// Varım (owner 2026-12-21): `always` = management, alerted all the time;
  /// `on` = this person is alerted now. Null until the server answered.
  final presence = ValueNotifier<({bool always, bool on})?>(null);

  /// Reads Varım, or sets it when [on] is given.
  Future<void> syncPresence([bool? on]) async {
    if (on != null && copies != null && (offline.value || outbox.waitingCount > 0)) {
      await post(OutItem.presence, 'presence', {'p_on': on}, _uuid());
      presence.value = (always: presence.value?.always ?? false, on: on);
      return;
    }
    final r = await read('nohut_staff_presence', {'p_on': on});
    if (r['status'] != 'ok') throw const FormatException('Varım kaydedilemedi.');
    // Switched without internet: the switch stays as the person left it.
    final mine = on == null ? outbox.waiting.where((x) => x.kind == OutItem.presence).lastOrNull : null;
    presence.value = (always: r['always'] == true, on: mine == null ? r['on'] == true : mine.payload['p_on'] == true);
  }

  /// The language of this person's notifications; [lang] saves it.
  Future<String?> appLanguage([String? lang]) async =>
      (await read('nohut_app_language', {'p_lang': lang}))['lang'] as String?;

  Future<String> pushKey() async {
    final key = (await read('nohut_app_push_key', {}))['key'];
    if (key is! String || key.isEmpty) throw const FormatException('Bildirim anahtarı alınamadı.');
    return key;
  }

  /// Links this browser to the signed-in session (ends with Çıkış Yap).
  Future<void> savePush(String subscription) async {
    final s = (jsonDecode(subscription) as Map).cast<String, dynamic>();
    final keys = s['keys'] is Map ? s['keys'] as Map : const {};
    await read('nohut_app_push_subscribe',
        {'p_endpoint': s['endpoint'], 'p_p256dh': keys['p256dh'], 'p_auth': keys['auth']});
  }

  /// Change markers only (no business data); drives the live reconciler.
  Future<Map<String, String>> watermark() async {
    final data = await _rpc('nohut_sync_watermark', {});
    if (data['status'] != 'ok' || data['marks'] is! Map) throw const FormatException('Bulut verisi alınamadı.');
    return {for (final e in (data['marks'] as Map).entries) if (e.value is String) '${e.key}': e.value as String};
  }

  List<Json> _liveOrders = const [];
  int? _liveRev;
  DateTime? _liveAsked;
  Future<List<Json>>? _liveCall;

  /// Trendyol GO orders read by the server straight from its API, so they come
  /// while the POS is closed. Empty when the server's copy is older than 3
  /// minutes: then the POS's own rows are the best there is.
  Future<List<Json>> liveTrendyolOrders() {
    final asked = _liveAsked;
    if (asked != null && DateTime.now().difference(asked) < const Duration(seconds: 15)) {
      return _liveCall ?? Future.value(_liveOrders);
    }
    _liveAsked = DateTime.now();
    return _liveCall = () async {
      try {
        final r = await read('nohut_trendyol_live_view', {'p_part': 'orders', 'p_rev': _liveRev});
        if (r['status'] != 'ok' || r['fresh'] != true) {
          _liveRev = null;
          _liveOrders = const [];
        } else {
          _liveRev = r['rev'] is int ? r['rev'] as int : null;
          if (r['orders'] is List) {
            _liveOrders = [for (final o in r['orders'] as List) if (o is Map) Map<String, dynamic>.from(o)];
          }
        }
      } catch (_) {
        // Offline or an older server: never breaks the order screen.
      }
      return _liveOrders;
    }();
  }

  Future<Json?> liveTrendyolReviews() async {
    try {
      final r = await read('nohut_trendyol_live_view', {'p_part': 'reviews'});
      return r['status'] == 'ok' && r['reviews'] is List ? r : null;
    } catch (_) {
      return null;
    }
  }

  /// Yemeksepeti / Migros reviews the restaurant phone heard; optional, so an
  /// older server still works.
  Future<List<Json>> heardReviews() async {
    try {
      final r = await read('nohut_heard_reviews_view', {});
      return [if (r['status'] == 'ok' && r['reviews'] is List)
        for (final v in r['reviews'] as List) if (v is Map) Map<String, dynamic>.from(v)];
    } catch (_) {
      return const [];
    }
  }

  /// Hands one over. True: the server has it, or never wants it.
  Future<bool> reviewHeard(Json args) async {
    final r = await read('nohut_review_heard', args);
    return const {'ok', 'invalid'}.contains(r['status']);
  }

  Future<Json?> ownerOverview(String? day) async {
    final results = await Future.wait([
      _rpc('nohut_owner_overview', {'p_day': day}),
      // Bu Ay + Açık Hesaplar cards; optional so an older database still works.
      _rpc('nohut_owner_overview_totals', {'p_day': day}).then<Json?>((v) => v, onError: (_) => null),
      liveTrendyolOrders().then<Json?>((v) => {'orders': v}),
    ]);
    final data = results[0]!;
    if (data['status'] != 'ok' || data['overview'] is! Map) return null;
    final overview = Map<String, dynamic>.from(data['overview'] as Map);
    final totals = results[1];
    if (totals != null && totals['status'] == 'ok' && totals['totals'] is Map) {
      overview['totals'] = Map<String, dynamic>.from(totals['totals'] as Map);
    }
    final live = results[2]!['orders'] as List<Json>;
    if (live.isNotEmpty) {
      final d = '${overview['day']}';
      List<Json> pos(String key) => [
        if (overview[key] is List) for (final o in overview[key] as List) if (o is Map) Map<String, dynamic>.from(o)];
      overview['orders'] = mergeLiveOrders(pos('orders'), live, d);
      overview['online'] = mergeLiveOrders(pos('online'), live, d, keepCancelled: true);
    }
    return overview;
  }

  late final CloudCommandChannel _commands = CloudCommandChannel(
    url: config.supabase, publishableKey: config.publishableKey,
    authorityAvailable: () => true, client: _http,
    session: () async {
      final i = info;
      if (i == null || session.accessToken.isEmpty) return null;
      return CloudCommandSession(accessToken: session.accessToken, deviceId: await session.deviceId(),
          client: client, permissionVersion: i.permissionVersion ?? 0);
    });

  /// Each open order as the last cloud snapshot showed it. Sent with an
  /// action on that order so the POS runs it only if nothing changed since.
  final _orderSeen = <int, Json>{};
  static const _orderActions = {'record_payment', 'split_bill', 'move_order', 'close_order',
    'mark_delivered', 'edit_order_line', 'print_payment_receipt'};

  final _requestIds = <String, String>{};
  /// One stable UUID per screen-level request id, so a retry after a lost
  /// reply is the same cloud command and Windows records it once.
  String requestIdFor(String key) => _requestIds.putIfAbsent(key, _uuid);

  /// Queues a command for Windows. Never means "done": the POS confirms later.
  Future<Json> enqueue(String action, Json payload) async {
    // Never "sent" while nothing can be sent.
    if (offline.value && !await reach()) throw const FormatException(noInternet);
    final requestId = '${payload['requestId'] ?? _uuid()}';
    final body = {...payload}..remove('requestId')..remove('staffId');
    if (action == 'create_order' || action == 'add_order_items') {
      // A phone number stays on the POS (the server rejects it).
      if (body['customer'] is Map) {
        final given = body['customer'] as Map;
        body['customer'] = {
          for (final k in ['time', 'name'])
            if (given[k] is String && (given[k] as String).trim().isNotEmpty) k: (given[k] as String).trim(),
          if (given['accountOrderId'] is int) 'accountOrderId': given['accountOrderId'],
        };
      }
    }
    if (_orderActions.contains(action) && body['orderId'] is int) {
      final seen = _orderSeen[body['orderId']];
      // A screen that changes several lines says itself what it saw.
      if (seen != null) body['expectedOrder'] ??= {...seen};
    }
    final r = await _commands.enqueue(requestId, action, body);
    if (r.state == CloudCommandState.rejected) {
      throw const FormatException('İşlem reddedildi. Ekranı yenileyip tekrar deneyin.');
    }
    return {'ok': true, 'pending': true, 'orderNumber': 'Bekliyor', 'requestId': requestId};
  }

  /// Keep the original UUID while waiting. A network error is not rejection.
  Duration pollEvery = const Duration(seconds: 2);
  Future<Json> confirmOrder(String id) async {
    // Windows polls the queue every 5 s; wait up to ~20 s before telling the
    // user it is still pending (the cart and the request id are kept).
    for (var attempt = 0; attempt < 10; attempt++) {
      CloudCommandResult? result;
      try { result = await _commands.status(id); } catch (_) {}
      if (result?.state == CloudCommandState.confirmed) {
        return {...?result!.result, 'pending': false};
      }
      if (result?.state == CloudCommandState.rejected) {
        final why = result!.result?['message'];
        throw FormatException(why is String && why.isNotEmpty ? why : 'Nohut POS siparişi kabul etmedi. Sepeti kontrol edin.');
      }
      if (result?.state == CloudCommandState.reconciliationRequired) break;
      if (attempt < 9) await Future<void>.delayed(pollEvery);
    }
    throw const CloudCommandException('order_pending');
  }

  /// Waits up to ~20 s for the POS to answer a queued command.
  /// Returns ('confirmed'|'rejected'|'pending', message).
  Future<(String, String?)> waitCommand(String id, {int attempts = 10}) async {
    for (var attempt = 0; attempt < attempts; attempt++) {
      CloudCommandResult? result;
      try { result = await _commands.status(id); } catch (_) {}
      if (result?.state == CloudCommandState.confirmed) return ('confirmed', null);
      if (result?.state == CloudCommandState.rejected) {
        final why = result!.result?['message'];
        return ('rejected', why is String && why.isNotEmpty ? why : null);
      }
      if (result?.state == CloudCommandState.reconciliationRequired) break;
      if (attempt < attempts - 1) await Future<void>.delayed(pollEvery);
    }
    return ('pending', null);
  }

  void close() { _http.close(); }
}

/// The server will never take it as it is.
class _Refused implements Exception {
  const _Refused(this.why);
  final String why;
}

