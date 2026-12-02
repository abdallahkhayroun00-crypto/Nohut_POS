import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'brand.dart';
import 'remote_windows_auth.dart';

/// Remote launches must never construct ManagerDesktop, PosStore, LAN
/// server, printer, platform pollers or an authoritative sync agent.
bool isRemoteWindowsLaunch(List<String> arguments) =>
    arguments.any((arg) => arg == '--remote' || arg.startsWith('--remote='));

/// No production adapter is supplied until the remote server contract is
/// implemented. Tests can inject an adapter without accessing real accounts.
class RemoteWindowsApp extends StatelessWidget {
  const RemoteWindowsApp({super.key, this.auth, this.authenticatedBuilder});
  final RemoteWindowsAuth? auth;
  final WidgetBuilder? authenticatedBuilder;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Nohut Falafel · Uzak Bilgisayar',
    theme: NohutBrand.theme(),
    home: WindowsAccountGate(auth: auth, authenticatedBuilder: authenticatedBuilder),
  );
}

/// Shared presentation only. The caller must supply a verified account
/// adapter appropriate to the destination; remote auth alone is not
/// authorization to run the primary Windows authority.
class WindowsAccountGate extends StatefulWidget {
  const WindowsAccountGate({super.key, this.auth, this.authenticatedBuilder,
    this.remotePresentation = true});
  final RemoteWindowsAuth? auth;
  final WidgetBuilder? authenticatedBuilder;
  final bool remotePresentation;
  @override
  State<WindowsAccountGate> createState() => _RemoteLoginState();
}

class _RemoteLoginState extends State<WindowsAccountGate> {
  final _identifier = TextEditingController();
  final _pin = TextEditingController();
  final _password = TextEditingController();
  final _email = TextEditingController();
  final _totp = TextEditingController();
  final _repeatPin = TextEditingController();
  final _deviceCode = TextEditingController();
  bool _recovering = false;
  RemoteVerificationKind? _verification;
  bool _busy = false, _authenticated = false;
  String _message = '';
  String? _rememberedUsername;
  bool _loadingAccount = false, _accountReadFailed = false;
  Timer? _sessionMonitor;

  @override
  void initState() {
    super.initState();
    if (widget.auth is WindowsSessionRevalidation) {
      _sessionMonitor = Timer.periodic(const Duration(seconds: 5), (_) => _revalidate());
    }
    if (widget.auth is RememberedWindowsAuth) {
      _loadingAccount = true;
      _loadRememberedAccount();
    }
  }

  Future<void> _loadRememberedAccount() async {
    final auth = widget.auth;
    if (auth is! RememberedWindowsAuth) return;
    try {
      final name = await (auth as RememberedWindowsAuth).rememberedUsername();
      if (!mounted) return;
      setState(() {
        _rememberedUsername = name;
        _loadingAccount = false;
        _accountReadFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _rememberedUsername = null;
        _loadingAccount = false;
        _accountReadFailed = true;
        _message = 'Güvenilir cihaz bilgisi okunamadı. Uygulamayı yeniden açın.';
      });
    }
  }

  void _revalidate() {
    if (!mounted || !_authenticated) return;
    final auth = widget.auth;
    if (auth is! WindowsSessionRevalidation) return;
    var valid = false;
    try {
      valid = (auth as WindowsSessionRevalidation).sessionStillAuthorized();
    } catch (_) {
      // UI must lock if local authorization cannot be checked.
    }
    if (valid) return;
    _pin.clear();
    _password.clear();
    _totp.clear();
    setState(() {
      _authenticated = false;
      _verification = null;
      _recovering = false;
      _message = 'Oturum artık geçerli değil. Yeniden giriş yapın.';
    });
  }

  @override
  void dispose() {
    _sessionMonitor?.cancel();
    _identifier.dispose();
    _pin.dispose();
    _password.dispose();
    _email.dispose();
    _totp.dispose();
    _repeatPin.dispose();
    _deviceCode.dispose();
    super.dispose();
  }

  void _toggleRecovery(bool enabled) {
    if (_busy) return;
    if (enabled && _rememberedUsername != null) {
      _identifier.text = _rememberedUsername!;
    }
    _pin.clear();
    _repeatPin.clear();
    _deviceCode.clear();
    _password.clear();
    _email.clear();
    _totp.clear();
    setState(() { _recovering = enabled; _message = ''; _verification = null; });
  }

  Future<void> _submitRecovery() async {
    final auth = widget.auth;
    if (auth == null || auth is! RemotePinRecovery || _busy) return;
    final recovery = auth as RemotePinRecovery;
    final validation = !validRemoteIdentifier(_identifier.text)
        ? 'Kullanıcı adınızı veya e-posta adresinizi girin.'
        : (!_identifier.text.contains('@') && !_email.text.trim().contains('@'))
            ? 'Geçerli sahip e-posta adresini girin.'
            : _password.text.isEmpty
                ? 'Sahip bulut şifresini girin.'
                : !validRemoteTotp(_totp.text)
                    ? 'Google Authenticator kodu 6 rakam olmalıdır.'
                    : !validRemotePin(_pin.text)
                        ? 'Yeni PIN tam 5 rakam olmalıdır.'
                        : !validNewRemotePin(_pin.text)
                            ? 'Yeni PIN çok kolay. Ardışık, tekrarlı veya yaygın PIN kullanmayın.'
                            : _pin.text != _repeatPin.text
                                ? 'Yeni PIN ve PIN tekrarı eşleşmiyor.'
                                : null;
    if (validation != null) {
      setState(() => _message = validation);
      return;
    }
    final identifier = _identifier.text.trim(), pin = _pin.text,
      password = _password.text, code = _totp.text, email = _email.text.trim();
    _pin.clear(); _repeatPin.clear(); _password.clear(); _totp.clear();
    setState(() { _busy = true; _message = ''; });
    try {
      final result = await recovery.recoverPin(identifier, pin, password, code, email: email);
      if (!mounted) return;
      setState(() {
        if (result.status == RemoteLoginStatus.authenticated) {
          _authenticated = true; _recovering = false; _identifier.clear(); _email.clear();
        } else {
          _message = result.status == RemoteLoginStatus.unavailable
            ? 'Sonuç doğrulanamadı. Yeni PIN ile giriş yapmayı kontrol edin; otomatik tekrar yapılmadı.'
            : 'Sahip doğrulaması veya PIN değişikliği reddedildi.';
        }
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'İşlem doğrulanamadı. Otomatik tekrar yapılmadı.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    final auth = widget.auth;
    if (auth == null || _busy || _authenticated || _loadingAccount || _accountReadFailed) return;
    final remembered = _rememberedUsername != null && auth is RememberedWindowsAuth;
    if (_verification == null &&
        ((!remembered && !validRemoteIdentifier(_identifier.text)) || !validRemotePin(_pin.text))) {
      setState(() => _message = 'Kullanıcı adı veya e-posta ve 5 haneli PIN girin.');
      return;
    }
    if (_verification == RemoteVerificationKind.ownerTotp &&
        (_password.text.isEmpty || !validRemoteTotp(_totp.text))) {
      setState(() => _message = 'Şifre ve 6 haneli doğrulama kodunu girin.');
      return;
    }
    if (_verification == RemoteVerificationKind.deviceConfirmation &&
        (auth is! WindowsDeviceConfirmation || !RegExp(r'^[0-9]{4}$').hasMatch(_deviceCode.text))) {
      setState(() => _message = 'Cihaz onay kodu 4 rakam olmalıdır.');
      return;
    }
    setState(() { _busy = true; _message = ''; });
    try {
      final result = switch (_verification) {
        RemoteVerificationKind.ownerTotp => await auth.verifyOwner(_password.text, _totp.text, email: _email.text.trim()),
        RemoteVerificationKind.deviceApproval => await auth.checkDeviceApproval(),
        RemoteVerificationKind.deviceConfirmation => await (auth as WindowsDeviceConfirmation).confirmNewDevice(_deviceCode.text),
        null => remembered
          ? await (auth as RememberedWindowsAuth).resumeWithPin(_pin.text)
          : await auth.login(_identifier.text.trim(), _pin.text),
      };
      if (!mounted) return;
      setState(() {
        switch (result.status) {
          case RemoteLoginStatus.authenticated:
            _authenticated = true;
            _verification = null;
            _identifier.clear();
            break;
          case RemoteLoginStatus.verificationRequired:
            _verification = result.verification;
            _message = _verification == null ? 'Giriş tamamlanamadı.' : '';
            break;
          case RemoteLoginStatus.refused:
            _message = 'Giriş doğrulanamadı.';
            break;
          case RemoteLoginStatus.unavailable:
            _message = 'Bulut bağlantısı kurulamadı.';
            break;
        }
      });
      if (remembered && result.status == RemoteLoginStatus.refused) {
        await _loadRememberedAccount();
      }
    } catch (_) {
      if (mounted) setState(() => _message = 'Bulut bağlantısı kurulamadı.');
    } finally {
      if (mounted) {
        _pin.clear();
        _password.clear();
        _email.clear();
        _totp.clear();
        _deviceCode.clear();
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _cancel() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.auth?.cancel();
    } catch (_) {
      // Local lock is mandatory even when remote cancellation is unavailable.
    } finally {
      if (mounted) {
        _identifier.clear();
        _pin.clear();
        _password.clear();
        _email.clear();
        _totp.clear();
        setState(() {
          _deviceCode.clear();
          _verification = null; _authenticated = false; _busy = false; _message = '';
          _rememberedUsername = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_authenticated && widget.authenticatedBuilder != null) {
      if (!widget.remotePresentation) return widget.authenticatedBuilder!(context);
      return Scaffold(
        appBar: AppBar(title: const Text('Uzak Bilgisayar'), actions: [
          TextButton(onPressed: _busy ? null : _cancel, child: const Text('Çıkış Yap')),
        ]),
        body: widget.authenticatedBuilder!(context),
      );
    }
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
              ),
              child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(_recovering ? Icons.lock_reset_outlined : Icons.cloud_outlined,
                      size: 40, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(height: 16),
                  Text(_recovering ? 'PIN Değiştir' : (widget.remotePresentation ? 'Uzak Bilgisayar' : 'Nohut POS'), textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineMedium),
                  const SizedBox(height: 12),
                  Text(_recovering
                      ? 'Sahip hesabınızı doğrulayın ve bu cihaz için yeni PIN belirleyin.'
                      : (widget.remotePresentation ? 'İnternet üzerinden mevcut işletmenize bağlanın.' : 'Hesabınızla giriş yapın.'), textAlign: TextAlign.center),
                  const SizedBox(height: 24),
                  if (widget.auth == null || widget.authenticatedBuilder == null) ...[
                    const Text('Bulut girişi henüz etkin değil.', key: ValueKey('remote-unavailable'), textAlign: TextAlign.center),
                  ] else if (_loadingAccount) ...[
                    const Center(child: CircularProgressIndicator()),
                  ] else if (_accountReadFailed) ...[
                    Text(_message, textAlign: TextAlign.center,
                      key: const ValueKey('remote-auth-message')),
                    TextButton(onPressed: () {
                      setState(() => _loadingAccount = true);
                      _loadRememberedAccount();
                    }, child: const Text('Tekrar Dene')),
                  ] else ...[
                    if (_recovering) ...[
                      Text('1. Sahip hesabı', style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 10),
                      TextField(key: const ValueKey('recovery-identifier'), controller: _identifier,
                        enabled: !_busy, autocorrect: false, decoration: const InputDecoration(labelText: 'Kullanıcı adı veya E-posta'),
                        onChanged: (_) => setState(() {})),
                      if (!_identifier.text.contains('@')) ...[
                        const SizedBox(height: 14),
                        TextField(key: const ValueKey('recovery-email'), controller: _email,
                          enabled: !_busy, autocorrect: false, keyboardType: TextInputType.emailAddress,
                          decoration: const InputDecoration(labelText: 'Sahip e-posta adresi')),
                      ],
                      const SizedBox(height: 14),
                      TextField(key: const ValueKey('recovery-password'), controller: _password,
                        enabled: !_busy, obscureText: true, decoration: const InputDecoration(labelText: 'Sahip bulut şifresi')),
                      const SizedBox(height: 14),
                      TextField(key: const ValueKey('recovery-totp'), controller: _totp,
                        enabled: !_busy, obscureText: true, keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                        decoration: const InputDecoration(labelText: 'Google Authenticator (6 hane)')),
                      const SizedBox(height: 22),
                      Text('2. Yeni cihaz PIN’i', style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 10),
                      TextField(key: const ValueKey('recovery-pin'), controller: _pin,
                        enabled: !_busy, obscureText: true, keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
                        decoration: const InputDecoration(labelText: 'Yeni PIN (5 haneli)')),
                      const SizedBox(height: 14),
                      TextField(key: const ValueKey('recovery-repeat'), controller: _repeatPin,
                        enabled: !_busy, obscureText: true, keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
                        decoration: const InputDecoration(labelText: 'Yeni PIN tekrar')),
                      const SizedBox(height: 8),
                      Text('Ardışık veya tekrarlı rakamlardan kaçının.',
                        style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 20),
                      FilledButton(key: const ValueKey('recovery-submit'), onPressed: _busy ? null : _submitRecovery,
                        child: Text(_busy ? 'Doğrulanıyor…' : 'Doğrula ve PIN’i Değiştir')),
                      TextButton(onPressed: _busy ? null : () => _toggleRecovery(false), child: const Text('Girişe Dön')),
                    ] else ...[
                    if (_verification == null) ...[
                      if (_rememberedUsername != null)
                        Text(_rememberedUsername!, key: const ValueKey('remembered-account'),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleMedium)
                      else
                        TextField(key: const ValueKey('remote-identifier'), controller: _identifier,
                          enabled: !_busy, autocorrect: false, decoration: const InputDecoration(labelText: 'Kullanıcı adı veya E-posta')),
                      const SizedBox(height: 12),
                      TextField(key: const ValueKey('remote-pin'), controller: _pin, enabled: !_busy,
                        obscureText: true, keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
                        decoration: const InputDecoration(labelText: 'PIN (5 haneli)')),
                    ] else if (_verification == RemoteVerificationKind.ownerTotp) ...[
                      const Text('Sahip doğrulaması gerekli.'),
                      if (!_identifier.text.contains('@'))
                        TextField(key: const ValueKey('remote-email'), controller: _email, enabled: !_busy,
                          keyboardType: TextInputType.emailAddress, autocorrect: false,
                          decoration: const InputDecoration(labelText: 'Sahip e-posta adresi')),
                      TextField(key: const ValueKey('remote-password'), controller: _password, enabled: !_busy,
                        obscureText: true, decoration: const InputDecoration(labelText: 'Şifre')),
                      TextField(key: const ValueKey('remote-totp'), controller: _totp, enabled: !_busy,
                        obscureText: true, keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                        decoration: const InputDecoration(labelText: 'Doğrulama kodu (6 haneli)')),
                    ] else if (_verification == RemoteVerificationKind.deviceConfirmation) ...[
                      const Text('Yeni cihaz onayı gerekli.'),
                      TextField(key: const ValueKey('device-confirmation-code'), controller: _deviceCode,
                        enabled: !_busy && widget.auth is WindowsDeviceConfirmation,
                        obscureText: true, keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                        decoration: const InputDecoration(labelText: 'Cihaz Onay Kodu (4 haneli)')),
                    ] else ...[
                      const Text('Yeni cihaz onayı gerekli. Güvenilir cihazdan onaylayın.'),
                    ],
                    const SizedBox(height: 16),
                    FilledButton(key: const ValueKey('remote-submit'), onPressed: _busy ? null : _submit,
                      child: Text(_busy ? 'Kontrol ediliyor…' : switch (_verification) {
                        RemoteVerificationKind.ownerTotp => 'Doğrula',
                        RemoteVerificationKind.deviceApproval => 'Onayı Kontrol Et',
                        RemoteVerificationKind.deviceConfirmation => 'Cihazı Onayla',
                        null => 'Giriş Yap',
                      })),
                    if (_verification != null)
                      TextButton(onPressed: _busy ? null : _cancel, child: const Text('Vazgeç')),
                    if (_verification == null && widget.auth is RemotePinRecovery)
                      TextButton(key: const ValueKey('recovery-open'), onPressed: _busy ? null : () => _toggleRecovery(true),
                        child: const Text('PIN Değiştir / PIN’imi Unuttum')),
                    ],
                    if (_message.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Semantics(
                        liveRegion: true,
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.errorContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(_message, key: const ValueKey('remote-auth-message'),
                            style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer)),
                        ),
                      ),
                    ],
                  ],
                  const SizedBox(height: 8),
                  const Text('Bu mod ana kasa oluşturmaz veya yerel verileri değiştirmez.', textAlign: TextAlign.center),
                ],
              ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
