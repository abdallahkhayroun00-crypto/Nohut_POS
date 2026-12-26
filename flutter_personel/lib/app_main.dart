import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'app_lang.dart';
import 'tr.dart';
import 'app_prefs.dart';
import 'app_update.dart';
import 'cloud_link.dart';
import 'cloud_session.dart' show authMessage, lastCloudFailure;
import 'main.dart' show NohutPersonelApp;
import 'manager_main.dart' show NohutOwnerApp;
import 'offline.dart' show OfflineCopies;
import 'offline_bar.dart' show WithOffline, fillCopies;
import 'phone_alerts.dart';
import 'pin_pad.dart';
import 'pos_api.dart' show StaffNotifications;
import 'requests_page.dart' show DeviceCodeBox, RequestOrigin, linkDecisionText, posOnlyRequest;
import 'desk.dart' show DeskCard;
import 'style.dart';
import 'web_sign_in.dart';

/// One Android app for everyone (owner 2026-12-18): Personel and Yönetici in
/// the same APK, fully cloud based, no kasa / Wi-Fi pairing.
///
/// Kim olarak giriyorsunuz? → kullanıcı adı → PIN. A new username waits a
/// few seconds until someone taps "Onayla" on the Nohut POS or on a signed-in
/// Yönetici phone. Afterwards the PIN alone reopens the app.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(loadAppTheme());
  unawaited(loadAppLang());
  runApp(const NohutCloudApp());
}

/// Where the gate is.
enum CloudGate { loading, signIn, pending, unlock, owner, home, notConfigured }

/// Builds the cloud link for a role ('personel' | 'yonetici'). Tests pass fakes.
typedef CloudLinkFactory = CloudLink? Function(String role);

class NohutCloudApp extends StatefulWidget {
  const NohutCloudApp({super.key, this.links, this.storage, this.home});
  final CloudLinkFactory? links;
  final RoleStorage? storage;

  /// Replaces the signed-in apps (screenshots / tests).
  final Widget Function(String role, CloudLink link, VoidCallback signOut)? home;

  @override
  State<NohutCloudApp> createState() => NohutCloudAppState();
}

/// Remembers which side was used last (no secrets).
abstract interface class RoleStorage {
  Future<String?> read();
  Future<void> write(String role);
}

class SecureRoleStorage implements RoleStorage {
  const SecureRoleStorage();
  static const _s = FlutterSecureStorage();
  @override
  Future<String?> read() async {
    try {
      return await _s.read(key: 'app_role');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String role) async {
    try {
      await _s.write(key: 'app_role', value: role);
    } catch (_) {}
  }
}

class NohutCloudAppState extends State<NohutCloudApp> with WidgetsBindingObserver {
  /// The access token lives about an hour; the PIN reopens before that.
  static const tokenLife = Duration(minutes: 50);

  CloudGate gate = CloudGate.loading;
  String role = 'personel';
  bool askRole = true;
  final _links = <String, CloudLink?>{};
  String pendingUser = '', _pendingPin = '';
  String? error;
  Timer? _poll, _clock;
  int _polls = 0;

  RoleStorage get _storage => widget.storage ?? const SecureRoleStorage();
  CloudLink? linkFor(String r) =>
      _links.putIfAbsent(r, () => (widget.links ?? _defaultLink)(r));
  static CloudLink? _defaultLink(String r) {
    final config = CloudConfig.fromEnvironment(r);
    return config == null ? null : CloudLink(config: config, client: r, copies: OfflineCopies.forPhone(r));
  }

  CloudLink? get link => linkFor(role);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
    _clock = Timer.periodic(const Duration(seconds: 30), (_) { unawaited(_checkAge()); unawaited(_fill()); });
  }

  DateTime? _filled;
  /// Every half hour with internet: the pages are read before they are needed.
  Future<void> _fill() async {
    final l = link;
    if (gate != CloudGate.home || l == null || l.offline.value || !l.signedIn) return;
    if (_filled != null && DateTime.now().difference(_filled!) < const Duration(minutes: 30)) return;
    _filled = DateTime.now();
    await fillCopies(l, role);
    // The connection went away meanwhile: again as soon as it is back.
    if (l.offline.value) _filled = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _clock?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _awayAt ??= DateTime.now();
      unawaited(link?.copies?.flush());
    }
    if (state != AppLifecycleState.resumed) return;
    final away = _awayAt;
    _awayAt = null;
    unawaited(_checkAge());
    if (away != null && DateTime.now().difference(away) >= lockAfter) unawaited(_cover());
  }

  /// With face / fingerprint on, the app asks again after this long in the
  /// background. Only a cover: notifications and drafts behind it go on.
  static const lockAfter = kIsWeb ? tokenLife : Duration(minutes: 5);
  DateTime? _awayAt;
  bool covered = false, quick = false;
  Future<void> _cover() async {
    if (gate == CloudGate.home && await (link?.quickOn() ?? Future.value(false)) && mounted) {
      link!.session.forgetPage(); // a refresh must not skip the face check
      setState(() => covered = quick = true);
    }
  }

  /// Face / finger, then the PIN it protects (null: type the PIN).
  String? _facePin;
  Future<String?> _quickPin() async {
    final l = link!;
    final pin = _facePin = await l.lock.open(l.info!.username.toLowerCase());
    final at = l.session.accessAt;
    // Only covered and still signed in: no server needed.
    if (pin != null && covered && at != null && DateTime.now().difference(at) <= tokenLife) {
      l.session.keepPage();
      if (mounted) setState(() => covered = false);
      return null;
    }
    return pin;
  }

  bool _renewing = false;
  Future<void> _checkAge() async {
    final l = link;
    if (gate != CloudGate.home || l == null || _renewing) return;
    final at = l.session.accessAt;
    if (at != null && DateTime.now().difference(at) <= tokenLife) return;
    // Owner 2026-12-21: stay signed in; renew with the kept PIN.
    _renewing = true;
    try {
      final r = await l.autoUnlock();
      // Offline: stay on the screens and try again on the next tick.
      if (r == AutoUnlock.ok || r == AutoUnlock.offline || !mounted) return;
      l.session.lock();
      quick = await l.quickOn();
      if (mounted) setState(() { gate = CloudGate.unlock; covered = false; });
    } finally {
      _renewing = false;
    }
  }

  Future<void> _start() async {
    final saved = await _storage.read();
    role = saved == 'yonetici' ? 'yonetici' : 'personel';
    final l = link;
    if (l == null) {
      if (mounted) setState(() => gate = CloudGate.notConfigured);
      return;
    }
    await l.restore();
    if (!mounted) return;
    quick = await l.quickOn();
    if (l.info != null && (l.session.resumePage() || !quick && await _reopen(l))) {
      try {
        await _enter(l);
        return;
      } on FormatException catch (e) {
        if (mounted) setState(() { gate = CloudGate.signIn; error = e.message; });
        return;
      }
    }
    if (!mounted) return;
    setState(() => gate = l.info != null ? CloudGate.unlock : CloudGate.signIn);
  }

  /// Signs in again by itself. No answer within some seconds: the copies on
  /// this phone open meanwhile (APK), and the sign-in goes on behind them.
  Future<bool> _reopen(CloudLink l) async {
    final unlock = l.autoUnlock();
    final r = l.copies == null ? await unlock
        : await unlock.timeout(const Duration(seconds: 6), onTimeout: () => AutoUnlock.offline);
    return r == AutoUnlock.ok || r == AutoUnlock.offline && await l.openOffline();
  }

  void _pickRole(String next, String username) {
    WebSignIn.carriedUsername = username;
    setState(() {
      role = next;
      askRole = false;
      error = null;
    });
  }

  /// The yönetim side needs a Yönetici / Müdür (or owner) account.
  bool _fits(CloudLink l) {
    final i = l.info;
    if (i == null) return false;
    if (role == 'personel') return true;
    return i.isOwner || const {'Yönetici', 'Müdür'}.contains(i.role);
  }

  Future<void> _enter(CloudLink l) async {
    if (!_fits(l)) {
      await l.logout();
      throw const FormatException('Bu hesabın yönetim yetkisi yok. Personel olarak giriş yapın.');
    }
    await _storage.write(role);
    unawaited(l.loadCard());
    if (mounted) setState(() { gate = CloudGate.home; covered = false; });
    _filled = null;
    // After the first screen, which asks for its own things first.
    if (l.copies != null) Timer(const Duration(seconds: 5), () => unawaited(_fill()));
  }

  /// Owner 2026-12-19: say whether the username is right before the PIN.
  Future<({String? error, String? note, bool unknown})> checkUser(String username) async {
    final r = await link?.session.check(username);
    final status = r?['status'];
    final yonetim = role == 'yonetici';
    switch (status) {
      case 'invalid':
        return (error: 'Kullanıcı adı 3–32 karakter olmalı: harf, rakam, nokta, alt çizgi veya tire.', note: null, unknown: false);
      case 'inactive':
        return (error: 'Bu hesap kapalı. Yöneticinize başvurun.', note: null, unknown: false);
      case 'too_many_attempts':
        return (error: 'Çok fazla deneme. Birkaç dakika sonra tekrar deneyin.', note: null, unknown: false);
      case 'owner':
        return yonetim ? (error: null, note: null, unknown: false)
            : (error: 'Bu hesap işletme sahibine ait. “Yönetici” seçerek girin.', note: null, unknown: false);
      case 'member':
        final r2 = '${r?['role'] ?? ''}';
        if (yonetim && !const {'Yönetici', 'Müdür'}.contains(r2)) {
          return (error: 'Bu kullanıcı Yönetici değil. “Personel” seçerek girin.', note: null, unknown: false);
        }
        return (error: null, note: null, unknown: false);
      case 'pending':
        return (error: null, note: 'Bu kullanıcı için Nohut POS onayı bekleniyor.', unknown: false);
      case 'new':
        return (error: 'Kullanıcı bulunamadı. Kullanıcı adını kontrol edin.', note: null, unknown: true);
      default:
        return (error: null, note: null, unknown: false); // unreachable server: the sign-in itself reports it
    }
  }

  Future<void> signIn(String username, String pin) async {
    final l = link;
    if (l == null) throw const FormatException('Bulut bağlantısı yapılandırılmadı.');
    try {
      if (await l.join(username, pin)) {
        await _enter(l);
        return;
      }
    } on FormatException catch (e) {
      if (e.message == authMessage('owner_setup_required') && role == 'yonetici') {
        pendingUser = username.trim();
        if (mounted) setState(() => gate = CloudGate.owner);
        return;
      }
      rethrow;
    }
    pendingUser = username.trim();
    _pendingPin = pin;
    _polls = 0;
    if (mounted) setState(() => gate = CloudGate.pending);
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 4), (_) => unawaited(_checkPending()));
  }

  bool _checking = false;
  Future<void> _checkPending() async {
    final l = link;
    if (_checking || l == null || gate != CloudGate.pending) return;
    _checking = true;
    try {
      // Waiting much longer than a few minutes: stop asking every 4 s.
      if (++_polls > 225) {
        cancelPending('Onay gelmedi. Nohut POS açıkken tekrar deneyin.');
        return;
      }
      if (await l.joinStatus(pendingUser, _pendingPin)) {
        _poll?.cancel();
        _pendingPin = '';
        try {
          await _enter(l);
        } on FormatException catch (e) {
          if (mounted) setState(() { gate = CloudGate.signIn; error = e.message; });
        }
      } else if (l.codeRequired) {
        // Approved on the POS: wait for the person to type the code.
        _poll?.cancel();
        if (mounted) setState(() {});
      }
    } on FormatException catch (e) {
      if (e.message != authMessage('unavailable')) cancelPending(e.message);
    } finally {
      _checking = false;
    }
  }

  /// The 6-digit code the Nohut POS showed after "Onayla". Returns an error
  /// text to show on the page, or null once signed in.
  Future<String?> submitCode(String code) async {
    final l = link;
    if (l == null) return authMessage('unavailable');
    try {
      if (await l.joinStatus(pendingUser, _pendingPin, code: code)) {
        _pendingPin = '';
        await _enter(l);
        return null;
      }
      return l.codeRequired ? null : 'Onay bekleniyor.';
    } on FormatException catch (e) {
      if (e.message == authMessage('wrong_code') || e.message == authMessage('unavailable')) return e.message;
      cancelPending(e.message);
      return null;
    }
  }

  void cancelPending([String? message]) {
    _poll?.cancel();
    _pendingPin = '';
    if (mounted) setState(() { gate = CloudGate.signIn; error = message; askRole = false; });
  }

  Future<void> unlock(String pin) async {
    final l = link!;
    try {
      await l.unlock(pin);
    } on FormatException catch (e) {
      if (e.message == authMessage('unavailable') && await l.openOffline(pin)) return _enter(l);
      if (pin != _facePin || e.message != authMessage('invalid_pin')) rethrow;
      // The PIN was changed on another phone.
      await l.disableQuick();
      if (mounted) setState(() => quick = false);
      throw const FormatException('PIN’iniz değişmiş. Yeni PIN’i yazın, sonra Ayarlar’dan yüz / parmak izini tekrar açın.');
    }
    await _enter(l);
  }

  Future<void> ownerSignIn(String password, String code, String pin) async {
    final l = link!;
    await l.ownerLogin(pendingUser, password, code, pin);
    await _enter(l);
  }

  Future<void> otherUser() async {
    final l = link;
    if (l != null) {
      try { await l.logout(); } catch (_) {}
    }
    if (mounted) setState(() { gate = CloudGate.signIn; askRole = true; error = null; covered = false; });
  }

  void signedOut() {
    final l = link;
    if (!mounted) return;
    setState(() {
      gate = l?.info != null ? CloudGate.unlock : CloudGate.signIn;
      askRole = true;
      covered = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = link;
    if (gate == CloudGate.home && l != null) {
      final home = widget.home;
      if (home != null) return home(role, l, signedOut);
      return Stack(textDirection: rtl ? TextDirection.rtl : TextDirection.ltr, children: [
        WithAppUpdate(child: WithOffline(link: l, child: WithPhoneAlerts(
          key: ValueKey('alerts-$role'),
          link: l,
          always: role == 'yonetici',
          child: role == 'yonetici'
              ? WithApprovals(link: l, child: NohutOwnerApp(key: const ValueKey('cloud-yonetim'), cloud: l, onSignOut: signedOut))
              : NohutPersonelApp(key: const ValueKey('cloud-personel'), cloud: l, onSignOut: signedOut)))),
        if (covered)
          Positioned.fill(child: NohutMaterialApp(title: 'Nohut', home: UnlockPage(key: const ValueKey('cover'),
              username: l.info?.username ?? '', role: role, unlock: unlock, onOtherUser: otherUser,
              name: l.shownName, photo: l.photo, quick: _quickPin))),
      ]);
    }
    return NohutMaterialApp(
      title: 'Nohut',
      home: switch (gate) {
        CloudGate.loading => const Scaffold(body: Center(child: CircularProgressIndicator())),
        CloudGate.notConfigured => const _Message(
            title: 'Bulut bağlantısı yok',
            text: 'Bu sürüm bulut ayarı olmadan derlenmiş. Güncel Nohut uygulamasını yükleyin.'),
        CloudGate.pending => PendingApprovalPage(
            username: pendingUser, role: role, onCancel: () => cancelPending(),
            device: l?.deviceApproval ?? false, codeRequired: l?.codeRequired ?? false, onCode: submitCode),
        CloudGate.unlock => UnlockPage(
            username: l?.info?.username ?? '', role: role, unlock: unlock, onOtherUser: otherUser,
            name: l?.shownName ?? '', photo: l?.photo, quick: quick ? _quickPin : null),
        CloudGate.owner => OwnerVerifyPage(username: pendingUser, submit: ownerSignIn, onBack: () => cancelPending()),
        _ => _SignInWithNote(
            key: ValueKey('sign-in-$role-$askRole'),
            note: error,
            child: WebSignIn(
              key: ValueKey('web-sign-in-$role-$askRole'),
              role: role, login: signIn, onRole: _pickRole, askRole: askRole, cloud: true, checkUser: checkUser, people: l?.signInPeople),
          ),
      },
    );
  }
}

/// Shows a message from the last step (rejected, timed out) above the cards.
class _SignInWithNote extends StatelessWidget {
  const _SignInWithNote({super.key, required this.child, this.note});
  final Widget child;
  final String? note;
  @override
  Widget build(BuildContext context) {
    if (note == null) return child;
    final scheme = Theme.of(context).colorScheme;
    return Column(children: [
      Material(
        color: scheme.errorContainer,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Row(children: [
              Icon(Icons.info_outline, color: scheme.onErrorContainer),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(note!, key: const ValueKey('sign-in-note'),
                    style: TextStyle(color: scheme.onErrorContainer, fontWeight: FontWeight.w700)),
                if (note == authMessage('unavailable') && lastCloudFailure != null)
                  Text('Ayrıntı: $lastCloudFailure', key: const ValueKey('sign-in-note-detail'),
                      style: TextStyle(color: scheme.onErrorContainer, fontSize: 12)),
              ])),
            ]),
          ),
        ),
      ),
      Expanded(child: child),
    ]);
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.title, required this.text});
  final String title, text;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              const NohutBrandHeader(subtitle: 'Personel ve yönetim'),
              const SizedBox(height: 24),
              Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(text, textAlign: TextAlign.center),
            ]),
          ),
        ),
      );
}

String roleLabel(String role) => role == 'yonetici' ? 'Yönetici' : tr('Personel¦kişi');

/// "Onay bekleniyor": the POS (or a Yönetici phone) shows this request now.
class PendingApprovalPage extends StatefulWidget {
  const PendingApprovalPage({super.key, required this.username, required this.role, required this.onCancel,
      this.device = false, this.codeRequired = false, this.onCode});
  final String username, role;
  final VoidCallback onCancel;
  /// Yönetici / owner on a new device: the Nohut POS or another Yönetici's
  /// phone approves, then the code it shows is typed here.
  final bool device, codeRequired;
  final Future<String?> Function(String code)? onCode;
  @override
  State<PendingApprovalPage> createState() => _PendingApprovalPageState();
}

class _PendingApprovalPageState extends State<PendingApprovalPage> {
  final code = TextEditingController();
  String? error;
  bool busy = false;

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final value = code.text.trim();
    if (!RegExp(r'^[0-9]{6}$').hasMatch(value)) {
      setState(() => error = 'Kod 6 haneli olmalı.');
      return;
    }
    setState(() { busy = true; error = null; });
    final message = await widget.onCode?.call(value);
    if (mounted) setState(() { busy = false; error = message; });
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final scheme = Theme.of(context).colorScheme;
    final codeStep = widget.codeRequired && widget.onCode != null;
    return DeskCard(child: Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 20, 16, 24), children: [
              const NohutBrandHeader(subtitle: 'Personel ve yönetim'),
              const SizedBox(height: 28),
              Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      if (codeStep)
                        Icon(Icons.verified_user_outlined, color: scheme.primary)
                      else
                        SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 3, color: scheme.primary)),
                      const SizedBox(width: 12),
                      Expanded(child: Text(codeStep ? 'Onaylandı · kodu girin' : 'Onay bekleniyor', key: const ValueKey('pending-title'),
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
                    ]),
                    const SizedBox(height: 14),
                    Text('${widget.username} · ${roleLabel(widget.role)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 10),
                    if (codeStep) ...[
                      Text('Onaylayan ekranda 6 haneli bir kod göründü. O kodu buraya yazın.',
                          style: TextStyle(color: nc.muted, height: 1.4)),
                      const SizedBox(height: 14),
                      TextField(
                        key: const ValueKey('device-code'),
                        controller: code,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 26, letterSpacing: 8, fontWeight: FontWeight.w800),
                        decoration: InputDecoration(counterText: '', hintText: '••••••', errorText: error),
                        onSubmitted: (_) => busy ? null : _submit(),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(key: const ValueKey('device-code-submit'), onPressed: busy ? null : _submit,
                          child: Text(busy ? 'Kontrol ediliyor…' : 'Girişi tamamla')),
                    ] else ...[
                      Text(widget.device
                          ? 'Yeni cihaz: Nohut POS’ta veya kayıtlı bir Yönetici telefonunda “Onayla”ya basın. '
                            'Sonra orada görünen 6 haneli kodu burada isteyeceğiz.'
                          : 'Nohut POS ekranında “Yeni cihaz girişi” açıldı. Kasadaki kişi ya da işletme sahibi '
                            'telefonundan “Onayla”ya bastığında bu ekran kendiliğinden açılır.',
                          style: TextStyle(color: nc.muted, height: 1.4)),
                      const SizedBox(height: 6),
                      Text('Bu sadece ilk girişte olur. Sonra PIN yeter.', style: TextStyle(color: nc.muted, height: 1.4)),
                    ],
                    const SizedBox(height: 18),
                    OutlinedButton(key: const ValueKey('pending-cancel'), onPressed: widget.onCancel, child: const Text('Vazgeç')),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    ));
  }
}

/// Reopen with the PIN (this phone is already approved).
class UnlockPage extends StatefulWidget {
  const UnlockPage({super.key, required this.username, required this.role, required this.unlock, required this.onOtherUser, this.quick,
      this.name = '', this.photo});
  final String username, role, name;
  final String? photo;
  /// Face / fingerprint (switched on in Ayarlar): the PIN, or null.
  final Future<String?> Function()? quick;
  final Future<void> Function(String pin) unlock;
  final Future<void> Function() onOtherUser;
  @override
  State<UnlockPage> createState() => _UnlockPageState();
}

class _UnlockPageState extends State<UnlockPage> {
  final pin = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    if (widget.quick != null) WidgetsBinding.instance.addPostFrameCallback((_) => _face());
  }

  @override
  void dispose() {
    pin.dispose();
    super.dispose();
  }

  Future<void> _face() async {
    if (busy || !mounted) return;
    setState(() { busy = true; error = null; });
    final kept = await widget.quick!();
    if (!mounted) return;
    setState(() => busy = false);
    if (kept == null) return;
    pin.text = kept;
    await _go();
  }

  Future<void> _go() async {
    if (busy) return;
    setState(() { busy = true; error = null; });
    try {
      await widget.unlock(pin.text);
    } on FormatException catch (e) {
      HapticFeedback.heavyImpact();
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = 'Sunucuya ulaşılamadı. İnternet bağlantınızı kontrol edin.');
    } finally {
      if (mounted) { pin.clear(); setState(() => busy = false); }
    }
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    return SignInFrame(children: [
      SignInPicture(photo: widget.photo, name: widget.name),
      const SizedBox(height: 16),
      Text('Tekrar hoş geldiniz', textAlign: TextAlign.center, style: TextStyle(color: nc.muted, fontSize: 15)),
      Text(widget.name.isEmpty ? widget.username : widget.name, key: const ValueKey('unlock-user'), textAlign: TextAlign.center,
          style: TextStyle(fontSize: 27, fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], color: nc.heading)),
      Text(roleLabel(widget.role), textAlign: TextAlign.center, style: TextStyle(color: nc.muted)),
      const SizedBox(height: 22),
      SizedBox(height: error == null ? 22 : null, child: Text(error ?? 'PIN’inizi girin', key: const ValueKey('unlock-hint'),
          textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700,
              color: error == null ? nc.heading : Theme.of(context).colorScheme.error))),
      const SizedBox(height: 12),
      PinPad(key: const ValueKey('unlock-pin'), controller: pin, busy: busy, onDone: _go,
          onFace: widget.quick == null ? null : _face),
      const SizedBox(height: 14),
      TextButton(key: const ValueKey('unlock-other'), onPressed: busy ? null : widget.onOtherUser,
          child: const Text('Başka kullanıcıyla gir')),
    ]);
  }
}

/// The business owner's own account on a new phone: existing owner password
/// and the 6-digit cloud code once, then the PIN (unchanged safeguard).
class OwnerVerifyPage extends StatefulWidget {
  const OwnerVerifyPage({super.key, required this.username, required this.submit, required this.onBack});
  final String username;
  final Future<void> Function(String password, String code, String pin) submit;
  final VoidCallback onBack;
  @override
  State<OwnerVerifyPage> createState() => _OwnerVerifyPageState();
}

class _OwnerVerifyPageState extends State<OwnerVerifyPage> {
  final password = TextEditingController(), code = TextEditingController(), pin = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    password.dispose();
    code.dispose();
    pin.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (busy) return;
    if (password.text.isEmpty || !RegExp(r'^[0-9]{6}$').hasMatch(code.text) || !RegExp(r'^[0-9]{5}$').hasMatch(pin.text)) {
      setState(() => error = 'Şifre, 6 haneli kod ve 5 haneli PIN gerekli.');
      return;
    }
    setState(() { busy = true; error = null; });
    try {
      await widget.submit(password.text, code.text, pin.text);
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = 'Sunucuya ulaşılamadı.');
    } finally {
      if (mounted) { password.clear(); code.clear(); pin.clear(); setState(() => busy = false); }
    }
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final scheme = Theme.of(context).colorScheme;
    return DeskCard(child: Scaffold(
      appBar: AppBar(leading: BackButton(onPressed: widget.onBack), title: const Text('İşletme sahibi')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
        Text('${widget.username} işletme sahibi hesabı. Yeni telefonda bir kez sahip şifresi ve '
            'bulut doğrulama kodu istenir; sonra PIN yeter.', style: TextStyle(color: nc.muted, height: 1.4)),
        const SizedBox(height: 14),
        TextField(controller: password, obscureText: true, autocorrect: false, enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Sahip bulut şifresi')),
        const SizedBox(height: 10),
        TextField(controller: code, obscureText: true, maxLength: 6, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Doğrulama kodu (6 hane)', counterText: '')),
        const SizedBox(height: 10),
        TextField(controller: pin, obscureText: true, maxLength: 5, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'PIN (5 hane)', counterText: '')),
        const SizedBox(height: 8),
        FilledButton(onPressed: busy ? null : _go, child: const Text('Cihazı Yetkilendir')),
        if (busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
        if (error != null)
          Padding(padding: const EdgeInsets.only(top: 10),
              child: Text(error!, style: TextStyle(color: scheme.error, fontWeight: FontWeight.w700))),
      ]),
    ));
  }
}

/// Yönetici phone: first-sign-in requests of other people appear at the
/// bottom within seconds ("old phone approves"). Only accounts the server
/// allows (staff.manage) see anything; others never poll again.
class WithApprovals extends StatefulWidget {
  const WithApprovals({super.key, required this.link, required this.child});
  final CloudLink link;
  final Widget child;
  @override
  State<WithApprovals> createState() => _WithApprovalsState();
}

class _WithApprovalsState extends State<WithApprovals> {
  List<Json> requests = const [];
  Timer? _timer;
  bool _allowed = true, _busy = false;
  String? _note;
  /// Shown until closed: the code for a Yönetici's new phone.
  ({String user, String code})? _code;

  @override
  void initState() {
    super.initState();
    final i = widget.link.info;
    _allowed = i != null && (i.isOwner || i.grants.contains('staff.manage'));
    if (_allowed) {
      unawaited(_load());
      _timer = Timer.periodic(const Duration(seconds: 6), (_) => unawaited(_load()));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  // Owner 2026-12-20: a new device request is also a phone notification.
  final _seen = <String>{};
  StaffNotifications? _phone;
  Future<void> _notify(List<Json> next) async {
    final fresh = [for (final r in next) if (_seen.add('${r['requestId']}')) r];
    if (fresh.isEmpty || kIsWeb) return;
    final phone = _phone ??= StaffNotifications();
    if (!phone.initialized) await phone.init();
    for (final r in fresh) {
      await phone.feedEvent({'id': 'link-${r['requestId']}', 'title': 'Yeni cihaz girişi',
        'body': [tr('${r['username']} · ${r['role']} onay bekliyor. Onayla veya Reddet.'), if ('${r['label'] ?? ''}'.isNotEmpty) '${r['label']}'].join('\n')});
    }
  }

  Future<void> _load() async {
    if (_busy || !widget.link.signedIn) return;
    try {
      // New Yönetici accounts and new PINs are decided on the Nohut POS only.
      final next = [for (final r in await widget.link.linkRequests()) if (!posOnlyRequest(r)) r];
      unawaited(_notify(next));
      if (mounted) setState(() => requests = next);
    } on FormatException catch (e) {
      if (e.message.contains('yetkiniz yok')) { _timer?.cancel(); _allowed = false; }
    } catch (_) {}
  }

  Future<void> _decide(Json r, bool approve) async {
    setState(() { _busy = true; _note = null; });
    try {
      final done = await widget.link.decideLink('${r['requestId']}', approve: approve, role: '${r['role']}');
      if (done.code != null && mounted) {
        setState(() => _code = (user: '${r['username']}', code: done.code!));
      } else {
        _note = linkDecisionText(done.status, '${r['username']}');
      }
    } catch (_) {
      _note = 'Bağlantı yok, tekrar deneyin.';
    } finally {
      _busy = false;
      await _load();
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final ask = _allowed && (requests.isNotEmpty || _note != null || _code != null);
    final first = requests.isEmpty ? null : requests.first;
    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Column(children: [
        Expanded(child: widget.child),
        if (ask) Theme(
          data: NohutStyle.theme,
          child: Material(
            elevation: 8,
            color: NohutStyle.theme.colorScheme.primaryContainer,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                child: _code != null
                    ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text('${_code!.user} onaylandı', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                        const SizedBox(height: 2),
                        const Text('Yeni telefona bu kodu yazın:'),
                        const SizedBox(height: 10),
                        DeviceCodeBox(_code!.code),
                        const SizedBox(height: 8),
                        Row(children: [
                          const Expanded(child: Text('10 dakika geçerli · 5 deneme hakkı', style: TextStyle(fontSize: 12.5))),
                          FilledButton(key: const ValueKey('device-code-close'),
                              onPressed: () => setState(() => _code = null), child: const Text('Tamam')),
                        ]),
                      ])
                    : first == null
                    ? Row(children: [
                        Expanded(child: Text(_note!, style: const TextStyle(fontWeight: FontWeight.w700))),
                        TextButton(onPressed: () => setState(() => _note = null), child: const Text('Tamam')),
                      ])
                    : Row(children: [
                        const Icon(Icons.phone_android),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                            const Text('Yeni cihaz girişi', style: TextStyle(fontSize: 12)),
                            Text('${first['username']} · ${first['role']}',
                                key: const ValueKey('phone-approval-user'),
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                            RequestOrigin('${first['label'] ?? ''}'),
                            if (requests.length > 1) Text('+${requests.length - 1} istek daha', style: const TextStyle(fontSize: 12)),
                          ]),
                        ),
                        TextButton(key: const ValueKey('phone-approval-reject'),
                            onPressed: _busy ? null : () => _decide(first, false), child: const Text('Reddet')),
                        const SizedBox(width: 4),
                        FilledButton(key: const ValueKey('phone-approval-approve'),
                            onPressed: _busy ? null : () => _decide(first, true), child: const Text('Onayla')),
                      ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
