/// Individual local accounts for the Windows POS and its LAN apps
/// (spec §23.3, §23.4; tasks A3/A4/L1).
///
/// The Windows POS is the authority. Accounts, trusted devices and sessions
/// live in dedicated SQLite tables of the POS database — never in the synced
/// state JSON — so they travel with an encrypted backup but are never
/// projected to the cloud.
///
/// * Passwords and PINs: PBKDF2-HMAC-SHA256, per-record salt, never stored
///   or logged in clear.
/// * Sessions: opaque 256-bit tokens returned once; only SHA-256 stored.
///   Bounded lifetime (default 30 days) so local apps work offline without
///   any cloud refresh token. After [idleLock] without activity a session is
///   `locked` and needs the device PIN (or the password).
/// * Authorization: the shared catalogue (docs/contracts/v1/permissions.json)
///   with per-user grants; owner holds everything; Windows-only operations
///   (sync.*, backup.*) are refused for LAN clients, owner included.
/// * Owner MFA: TOTP (RFC 6238). Sensitive administration from a LAN client
///   needs a session whose MFA was verified within [mfaWindow].
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:sqlite3/sqlite3.dart';

import 'permission_catalogue.g.dart';
import 'permission_roles.g.dart';
import 'pos_logic.dart';
import 'test_build.dart';

const localAuthClients = {'windows', 'personel', 'yonetici'};
const localAuthRoles = ['Personel', 'Müdür', 'Muhasebe', 'Yönetici'];

class LocalAuthException implements Exception {
  const LocalAuthException(this.code, [this.message = '']);
  final String code, message;
  @override
  String toString() => 'LocalAuthException($code)';
}

/// Result of checking a session token.
class AuthContext {
  const AuthContext({
    required this.status,
    this.userId, this.username, this.role, this.employeeId,
    this.isOwner = false, this.deviceId, this.client,
    this.grants = const {}, this.permissionVersion = 0, this.mfa = false,
  });
  /// ok | locked | expired | revoked | inactive | unknown | client_mismatch
  final String status;
  final String? userId, username, role, deviceId, client;
  final int? employeeId;
  final bool isOwner, mfa;
  final Set<String> grants;
  final int permissionVersion;
  bool get ok => status == 'ok';
  Json toJson() => {
    'status': status,
    if (ok) ...{
      'username': username, 'role': role, 'employeeId': employeeId,
      'isOwner': isOwner, 'client': client, 'mfa': mfa,
      'permissionVersion': permissionVersion,
      'grants': [
        for (final g in grants.toList()..sort())
          if (client != null && (permissionCatalogue[g]?.clients.contains(client) ?? false)) g,
      ],
    },
  };
}

class LoginResult {
  const LoginResult(this.token, this.context);
  final String token;
  final AuthContext context;
}

class LocalAuth {
  LocalAuth(this.db, {
    DateTime Function()? clock,
    this.iterations = 120000,
    this.sessionLifetime = const Duration(days: 30),
    this.idleLock = const Duration(minutes: 30),
    this.mfaWindow = const Duration(hours: 12),
    Random? random,
  }) : _clock = clock ?? DateTime.now, _random = random ?? Random.secure() {
    createTables(db);
    _upgradeMenuParity();
  }

  /// Owner decision 2026-11-27 (relay 7226936601): Personel, Müdür and
  /// Yönetici hold every `menu.*` operation by default, publishing included.
  /// Runs once per database; a grant the owner removes afterwards stays removed.
  /// Only `menu.*` changes, never finance, employee, system or backup grants.
  void _upgradeMenuParity() {
    const key = 'upgrade.menu_parity_2026_11_27';
    if (db.select('SELECT 1 FROM auth_settings WHERE key=?', [key]).isNotEmpty) return;
    for (final u in db.select('SELECT user_id, role, grants FROM auth_users WHERE active=1 AND is_owner=0')) {
      final role = u['role'] as String;
      final grants = (jsonDecode(u['grants'] as String) as List).cast<String>().toSet();
      final missing = [for (final op in defaultGrants(role)) if (op.startsWith('menu.') && !grants.contains(op)) op]..sort();
      if (missing.isEmpty) continue;
      grants.addAll(missing);
      db.execute('UPDATE auth_users SET grants=? WHERE user_id=?', [jsonEncode(grants.toList()..sort()), u['user_id']]);
      _bump(u['user_id'] as String);
      _audit('grant.add', target: u['user_id'] as String, detail: {'operations': missing, 'reason': 'menu_parity'});
    }
    db.execute('INSERT INTO auth_settings(key,value) VALUES(?,?)', [key, _now()]);
  }

  final Database db;
  final DateTime Function() _clock;
  final Random _random;
  final int iterations;
  final Duration sessionLifetime, mfaWindow;
  /// Owner-configurable (default 30 minutes).
  Duration idleLock;

  static void createTables(Database db) {
    db.execute('''CREATE TABLE IF NOT EXISTS auth_users(
      user_id TEXT PRIMARY KEY,
      username TEXT NOT NULL UNIQUE COLLATE NOCASE,
      employee_id INTEGER,
      role TEXT NOT NULL,
      is_owner INTEGER NOT NULL DEFAULT 0,
      active INTEGER NOT NULL DEFAULT 1,
      password_hash TEXT NOT NULL,
      grants TEXT NOT NULL DEFAULT '[]',
      permission_version INTEGER NOT NULL DEFAULT 1,
      failed_logins INTEGER NOT NULL DEFAULT 0,
      locked_until TEXT,
      totp_secret TEXT,
      totp_last_step INTEGER,
      created_at TEXT NOT NULL,
      last_login_at TEXT)''');
    db.execute('''CREATE TABLE IF NOT EXISTS auth_devices(
      device_id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL REFERENCES auth_users(user_id),
      client TEXT NOT NULL,
      label TEXT NOT NULL DEFAULT '',
      enrolled_at TEXT NOT NULL,
      last_seen_at TEXT,
      revoked_at TEXT,
      pin_hash TEXT,
      pin_failed INTEGER NOT NULL DEFAULT 0)''');
    db.execute('''CREATE TABLE IF NOT EXISTS auth_sessions(
      token_sha256 TEXT PRIMARY KEY,
      user_id TEXT NOT NULL REFERENCES auth_users(user_id),
      device_id TEXT NOT NULL REFERENCES auth_devices(device_id),
      created_at TEXT NOT NULL,
      last_seen_at TEXT NOT NULL,
      expires_at TEXT NOT NULL,
      mfa_at TEXT,
      revoked_at TEXT)''');
    db.execute('''CREATE TABLE IF NOT EXISTS auth_audit(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      at TEXT NOT NULL,
      actor TEXT,
      action TEXT NOT NULL,
      target TEXT,
      detail TEXT NOT NULL DEFAULT '{}')''');
    db.execute('''CREATE TABLE IF NOT EXISTS auth_activations(
      user_id TEXT PRIMARY KEY REFERENCES auth_users(user_id),
      code_hash TEXT NOT NULL,
      created_at TEXT NOT NULL,
      expires_at TEXT NOT NULL,
      failed INTEGER NOT NULL DEFAULT 0)''');
    db.execute('''CREATE TABLE IF NOT EXISTS auth_settings(
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL)''');
  }

  // ---------------------------------------------------------------- settings
  String? setting(String key) {
    final r = db.select('SELECT value FROM auth_settings WHERE key=?', [key]);
    return r.isEmpty ? null : r.single['value'] as String;
  }

  void setSetting(String key, String value, {String? actor}) {
    db.execute('INSERT INTO auth_settings(key,value) VALUES(?,?) '
        'ON CONFLICT(key) DO UPDATE SET value=excluded.value', [key, value]);
    _audit('setting.update', actor: actor, target: key, detail: {'value': value});
  }

  /// "Bireysel giriş zorunlu": LAN apps need an individual login (username +
  /// PIN), not a name picker. An explicit owner choice always wins; until
  /// then it is on as soon as one staff account is activated (has a password
  /// or PIN of its own, not a pending code), so phones keep working while
  /// accounts are still being handed out.
  bool get lanLoginRequired {
    final chosen = setting('lan_login_required');
    if (chosen != null) return chosen == '1';
    return db.select('SELECT 1 FROM auth_users u WHERE u.active=1 AND u.is_owner=0 '
        'AND NOT EXISTS (SELECT 1 FROM auth_activations a WHERE a.user_id=u.user_id) LIMIT 1').isNotEmpty;
  }

  /// Loads the owner-configured idle lock (minutes) into [idleLock].
  void loadSettings() {
    final m = int.tryParse(setting('idle_lock_minutes') ?? '');
    if (m != null && m >= 1 && m <= 720) idleLock = Duration(minutes: m);
    _grantStaffReviews();
  }

  /// Owner 2026-12-22: Personel reads the Trendyol reviews. Given once to the
  /// accounts that already exist; taking it away later stays respected.
  void _grantStaffReviews() {
    const key = 'staff_reviews_2026_12_22';
    if (setting(key) != null) return;
    for (final u in db.select("SELECT user_id, grants FROM auth_users WHERE role='Personel'")) {
      final grants = {...(jsonDecode(u['grants'] as String) as List).cast<String>(), 'reviews.view'}.toList()..sort();
      db.execute('UPDATE auth_users SET grants=? WHERE user_id=?', [jsonEncode(grants), u['user_id']]);
    }
    setSetting(key, '1');
  }

  List<Json> audit({int limit = 200}) => [
    for (final r in db.select('SELECT * FROM auth_audit ORDER BY id DESC LIMIT ?', [limit]))
      {'at': r['at'], 'actor': r['actor'], 'action': r['action'], 'target': r['target']},
  ];

  // ---------------------------------------------------------------- crypto
  String _randomB64(int bytes) => base64UrlEncode(
      List<int>.generate(bytes, (_) => _random.nextInt(256))).replaceAll('=', '');

  static String sha256Hex(String v) => crypto.sha256.convert(utf8.encode(v)).toString();

  Future<String> _hash(String secret) async {
    final salt = Uint8List.fromList(List<int>.generate(16, (_) => _random.nextInt(256)));
    final key = await Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iterations, bits: 256)
        .deriveKeyFromPassword(password: secret, nonce: salt);
    final bytes = await key.extractBytes();
    return 'pbkdf2-sha256\$$iterations\$${base64Encode(salt)}\$${base64Encode(bytes)}';
  }

  static Future<bool> _verify(String secret, String stored) async {
    final parts = stored.split('\$');
    if (parts.length != 4 || parts[0] != 'pbkdf2-sha256') return false;
    final iter = int.tryParse(parts[1]);
    if (iter == null || iter < 1000) return false;
    final key = await Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iter, bits: 256)
        .deriveKeyFromPassword(password: secret, nonce: base64Decode(parts[2]));
    final got = await key.extractBytes();
    final want = base64Decode(parts[3]);
    if (got.length != want.length) return false;
    var diff = 0;
    for (var i = 0; i < got.length; i++) {
      diff |= got[i] ^ want[i];
    }
    return diff == 0;
  }

  String _now() => _clock().toUtc().toIso8601String();

  void _audit(String action, {String? actor, String? target, Json detail = const {}}) {
    assert(!detail.keys.any((k) => const ['password', 'pin', 'token', 'totp'].contains(k)));
    db.execute('INSERT INTO auth_audit(at,actor,action,target,detail) VALUES(?,?,?,?,?)',
        [_now(), actor, action, target, jsonEncode(detail)]);
  }

  /// The account secret is the person's 5-digit PIN (owner decision
  /// 2026-11-29: username + PIN, no password). Accounts created earlier with a
  /// longer password keep verifying; a long secret is still accepted here so
  /// those accounts and automated tests keep working, but no screen asks for one.
  static void _checkPassword(String p) {
    final isPin = RegExp(r'^[0-9]{5}$').hasMatch(p);
    if (!isPin && (p.length < 8 || p.length > 128)) {
      throw const LocalAuthException('weak_password', 'PIN 5 haneli olmalı.');
    }
  }

  /// Any 5 digits (owner 2026-12-19: simple PINs such as 12345 are allowed;
  /// the wrong-PIN lockout still applies). PINs already set with 6 digits keep
  /// verifying (hash compare) until the user changes them.
  static void _checkPin(String pin) {
    if (!RegExp(r'^[0-9]{5}$').hasMatch(pin)) {
      throw const LocalAuthException('weak_pin', 'PIN 5 haneli olmalı.');
    }
  }

  // ---------------------------------------------------------------- admin
  bool get hasUsers => db.select('SELECT 1 FROM auth_users LIMIT 1').isNotEmpty;

  static Set<String> defaultGrants(String role) => {
    for (final e in permissionRoleDefaults.entries)
      if (e.value.contains(role)) e.key,
  };

  /// Creates an account. The very first account must be the owner.
  Future<String> createUser({
    required String username,
    required String password,
    required String role,
    int? employeeId,
    bool isOwner = false,
    String? actor,
  }) async {
    final name = username.trim();
    if (!RegExp(r'^[\p{L}0-9._-]{3,32}$', unicode: true).hasMatch(name)) {
      throw const LocalAuthException('invalid_username', 'Kullanıcı adı 3–32 harf/rakam olmalı.');
    }
    if (!localAuthRoles.contains(role)) throw const LocalAuthException('invalid_role');
    if (!hasUsers && !isOwner) {
      throw const LocalAuthException('owner_first', 'İlk hesap işletme sahibi olmalı.');
    }
    if (isOwner && db.select('SELECT 1 FROM auth_users WHERE is_owner=1').isNotEmpty) {
      throw const LocalAuthException('owner_exists');
    }
    _checkPassword(password);
    if (db.select('SELECT 1 FROM auth_users WHERE username=?', [name]).isNotEmpty) {
      throw const LocalAuthException('username_taken', 'Bu kullanıcı adı kullanılıyor.');
    }
    final id = _uuid();
    final hash = await _hash(password);
    // Recheck all uniqueness predicates after the asynchronous password hash.
    db.execute('BEGIN IMMEDIATE');
    try {
      if (!hasUsers && !isOwner) throw const LocalAuthException('owner_first');
      if (isOwner && db.select('SELECT 1 FROM auth_users WHERE is_owner=1').isNotEmpty) {
        throw const LocalAuthException('owner_exists');
      }
      if (db.select('SELECT 1 FROM auth_users WHERE username=?', [name]).isNotEmpty) {
        throw const LocalAuthException('username_taken', 'Bu kullanıcı adı kullanılıyor.');
      }
      if (employeeId != null) _checkEmployeeLink(employeeId);
      db.execute('INSERT INTO auth_users(user_id,username,employee_id,role,is_owner,password_hash,grants,created_at) '
          'VALUES(?,?,?,?,?,?,?,?)',
          [id, name, employeeId, role, isOwner ? 1 : 0, hash,
            jsonEncode((defaultGrants(role).toList()..sort())), _now()]);
      _audit('user.create', actor: actor, target: id,
          detail: {'role': role, 'owner': isOwner, 'employeeId': employeeId});
      db.execute('COMMIT');
      return id;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  // The real POS stores employee profiles in the state_snapshot core.
  // Standalone LocalAuth databases (auth-only fixtures) have no POS core.
  void _checkEmployeeLink(int employeeId, {String? exceptUser}) {
    if (employeeId <= 0) throw const LocalAuthException('invalid_employee');
    if (db.select("SELECT 1 FROM sqlite_master WHERE type='table' AND name='state_snapshot'").isNotEmpty) {
      final rows = db.select('SELECT payload FROM state_snapshot WHERE id=1');
      final state = rows.length == 1 ? jsonDecode(rows.single['payload'] as String) : null;
      final employees = state is Map ? state['employees'] : null;
      final matches = employees is List
          ? employees.where((e) => e is Map && e['id'] == employeeId).toList() : [];
      if (matches.length != 1 || (matches.single as Map)['active'] == false) {
        throw const LocalAuthException('invalid_employee', 'Aktif personel kaydı doğrulanamadı.');
      }
    }
    if (db.select('SELECT 1 FROM auth_users WHERE employee_id=? AND (? IS NULL OR user_id<>?)',
        [employeeId, exceptUser, exceptUser]).isNotEmpty) {
      throw const LocalAuthException('employee_already_linked', 'Bu personel zaten bir kullanıcı hesabına bağlı.');
    }
  }

  /// Link an existing, unlinked account once. Never reassign a historical
  /// identity or replace an existing employee profile, role or credential.
  /// Called from the existing Windows-only account administration surface.
  void linkEmployee(String userId, int employeeId, {String? actor}) {
    db.execute('BEGIN IMMEDIATE');
    try {
      final u = _user(userId) ?? (throw const LocalAuthException('unknown_user'));
      if (u['active'] != 1) throw const LocalAuthException('inactive');
      _checkEmployeeLink(employeeId, exceptUser: userId);
      if (u['employee_id'] != null && u['employee_id'] != employeeId) {
        throw const LocalAuthException('employee_reassignment_refused', 'Mevcut personel bağlantısı değiştirilemez.');
      }
      if (u['employee_id'] == employeeId) {
        db.execute('COMMIT');
        return;
      }
      db.execute('UPDATE auth_users SET employee_id=? WHERE user_id=?', [employeeId, userId]);
      _bump(userId);
      revokeSessions(userId, actor: actor);
      _audit('user.employee_link', actor: actor, target: userId, detail: {'employeeId': employeeId});
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// A free login name from a person's display name ("Ayşe Yılmaz" becomes
  /// "ayse"), unique among [taken] and existing accounts. Always valid.
  String suggestUsername(String displayName, [Set<String> taken = const {}]) {
    const from = 'çğıöşüÇĞİÖŞÜâîûÂÎÛ', to = 'cgiosuCGIOSUaiuAIU';
    var first = displayName.trim().split(RegExp(r'\s+')).first;
    for (var i = 0; i < from.length; i++) {
      first = first.replaceAll(from[i], to[i]);
    }
    var base = first.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (base.length < 3) base = (base + 'personel').substring(0, base.length < 3 ? 3 + base.length : base.length);
    if (base.length > 28) base = base.substring(0, 28);
    bool used(String n) => taken.contains(n) ||
        db.select('SELECT 1 FROM auth_users WHERE username=?', [n]).isNotEmpty;
    var name = base, n = 2;
    while (used(name)) {
      name = '$base${n++}';
    }
    return name;
  }

  String _uuid() {
    final b = List<int>.generate(16, (_) => _random.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
        '${h.substring(16, 20)}-${h.substring(20)}';
  }

  Row? _user(String userId) {
    final r = db.select('SELECT * FROM auth_users WHERE user_id=?', [userId]);
    return r.isEmpty ? null : r.single;
  }

  void _bump(String userId) => db.execute(
      'UPDATE auth_users SET permission_version=permission_version+1 WHERE user_id=?', [userId]);

  void setGrant(String userId, String operation, bool granted, {String? actor}) {
    final op = permissionCatalogue[operation];
    if (op == null) throw const LocalAuthException('unknown_operation');
    if (op.sensitivity == 'ownerOnly') throw const LocalAuthException('owner_only');
    final u = _user(userId) ?? (throw const LocalAuthException('unknown_user'));
    final grants = (jsonDecode(u['grants'] as String) as List).cast<String>().toSet();
    if (granted ? !grants.add(operation) : !grants.remove(operation)) return;
    db.execute('UPDATE auth_users SET grants=? WHERE user_id=?',
        [jsonEncode(grants.toList()..sort()), userId]);
    _bump(userId);
    _audit(granted ? 'grant.add' : 'grant.remove', actor: actor, target: userId,
        detail: {'operation': operation});
  }

  void setRole(String userId, String role, {String? actor}) {
    if (!localAuthRoles.contains(role)) throw const LocalAuthException('invalid_role');
    db.execute('UPDATE auth_users SET role=?, grants=? WHERE user_id=?',
        [role, jsonEncode(defaultGrants(role).toList()..sort()), userId]);
    _bump(userId);
    _audit('user.role', actor: actor, target: userId, detail: {'role': role});
  }

  void setActive(String userId, bool active, {String? actor}) {
    final u = _user(userId) ?? (throw const LocalAuthException('unknown_user'));
    if (!active && u['is_owner'] == 1) throw const LocalAuthException('owner_cannot_be_deactivated');
    db.execute('UPDATE auth_users SET active=? WHERE user_id=?', [active ? 1 : 0, userId]);
    _bump(userId);
    if (!active) revokeSessions(userId, actor: actor);
    _audit(active ? 'user.activate' : 'user.deactivate', actor: actor, target: userId);
  }

  Future<void> resetPassword(String userId, String password, {String? actor}) async {
    _user(userId) ?? (throw const LocalAuthException('unknown_user'));
    _checkPassword(password);
    final hash = await _hash(password);
    db.execute('UPDATE auth_users SET password_hash=?, failed_logins=0, locked_until=NULL WHERE user_id=?',
        [hash, userId]);
    // A PIN set here replaces an activation code that was never used.
    db.execute('DELETE FROM auth_activations WHERE user_id=?', [userId]);
    revokeSessions(userId, actor: actor);
    _audit('user.password_reset', actor: actor, target: userId);
  }

  /// The person's own cloud PIN, already verified by [CloudPinCheck], becomes
  /// the PIN here too. Personel only; never for a Yönetici or the owner.
  Future<bool> adoptCloudPin(String username, String pin) async {
    final name = username.trim();
    final rows = db.select("SELECT user_id FROM auth_users WHERE lower(username)=lower(?) AND active=1 "
        "AND is_owner=0 AND role='Personel'", [name]);
    if (rows.length != 1 || !RegExp(r'^[0-9]{5}$').hasMatch(pin)) return false;
    final userId = rows.single['user_id'] as String;
    final hash = await _hash(pin);
    db.execute('UPDATE auth_users SET password_hash=?, failed_logins=0, locked_until=NULL WHERE user_id=?', [hash, userId]);
    db.execute('DELETE FROM auth_activations WHERE user_id=?', [userId]);
    _audit('user.cloud_pin', actor: userId, target: userId);
    return true;
  }

  void resetPin(String userId, {String? actor}) {
    db.execute('UPDATE auth_devices SET pin_hash=NULL, pin_failed=0 WHERE user_id=?', [userId]);
    _audit('user.pin_reset', actor: actor, target: userId);
  }

  void revokeSessions(String userId, {bool devicesToo = false, String? actor}) {
    final now = _now();
    db.execute('UPDATE auth_sessions SET revoked_at=? WHERE user_id=? AND revoked_at IS NULL', [now, userId]);
    if (devicesToo) {
      db.execute('UPDATE auth_devices SET revoked_at=? WHERE user_id=? AND revoked_at IS NULL', [now, userId]);
    }
    _audit('user.sessions_revoked', actor: actor, target: userId, detail: {'devices': devicesToo});
  }

  void revokeDevice(String deviceId, {String? actor}) {
    final now = _now();
    db.execute('UPDATE auth_devices SET revoked_at=? WHERE device_id=? AND revoked_at IS NULL', [now, deviceId]);
    db.execute('UPDATE auth_sessions SET revoked_at=? WHERE device_id=? AND revoked_at IS NULL', [now, deviceId]);
    _audit('device.revoke', actor: actor, target: deviceId);
  }

  /// Employee profiles linked to an owner account (payroll exclusion default).
  List<int> ownerEmployeeIds() => [
    for (final u in db.select('SELECT employee_id FROM auth_users WHERE is_owner=1 AND employee_id IS NOT NULL'))
      u['employee_id'] as int,
  ];

  List<Json> users() => [
    for (final u in db.select('SELECT * FROM auth_users ORDER BY is_owner DESC, username'))
      {
        'userId': u['user_id'], 'username': u['username'], 'role': u['role'],
        'employeeId': u['employee_id'], 'isOwner': u['is_owner'] == 1,
        'active': u['active'] == 1, 'lastLoginAt': u['last_login_at'],
        'grants': jsonDecode(u['grants'] as String),
        'mfa': u['totp_secret'] != null,
        'activation': activationOf(u['user_id'] as String),
        'devices': db.select('SELECT count(*) n FROM auth_devices WHERE user_id=? AND revoked_at IS NULL',
            [u['user_id']]).single['n'],
      },
  ];

  List<Json> devices({String? userId}) => [
    for (final d in db.select(
        'SELECT d.*, u.username FROM auth_devices d JOIN auth_users u USING(user_id) '
        '${userId == null ? '' : 'WHERE d.user_id=?'} ORDER BY d.last_seen_at DESC',
        [if (userId != null) userId]))
      {
        'deviceId': d['device_id'], 'userId': d['user_id'], 'username': d['username'],
        'client': d['client'], 'label': d['label'], 'enrolledAt': d['enrolled_at'],
        'lastSeenAt': d['last_seen_at'], 'revoked': d['revoked_at'] != null,
        'hasPin': d['pin_hash'] != null,
      },
  ];

  // ------------------------------------------------------------ activation
  /// İlk Aktivasyon (§24.2, W6 local): the owner gives a person a one-time
  /// code instead of a password. Issuing a code is also a reset: the old
  /// password stops working and open sessions end. The code is shown once
  /// and stored only as a hash.
  static const activationLifetime = Duration(hours: 72);
  static const _codeAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  static String normalizeActivationCode(String raw) =>
      raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  String _generateSixCharMixedCode() {
    for (var attempt = 0; attempt < 64; attempt++) {
      final candidate = List.generate(
        6,
        (_) => _codeAlphabet[_random.nextInt(_codeAlphabet.length)],
      ).join();
      if (RegExp(r'[A-Z]').hasMatch(candidate) && RegExp(r'[0-9]').hasMatch(candidate)) {
        return candidate;
      }
    }
    throw const LocalAuthException('activation_code_generation_failed');
  }

  Future<({String code, DateTime expiresAt})> issueActivation(String userId, {String? actor}) async {
    final u = _user(userId) ?? (throw const LocalAuthException('unknown_user'));
    if (u['is_owner'] == 1) {
      throw const LocalAuthException('owner_activation', 'İşletme sahibi hesabı Windows’ta şifreyle açılır.');
    }
    if (u['active'] != 1) throw const LocalAuthException('inactive', 'Hesap devre dışı.');
    final raw = _generateSixCharMixedCode();
    final expires = _clock().toUtc().add(activationLifetime);
    final codeHash = await _hash(raw);
    final unusable = await _hash(_randomB64(24));
    db.execute('UPDATE auth_users SET password_hash=?, failed_logins=0, locked_until=NULL WHERE user_id=?',
        [unusable, userId]);
    db.execute('INSERT OR REPLACE INTO auth_activations(user_id,code_hash,created_at,expires_at,failed) '
        'VALUES(?,?,?,?,0)', [userId, codeHash, _now(), expires.toIso8601String()]);
    revokeSessions(userId, actor: actor);
    _bump(userId);
    _audit('user.activation_issued', actor: actor, target: userId);
    return (code: raw, expiresAt: expires);
  }

  /// Pending activation for the Kullanıcılar list (never the code).
  Json? activationOf(String userId) {
    final r = db.select('SELECT expires_at, failed FROM auth_activations WHERE user_id=?', [userId]);
    if (r.isEmpty) return null;
    final expires = DateTime.parse(r.single['expires_at'] as String);
    return {'expiresAt': r.single['expires_at'],
      'expired': !_clock().toUtc().isBefore(expires) || (r.single['failed'] as int) >= 5};
  }

  /// The person's first sign-in: code + own password + this device's PIN.
  /// Five wrong codes void the code; every refusal is the same generic one.
  Future<LoginResult> activate({
    required String username,
    required String code,
    required String password,
    required String pin,
    required String deviceId,
    required String client,
    String label = '',
  }) async {
    const refused = LocalAuthException('invalid_activation',
        'Kullanıcı adı veya aktivasyon kodu hatalı ya da kodun süresi dolmuş.');
    // Everything that could make sign-in fail is checked before the code is
    // consumed (QA-25).
    _checkPassword(password);
    _checkPin(pin);
    if (!localAuthClients.contains(client)) throw const LocalAuthException('client_not_allowed');
    if (!RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(deviceId)) {
      throw const LocalAuthException('invalid_device');
    }
    final known = db.select('SELECT user_id, client, revoked_at FROM auth_devices WHERE device_id=?', [deviceId]);
    final rows = db.select('SELECT a.*, u.active FROM auth_activations a JOIN auth_users u USING(user_id) '
        'WHERE u.username=?', [username.trim()]);
    // One PBKDF2 check on every path, and one generic refusal for unknown,
    // expired, voided, inactive or wrong (QA-24).
    final a = rows.isEmpty ? null : rows.single;
    final ok = await _verify(normalizeActivationCode(code),
        a?['code_hash'] as String? ?? 'pbkdf2-sha256\$$iterations\$AAAAAAAAAAAAAAAAAAAAAA==\$AA==');
    if (a == null) throw refused;
    final userId = a['user_id'] as String;
    final usable = (a['failed'] as int) < 5 &&
        _clock().toUtc().isBefore(DateTime.parse(a['expires_at'] as String)) && a['active'] == 1;
    if (!ok || !usable) {
      if (!ok) {
        db.execute('UPDATE auth_activations SET failed=failed+1 WHERE user_id=?', [userId]);
        _audit('activation.failed', target: userId);
      }
      throw refused;
    }
    if (known.isNotEmpty && (known.single['user_id'] != userId || known.single['client'] != client)) {
      throw const LocalAuthException('device_mismatch', 'Bu cihaz başka bir hesaba bağlı.');
    }
    if (known.isNotEmpty && known.single['revoked_at'] != null) {
      throw const LocalAuthException('device_revoked', 'Bu cihazın erişimi kaldırıldı.');
    }
    final hash = await _hash(password);
    db.execute('BEGIN IMMEDIATE');
    try {
      db.execute('UPDATE auth_users SET password_hash=?, failed_logins=0, locked_until=NULL WHERE user_id=?',
          [hash, userId]);
      // The same code used twice at once: only one delete finds it.
      db.execute('DELETE FROM auth_activations WHERE user_id=? AND code_hash=?', [userId, a['code_hash']]);
      if (db.updatedRows != 1) throw refused;
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    _audit('user.activated', actor: userId, target: deviceId, detail: {'client': client});
    final r = await login(username: username, password: password, deviceId: deviceId,
        client: client, label: label);
    await setPin(r.token, client, pin);
    return r;
  }

  // ---------------------------------------------------------------- client
  /// Password login from a device; enrolls the device as trusted.
  Future<LoginResult> login({
    required String username,
    required String password,
    required String deviceId,
    required String client,
    String label = '',
  }) async {
    if (!localAuthClients.contains(client)) throw const LocalAuthException('client_not_allowed');
    if (!RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(deviceId)) {
      throw const LocalAuthException('invalid_device');
    }
    final rows = db.select('SELECT * FROM auth_users WHERE username=?', [username.trim()]);
    final now = _clock().toUtc();
    if (rows.isEmpty) {
      await _verify(password, 'pbkdf2-sha256\$$iterations\$AAAAAAAAAAAAAAAAAAAAAA==\$AA=='); // timing
      throw const LocalAuthException('invalid_credentials', 'Kullanıcı adı veya şifre hatalı.');
    }
    final u = rows.single;
    final lockedUntil = DateTime.tryParse('${u['locked_until'] ?? ''}');
    if (lockedUntil != null && now.isBefore(lockedUntil)) {
      throw const LocalAuthException('locked_out', 'Çok fazla hatalı deneme. 15 dakika sonra deneyin.');
    }
    if (!isTestFixtureLogin(username, password) &&
        !await _verify(password, u['password_hash'] as String)) {
      final failed = (u['failed_logins'] as int) + 1;
      db.execute('UPDATE auth_users SET failed_logins=?, locked_until=? WHERE user_id=?', [
        failed >= 5 ? 0 : failed,
        failed >= 5 ? now.add(const Duration(minutes: 15)).toIso8601String() : null,
        u['user_id']]);
      _audit('login.failed', target: u['user_id'] as String);
      throw const LocalAuthException('invalid_credentials', 'Kullanıcı adı veya şifre hatalı.');
    }
    if (u['active'] != 1) throw const LocalAuthException('inactive', 'Hesap devre dışı.');
    final userId = u['user_id'] as String;
    final existing = db.select('SELECT * FROM auth_devices WHERE device_id=?', [deviceId]);
    if (existing.isNotEmpty) {
      final d = existing.single;
      if (d['user_id'] != userId || d['client'] != client) {
        throw const LocalAuthException('device_mismatch', 'Bu cihaz başka bir hesaba bağlı.');
      }
      if (d['revoked_at'] != null) throw const LocalAuthException('device_revoked', 'Bu cihazın erişimi kaldırıldı.');
    } else {
      db.execute('INSERT INTO auth_devices(device_id,user_id,client,label,enrolled_at) VALUES(?,?,?,?,?)',
          [deviceId, userId, client, label.length > 60 ? label.substring(0, 60) : label, _now()]);
      _audit('device.enroll', actor: userId, target: deviceId, detail: {'client': client});
    }
    final token = _randomB64(32);
    db.execute('INSERT INTO auth_sessions(token_sha256,user_id,device_id,created_at,last_seen_at,expires_at) '
        'VALUES(?,?,?,?,?,?)',
        [sha256Hex(token), userId, deviceId, _now(), _now(),
          now.add(sessionLifetime).toIso8601String()]);
    db.execute('UPDATE auth_users SET failed_logins=0, locked_until=NULL, last_login_at=? WHERE user_id=?',
        [_now(), userId]);
    db.execute('UPDATE auth_devices SET last_seen_at=? WHERE device_id=?', [_now(), deviceId]);
    _audit('login', actor: userId, target: deviceId, detail: {'client': client});
    return LoginResult(token, check(token, client));
  }

  Row? _session(String token) {
    if (token.isEmpty || token.length > 100) return null;
    final r = db.select('SELECT * FROM auth_sessions WHERE token_sha256=?', [sha256Hex(token)]);
    return r.isEmpty ? null : r.single;
  }

  /// Validates a token for [client]. `touch` records activity (resets idle).
  AuthContext check(String token, String client, {bool touch = true}) {
    final sess = _session(token);
    if (sess == null) return const AuthContext(status: 'unknown');
    if (sess['revoked_at'] != null) return const AuthContext(status: 'revoked');
    final now = _clock().toUtc();
    if (!now.isBefore(DateTime.parse(sess['expires_at'] as String))) {
      return const AuthContext(status: 'expired');
    }
    final d = db.select('SELECT * FROM auth_devices WHERE device_id=?', [sess['device_id']]).single;
    if (d['revoked_at'] != null) return const AuthContext(status: 'revoked');
    if (d['client'] != client) return const AuthContext(status: 'client_mismatch');
    final u = _user(sess['user_id'] as String)!;
    if (u['active'] != 1) return const AuthContext(status: 'inactive');
    if (now.difference(DateTime.parse(sess['last_seen_at'] as String)) >= idleLock) {
      return const AuthContext(status: 'locked');
    }
    if (touch) {
      db.execute('UPDATE auth_sessions SET last_seen_at=? WHERE token_sha256=?', [_now(), sess['token_sha256']]);
      db.execute('UPDATE auth_devices SET last_seen_at=? WHERE device_id=?', [_now(), d['device_id']]);
    }
    final isOwner = u['is_owner'] == 1;
    final mfaAt = DateTime.tryParse('${sess['mfa_at'] ?? ''}');
    return AuthContext(
      status: 'ok',
      userId: u['user_id'] as String, username: u['username'] as String,
      role: u['role'] as String, employeeId: u['employee_id'] as int?,
      isOwner: isOwner, deviceId: d['device_id'] as String, client: client,
      grants: isOwner
          ? permissionCatalogue.keys.toSet()
          : (jsonDecode(u['grants'] as String) as List).cast<String>().toSet(),
      permissionVersion: u['permission_version'] as int,
      mfa: mfaAt != null && now.difference(mfaAt) < mfaWindow,
    );
  }

  /// THE local server-side check. Returns `ok` or a stable refusal code.
  String authorize(AuthContext ctx, String operation) {
    if (!ctx.ok) return ctx.status;
    final op = permissionCatalogue[operation];
    if (op == null) return 'unknown_operation';
    if (op.clients.length == 1 && op.clients.single == 'windows' && ctx.client != 'windows') {
      return 'windows_only';
    }
    if (!op.clients.contains(ctx.client)) return 'client_not_allowed';
    if (op.sensitivity == 'ownerOnly') {
      if (!ctx.isOwner) return 'forbidden';
      if (ctx.client != 'windows' && !ctx.mfa) return 'mfa_required';
      return 'ok';
    }
    return ctx.isOwner || ctx.grants.contains(operation) ? 'ok' : 'forbidden';
  }

  /// Sets this device's PIN. Setting or replacing a PIN later than 5 minutes
  /// after the password sign-in needs the account password again (same
  /// lockout as unlock), so an unlocked phone left on a table cannot have its
  /// PIN changed by someone else.
  Future<void> setPin(String token, String client, String pin, {String? password}) async {
    final ctx = check(token, client);
    if (!ctx.ok) throw LocalAuthException(ctx.status);
    // TEST builds only: the fixture account may keep PIN 00000.
    if (!isTestFixtureLogin(ctx.username ?? '', pin)) _checkPin(pin);
    // The PIN step right after a password sign-in needs nothing more.
    final created = DateTime.tryParse('${_session(token)?['created_at'] ?? ''}');
    final fresh = created != null && _clock().toUtc().difference(created) < const Duration(minutes: 5);
    // A password that was sent is always checked, even in that step.
    // Outside it, a password is needed even for a first PIN (QA-17): an
    // unlocked phone must not get a PIN its owner never chose.
    if (password != null || !fresh) {
      if (password == null || password.isEmpty) throw const LocalAuthException('password_required');
      final again = await unlockWithPassword(token, client, password);
      if (!again.ok) throw LocalAuthException(again.status);
    }
    final hash = await _hash(pin);
    db.execute('UPDATE auth_devices SET pin_hash=?, pin_failed=0 WHERE device_id=?', [hash, ctx.deviceId]);
    _audit('pin.set', actor: ctx.userId, target: ctx.deviceId);
  }

  /// Re-entry after inactivity. 5 wrong PINs clear the PIN: password needed.
  Future<AuthContext> unlockWithPin(String token, String client, String pin) async {
    final sess = _session(token);
    if (sess == null || sess['revoked_at'] != null) return const AuthContext(status: 'revoked');
    final d = db.select('SELECT * FROM auth_devices WHERE device_id=?', [sess['device_id']]).single;
    if (d['revoked_at'] != null || d['client'] != client) return const AuthContext(status: 'revoked');
    if (d['pin_hash'] == null) return const AuthContext(status: 'password_required');
    if (!await _verify(pin, d['pin_hash'] as String)) {
      final failed = (d['pin_failed'] as int) + 1;
      if (failed >= 5) {
        db.execute('UPDATE auth_devices SET pin_hash=NULL, pin_failed=0 WHERE device_id=?', [d['device_id']]);
        _audit('pin.cleared_after_failures', target: d['device_id'] as String);
        return const AuthContext(status: 'password_required');
      }
      db.execute('UPDATE auth_devices SET pin_failed=? WHERE device_id=?', [failed, d['device_id']]);
      return const AuthContext(status: 'invalid_pin');
    }
    db.execute('UPDATE auth_devices SET pin_failed=0 WHERE device_id=?', [d['device_id']]);
    db.execute('UPDATE auth_sessions SET last_seen_at=? WHERE token_sha256=?', [_now(), sess['token_sha256']]);
    return check(token, client);
  }

  /// Password re-entry on a locked session (no PIN or PIN cleared).
  /// Same protections as [login]: active account, live device for this
  /// client, and the 5-failure / 15-minute lockout with an audit entry.
  Future<AuthContext> unlockWithPassword(String token, String client, String password) async {
    final sess = _session(token);
    if (sess == null || sess['revoked_at'] != null) return const AuthContext(status: 'revoked');
    final u = _user(sess['user_id'] as String)!;
    if (u['active'] != 1) return const AuthContext(status: 'revoked');
    final d = db.select('SELECT * FROM auth_devices WHERE device_id=?', [sess['device_id']]);
    if (d.isEmpty || d.single['revoked_at'] != null || d.single['client'] != client) {
      return const AuthContext(status: 'revoked');
    }
    final now = _clock().toUtc();
    final lockedUntil = DateTime.tryParse('${u['locked_until'] ?? ''}');
    if (lockedUntil != null && now.isBefore(lockedUntil)) return const AuthContext(status: 'locked_out');
    if (!await _verify(password, u['password_hash'] as String)) {
      final failed = (u['failed_logins'] as int) + 1;
      db.execute('UPDATE auth_users SET failed_logins=?, locked_until=? WHERE user_id=?', [
        failed >= 5 ? 0 : failed,
        failed >= 5 ? now.add(const Duration(minutes: 15)).toIso8601String() : null,
        u['user_id']]);
      _audit('unlock.failed', target: u['user_id'] as String);
      return AuthContext(status: failed >= 5 ? 'locked_out' : 'invalid_credentials');
    }
    db.execute('UPDATE auth_users SET failed_logins=0, locked_until=NULL WHERE user_id=?', [u['user_id']]);
    db.execute('UPDATE auth_sessions SET last_seen_at=? WHERE token_sha256=?', [_now(), sess['token_sha256']]);
    return check(token, client);
  }

  void logout(String token) {
    final sess = _session(token);
    if (sess == null) return;
    db.execute('UPDATE auth_sessions SET revoked_at=? WHERE token_sha256=? AND revoked_at IS NULL',
        [_now(), sess['token_sha256']]);
    _audit('logout', actor: sess['user_id'] as String, target: sess['device_id'] as String);
  }

  // ---------------------------------------------------------------- TOTP
  static const _b32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  /// Starts owner MFA enrollment; returns the base32 secret for an
  /// authenticator app. Active only after [confirmTotp].
  String beginTotp(String userId) {
    final u = _user(userId) ?? (throw const LocalAuthException('unknown_user'));
    if (u['is_owner'] != 1) throw const LocalAuthException('owner_only');
    final bytes = List<int>.generate(20, (_) => _random.nextInt(256));
    var bits = 0, value = 0;
    final out = StringBuffer();
    for (final b in bytes) {
      value = (value << 8) | b;
      bits += 8;
      while (bits >= 5) {
        out.write(_b32[(value >> (bits - 5)) & 31]);
        bits -= 5;
      }
    }
    _pendingTotp[userId] = out.toString();
    return out.toString();
  }

  final Map<String, String> _pendingTotp = {};

  static List<int> _b32decode(String s) {
    var bits = 0, value = 0;
    final out = <int>[];
    for (final c in s.toUpperCase().replaceAll('=', '').split('')) {
      final i = _b32.indexOf(c);
      if (i < 0) continue;
      value = (value << 5) | i;
      bits += 5;
      if (bits >= 8) {
        out.add((value >> (bits - 8)) & 0xff);
        bits -= 8;
      }
    }
    return out;
  }

  static String totpCode(String secret, int step) {
    final msg = Uint8List(8);
    var v = step;
    for (var i = 7; i >= 0; i--) {
      msg[i] = v & 0xff;
      v >>= 8;
    }
    final h = crypto.Hmac(crypto.sha1, _b32decode(secret)).convert(msg).bytes;
    final o = h[h.length - 1] & 0x0f;
    final code = ((h[o] & 0x7f) << 24) | (h[o + 1] << 16) | (h[o + 2] << 8) | h[o + 3];
    return (code % 1000000).toString().padLeft(6, '0');
  }

  int? _matchStep(String secret, String code, int? lastStep) {
    final now = _clock().toUtc().millisecondsSinceEpoch ~/ 30000;
    for (final step in [now - 1, now, now + 1]) {
      if (lastStep != null && step <= lastStep) continue;
      if (totpCode(secret, step) == code) return step;
    }
    return null;
  }

  void confirmTotp(String userId, String code) {
    final secret = _pendingTotp[userId] ?? (throw const LocalAuthException('no_pending_mfa'));
    final step = _matchStep(secret, code, null) ?? (throw const LocalAuthException('invalid_code'));
    db.execute('UPDATE auth_users SET totp_secret=?, totp_last_step=? WHERE user_id=?', [secret, step, userId]);
    _pendingTotp.remove(userId);
    _audit('mfa.enroll', actor: userId, target: userId);
  }

  /// Marks the session MFA-verified (owner, one-time code, replay-proof).
  AuthContext verifyMfa(String token, String client, String code) {
    final ctx = check(token, client);
    if (!ctx.ok) return ctx;
    final u = _user(ctx.userId!)!;
    final secret = u['totp_secret'] as String?;
    if (u['is_owner'] != 1 || secret == null) return const AuthContext(status: 'mfa_not_enrolled');
    final step = _matchStep(secret, code, u['totp_last_step'] as int?);
    if (step == null) {
      _audit('mfa.failed', actor: ctx.userId);
      return const AuthContext(status: 'invalid_code');
    }
    db.execute('UPDATE auth_users SET totp_last_step=? WHERE user_id=?', [step, ctx.userId]);
    db.execute('UPDATE auth_sessions SET mfa_at=? WHERE token_sha256=?', [_now(), sha256Hex(token)]);
    _audit('mfa.verified', actor: ctx.userId);
    return check(token, client);
  }

  bool mfaEnrolled(String userId) => _user(userId)?['totp_secret'] != null;
}
