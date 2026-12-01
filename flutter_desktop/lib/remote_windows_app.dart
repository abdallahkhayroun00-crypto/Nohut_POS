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
    home: _RemoteLogin(auth: auth, authenticatedBuilder: authenticatedBuilder),
  );
}

class _RemoteLogin extends StatefulWidget {
  const _RemoteLogin({this.auth, this.authenticatedBuilder});
  final RemoteWindowsAuth? auth;
  final WidgetBuilder? authenticatedBuilder;
  @override
  State<_RemoteLogin> createState() => _RemoteLoginState();
}

class _RemoteLoginState extends State<_RemoteLogin> {
  final _identifier = TextEditingController();
  final _pin = TextEditingController();
  final _password = TextEditingController();
  final _email = TextEditingController();
  final _totp = TextEditingController();
  final _repeatPin = TextEditingController();
  bool _recovering = false;
  RemoteVerificationKind? _verification;
  bool _busy = false, _authenticated = false;
  String _message = '';

  @override
  void dispose() {
    _identifier.dispose();
    _pin.dispose();
    _password.dispose();
    _email.dispose();
    _totp.dispose();
    _repeatPin.dispose();
    super.dispose();
  }

  void _toggleRecovery(bool enabled) {
    if (_busy) return;
    _pin.clear();
    _repeatPin.clear();
    _password.clear();
    _email.clear();
    _totp.clear();
    setState(() { _recovering = enabled; _message = ''; _verification = null; });
  }

  Future<void> _submitRecovery() async {
    final auth = widget.auth;
    if (auth == null || auth is! RemotePinRecovery || _busy) return;
    final recovery = auth as RemotePinRecovery;
    if (!validRemoteIdentifier(_identifier.text) ||
        !validNewRemotePin(_pin.text) || _pin.text != _repeatPin.text ||
        _password.text.isEmpty || !validRemoteTotp(_totp.text) ||
        (!_identifier.text.contains('@') && !_email.text.trim().contains('@'))) {
      setState(() => _message = 'Sahip bilgilerini, 6 haneli doğrulama kodunu ve eşleşen güçlü 5 haneli yeni PIN girin.');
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
    if (auth == null || _busy || _authenticated) return;
    if (_verification == null &&
        (!validRemoteIdentifier(_identifier.text) || !validRemotePin(_pin.text))) {
      setState(() => _message = 'Kullanıcı adı veya e-posta ve 5 haneli PIN girin.');
      return;
    }
    if (_verification == RemoteVerificationKind.ownerTotp &&
        (_password.text.isEmpty || !validRemoteTotp(_totp.text))) {
      setState(() => _message = 'Şifre ve 6 haneli doğrulama kodunu girin.');
      return;
    }
    setState(() { _busy = true; _message = ''; });
    try {
      final result = switch (_verification) {
        RemoteVerificationKind.ownerTotp => await auth.verifyOwner(_password.text, _totp.text, email: _email.text.trim()),
        RemoteVerificationKind.deviceApproval => await auth.checkDeviceApproval(),
        null => await auth.login(_identifier.text.trim(), _pin.text),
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
    } catch (_) {
      if (mounted) setState(() => _message = 'Bulut bağlantısı kurulamadı.');
    } finally {
      if (mounted) {
        _pin.clear();
        _password.clear();
        _email.clear();
        _totp.clear();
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
        setState(() { _verification = null; _authenticated = false; _busy = false; _message = ''; });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_authenticated && widget.authenticatedBuilder != null) {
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
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.cloud_outlined, size: 56),
                  const SizedBox(height: 16),
                  Text('Uzak Bilgisayar', textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineMedium),
                  const SizedBox(height: 12),
                  const Text('İnternet üzerinden mevcut işletmenize bağlanın.', textAlign: TextAlign.center),
                  const SizedBox(height: 24),
                  if (widget.auth == null || widget.authenticatedBuilder == null) ...[
                    const Text('Bulut girişi henüz etkin değil.', key: ValueKey('remote-unavailable'), textAlign: TextAlign.center),
                  ] else ...[
                    if (_recovering) ...[
                      const Text('PIN Değiştir / PIN’imi Unuttum', textAlign: TextAlign.center),
                      TextField(key: const ValueKey('recovery-identifier'), controller: _identifier,
                        enabled: !_busy, autocorrect: false, decoration: const InputDecoration(labelText: 'Kullanıcı adı veya E-posta'),
                        onChanged: (_) => setState(() {})),
                      if (!_identifier.text.contains('@'))
                        TextField(key: const ValueKey('recovery-email'), controller: _email,
                          enabled: !_busy, autocorrect: false, decoration: const InputDecoration(labelText: 'Sahip e-posta adresi')),
                      TextField(key: const ValueKey('recovery-password'), controller: _password,
                        enabled: !_busy, obscureText: true, decoration: const InputDecoration(labelText: 'Sahip bulut şifresi')),
                      TextField(key: const ValueKey('recovery-totp'), controller: _totp,
                        enabled: !_busy, obscureText: true, keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                        decoration: const InputDecoration(labelText: 'Google Authenticator (6 hane)')),
                      TextField(key: const ValueKey('recovery-pin'), controller: _pin,
                        enabled: !_busy, obscureText: true, keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
                        decoration: const InputDecoration(labelText: 'Yeni PIN (5 haneli)')),
                      TextField(key: const ValueKey('recovery-repeat'), controller: _repeatPin,
                        enabled: !_busy, obscureText: true, keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
                        decoration: const InputDecoration(labelText: 'Yeni PIN tekrar')),
                      const SizedBox(height: 12),
                      FilledButton(key: const ValueKey('recovery-submit'), onPressed: _busy ? null : _submitRecovery,
                        child: Text(_busy ? 'Doğrulanıyor…' : 'Doğrula ve PIN’i Değiştir')),
                      TextButton(onPressed: _busy ? null : () => _toggleRecovery(false), child: const Text('Girişe Dön')),
                    ] else ...[
                    if (_verification == null) ...[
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
                    ] else ...[
                      const Text('Yeni cihaz onayı gerekli. Güvenilir cihazdan onaylayın.'),
                    ],
                    const SizedBox(height: 16),
                    FilledButton(key: const ValueKey('remote-submit'), onPressed: _busy ? null : _submit,
                      child: Text(_busy ? 'Kontrol ediliyor…' : switch (_verification) {
                        RemoteVerificationKind.ownerTotp => 'Doğrula',
                        RemoteVerificationKind.deviceApproval => 'Onayı Kontrol Et',
                        null => 'Giriş Yap',
                      })),
                    if (_verification != null)
                      TextButton(onPressed: _busy ? null : _cancel, child: const Text('Vazgeç')),
                    if (_verification == null && widget.auth is RemotePinRecovery)
                      TextButton(key: const ValueKey('recovery-open'), onPressed: _busy ? null : () => _toggleRecovery(true),
                        child: const Text('PIN Değiştir / PIN’imi Unuttum')),
                    ],
                    if (_message.isNotEmpty) Text(_message, textAlign: TextAlign.center),
                  ],
                  const SizedBox(height: 8),
                  const Text('Bu mod ana kasa oluşturmaz veya yerel verileri değiştirmez.', textAlign: TextAlign.center),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
