// REVIEW #111. Offline unlock for an already enrolled LOCAL Windows owner
// session. This does not create a user, session, PIN or cloud identity link.
// A verified account migration must provision the DPAPI record separately.
// A remote Supabase session cannot authorize the authoritative POS.
import 'local_accounts.dart';
import 'remote_windows_auth.dart';
import 'windows_vault.dart';

class PrimaryWindowsRememberedAuth implements RemoteWindowsAuth, RememberedWindowsAuth, WindowsSessionRevalidation {
  PrimaryWindowsRememberedAuth(this.auth, this.vault);
  final LocalAuth auth;
  final SecretRecordVault vault;
  Map<String,dynamic>? _opened;

  static const _refused = RemoteLoginResult(RemoteLoginStatus.refused);

  Map<String,dynamic>? _trustedRecord() {
    final r = vault.read();
    if (r == null) return null;
    final token = r['token'], device = r['deviceId'], user = r['userId'], name = r['username'];
    if (r['version'] != 1 || token is! String || token.isEmpty || token.length > 100 ||
        device is! String || device.isEmpty || user is! String || user.isEmpty ||
        name is! String || !validRemoteIdentifier(name)) {
      throw const FormatException('Güvenilir Windows oturumu geçersiz.');
    }
    // Do not use the display name or a vault entry alone as authority.
    final matches = auth.db.select(
      'SELECT d.pin_hash, u.permission_version FROM auth_sessions s JOIN auth_devices d ON d.device_id=s.device_id '
      'JOIN auth_users u ON u.user_id=s.user_id '
      'WHERE s.token_sha256=? AND s.user_id=? AND s.device_id=? '
      'AND d.user_id=s.user_id AND d.client=? AND s.revoked_at IS NULL '
      'AND d.revoked_at IS NULL AND d.pin_hash IS NOT NULL '
      'AND u.active=1 AND u.is_owner=1 AND u.username=?',
      [LocalAuth.sha256Hex(token),user,device,'windows',name]);
    final state = auth.check(token,'windows',touch:false).status;
    if (matches.length != 1 || (state != 'ok' && state != 'locked')) {
      throw const FormatException('Güvenilir Windows oturumu geçersiz.');
    }
    // Compare verifier generations only in memory; never persist or log
    // the verifier or its digest. A rotated PIN invalidates the open UI.
    return {...r, 'pinGeneration': LocalAuth.sha256Hex(matches.single['pin_hash'] as String),
      'permissionVersion': matches.single['permission_version']};
  }

  @override
  Future<String?> rememberedUsername() async => _trustedRecord()?['username'] as String?;

  @override
  Future<RemoteLoginResult> resumeWithPin(String pin) async {
    _opened = null;
    if (!validRemotePin(pin)) return _refused;
    try {
      final r = _trustedRecord();
      if (r == null) return _refused;
      final ctx = await auth.unlockWithPin(r['token'] as String,'windows',pin);
      if (!ctx.ok || !ctx.isOwner || ctx.client != 'windows' ||
          ctx.userId != r['userId'] || ctx.deviceId != r['deviceId'] ||
          ctx.username != r['username']) return _refused;
      final current = _trustedRecord();
      if (current == null || !_sameRecord(r,current)) return _refused;
      _opened = Map<String,dynamic>.of(r);
      return const RemoteLoginResult(RemoteLoginStatus.authenticated);
    } catch (_) { return _refused; }
  }

  bool _sameRecord(Map<String,dynamic> a,Map<String,dynamic> b) =>
      const ['version','token','userId','deviceId','username','pinGeneration','permissionVersion'].every((key)=>a[key]==b[key]);

  @override
  bool sessionStillAuthorized() {
    final opened = _opened;
    if (opened == null) return false;
    try {
      final current = _trustedRecord();
      // Preserve primary offline work: this check covers revocation,
      // expiration, missing PIN and identity changes, not UI inactivity.
      if (current != null && _sameRecord(opened,current)) return true;
    } catch (_) {
      // Missing/unreadable/revoked records fail closed.
    }
    _opened = null;
    return false;
  }

  @override
  Future<RemoteLoginResult> login(String identifier,String pin) async {
    // No new enrollment via this offline adapter. Only the exact previously
    // enrolled identity can enter, using the existing LocalAuth PIN verifier.
    try {
      if (await rememberedUsername() != identifier.trim()) return _refused;
      return await resumeWithPin(pin);
    } catch (_) { return _refused; }
  }

  @override
  Future<RemoteLoginResult> verifyOwner(String password,String totp,{String? email}) async => _refused;

  @override
  Future<RemoteLoginResult> checkDeviceApproval() async => _refused;

  @override
  Future<void> cancel() async {
    final r = _opened;
    _opened = null;
    if (r != null) auth.logout(r['token'] as String);
  }
}
