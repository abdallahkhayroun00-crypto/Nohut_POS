import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ledger_ui.dart';
import 'nohut_ui.dart';
import 'notice.dart';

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
    super.dispose();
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
          child: Container(
            constraints: const BoxConstraints(maxWidth: 440),
            decoration: nohutCard(),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Image.asset('assets/brand/nohut-logo.webp', height: 76, semanticLabel: 'Nohut Falafel'),
                  const SizedBox(height: 16),
                  Text('Uzak Bilgisayar', textAlign: TextAlign.center,
                      style: Ledger.title(28)),
                  const SizedBox(height: 12),
                  const Text('İnternet üzerinden mevcut işletmenize bağlanın.', textAlign: TextAlign.center),
                  const SizedBox(height: 24),
                  if (widget.auth == null || widget.authenticatedBuilder == null) ...[
                    const NohutNote('Bulut girişi henüz etkin değil.', textKey: ValueKey('remote-unavailable')),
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
                      const NohutNote('Yeni cihaz onayı gerekli. Güvenilir cihazdan onaylayın.', tone: NoticeTone.info),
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
                    if (_message.isNotEmpty) ...[const SizedBox(height: 10), NohutNote(_message, tone: noticeToneOf(_message))],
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
