import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'style.dart';

/// Restaurant browser sign-in (owner 2026-12-18): one address for everyone,
/// three short cards — who are you? (Personel / Yönetici) → username → PIN.
typedef WebLogin = Future<void> Function(String username, String pin);

/// Checks the username before the PIN step: an error stops there, a note is
/// shown on the PIN step. `unknown` means the name is not registered: the
/// sign-in stops with an error and offers an explicit "Yeni hesap iste".
typedef WebCheckUser = Future<({String? error, String? note, bool unknown})> Function(String username);

class WebSignIn extends StatefulWidget {
  const WebSignIn({super.key, required this.role, required this.login, required this.onRole, this.askRole = true, this.cloud = false, this.checkUser});

  final WebCheckUser? checkUser;

  /// Cloud-only Android app: works anywhere, no Wi-Fi / home-screen hints.
  final bool cloud;

  /// 'personel' or 'yonetici': the app that is loaded now.
  final String role;
  final WebLogin login;

  /// Switches the app behind this card (keeps the typed username).
  final void Function(String role, String username) onRole;
  final bool askRole;
  static String carriedUsername = '';

  @override
  State<WebSignIn> createState() => _WebSignInState();
}

class _WebSignInState extends State<WebSignIn> {
  late int step = widget.askRole ? 0 : 1;
  final user = TextEditingController(text: WebSignIn.carriedUsername);
  final pin = TextEditingController();
  final userFocus = FocusNode(), pinFocus = FocusNode();
  bool busy = false, unknown = false;
  String? error, note;

  @override
  void dispose() {
    user.dispose();
    pin.dispose();
    userFocus.dispose();
    pinFocus.dispose();
    super.dispose();
  }

  void _pick(String role) {
    if (role != widget.role) {
      widget.onRole(role, user.text);
      return;
    }
    setState(() {
      step = 1;
      error = null;
    });
    userFocus.requestFocus();
  }

  Future<void> _next() async {
    if (busy) return;
    if (user.text.trim().length < 3) {
      setState(() => error = 'Kullanıcı adınızı yazın.');
      return;
    }
    String? hint;
    final check = widget.checkUser;
    if (check != null) {
      setState(() {
        busy = true;
        error = null;
      });
      final r = await check(user.text.trim());
      if (!mounted) return;
      setState(() {
        busy = false;
        unknown = r.unknown;
      });
      if (r.error != null) {
        HapticFeedback.heavyImpact();
        setState(() => error = r.error);
        userFocus.requestFocus();
        return;
      }
      hint = r.note;
    }
    setState(() {
      step = 2;
      error = null;
      note = hint;
    });
    pinFocus.requestFocus();
  }

  /// Explicit new account: the typed name is not registered, so the PIN set
  /// now waits for approval on Nohut POS or a Yönetici phone.
  void _requestNew() {
    setState(() {
      unknown = false;
      step = 2;
      error = null;
      note = 'Yeni hesap: “${user.text.trim()}” için 5 haneli bir PIN belirleyin. '
          'Giriş, Nohut POS’ta veya yönetici telefonunda onaylanınca açılır.';
    });
    pinFocus.requestFocus();
  }

  Future<void> _submit() async {
    if (busy) return;
    if (!RegExp(r'^[0-9]{5}$').hasMatch(pin.text)) {
      setState(() => error = '5 haneli PIN’inizi girin.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.login(user.text.trim(), pin.text);
      WebSignIn.carriedUsername = '';
    } on FormatException catch (e) {
      HapticFeedback.heavyImpact();
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => error = widget.cloud
            ? 'Sunucuya ulaşılamadı. İnternet bağlantınızı kontrol edin.'
            : 'Restoran bilgisayarına ulaşılamadı. Aynı Wi-Fi’de olduğunuzu kontrol edin.');
      }
    } finally {
      if (mounted) {
        pin.clear();
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final scheme = Theme.of(context).colorScheme;
    final owner = widget.role == 'yonetici';
    Widget card(int index, String title, Widget child) {
      final active = step == index, done = step > index;
      return AnimatedOpacity(
        duration: const Duration(milliseconds: 150),
        opacity: index > step ? .45 : 1,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                CircleAvatar(
                  radius: 13,
                  backgroundColor: done || active ? scheme.primary : nc.muted.withValues(alpha: .25),
                  child: done
                      ? Icon(Icons.check, size: 16, color: scheme.onPrimary)
                      : Text('${index + 1}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: scheme.onPrimary)),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
                if (done)
                  TextButton(
                    onPressed: busy ? null : () => setState(() { step = index; error = null; }),
                    child: const Text('Değiştir'),
                  ),
              ]),
              if (active) ...[const SizedBox(height: 12), child],
              if (done && index == 0)
                Padding(padding: const EdgeInsets.only(left: 36, top: 4), child: Text(owner ? 'Yönetici' : 'Personel', style: TextStyle(color: nc.muted))),
              if (done && index == 1)
                Padding(padding: const EdgeInsets.only(left: 36, top: 4), child: Text(user.text.trim(), style: TextStyle(color: nc.muted))),
            ]),
          ),
        ),
      );
    }

    Widget roleButton(String role, IconData icon, String label, String hint) {
      final selected = widget.role == role && step > 0;
      return OutlinedButton(
        key: ValueKey('web-role-$role'),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
          side: BorderSide(color: selected ? scheme.primary : nc.muted.withValues(alpha: .4), width: selected ? 2 : 1),
        ),
        onPressed: () => _pick(role),
        child: Column(children: [
          Icon(icon, size: 30),
          const SizedBox(height: 6),
          Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          Text(hint, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: nc.muted)),
        ]),
      );
    }

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 20, 16, 24), children: [
              NohutBrandHeader(subtitle: widget.cloud ? 'Personel ve yönetim' : 'Restoran girişi'),
              const SizedBox(height: 18),
              card(0, 'Kim olarak giriyorsunuz?', Row(children: [
                Expanded(child: roleButton('personel', Icons.badge_outlined, 'Personel', 'Sipariş, masa, mesai')),
                const SizedBox(width: 10),
                Expanded(child: roleButton('yonetici', Icons.admin_panel_settings_outlined, 'Yönetici', 'Yönetim + sipariş')),
              ])),
              card(1, 'Kullanıcı adı', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TextField(
                  key: const ValueKey('web-user'),
                  controller: user,
                  focusNode: userFocus,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.next,
                  onChanged: (_) { if (unknown) setState(() => unknown = false); },
                  onSubmitted: (_) => _next(),
                  decoration: const InputDecoration(labelText: 'Kullanıcı adı', prefixIcon: Icon(Icons.person_outline)),
                ),
                const SizedBox(height: 10),
                FilledButton(key: const ValueKey('web-next'), onPressed: busy ? null : _next, child: const Text('Devam')),
                if (busy && step == 1) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
                if (unknown && !busy)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: TextButton.icon(
                      key: const ValueKey('web-new-account'),
                      onPressed: _requestNew,
                      icon: const Icon(Icons.person_add_alt_1_outlined),
                      label: const Text('Yeni hesap iste'),
                    ),
                  ),
              ])),
              card(2, 'PIN', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (note != null)
                  Padding(
                    key: const ValueKey('web-user-note'),
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(note!, style: TextStyle(color: scheme.tertiary, fontWeight: FontWeight.w600)),
                  ),
                TextField(
                  key: const ValueKey('web-pin'),
                  controller: pin,
                  focusNode: pinFocus,
                  obscureText: true,
                  maxLength: 5,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onSubmitted: (_) => _submit(),
                  decoration: const InputDecoration(labelText: 'PIN (5 hane)', prefixIcon: Icon(Icons.lock_outline), counterText: ''),
                ),
                const SizedBox(height: 4),
                FilledButton.icon(
                  key: const ValueKey('web-submit'),
                  onPressed: busy ? null : _submit,
                  icon: const Icon(Icons.login),
                  label: const Text('Giriş Yap'),
                ),
                if (busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
              ])),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                  child: Text(error!, style: TextStyle(color: scheme.error, fontWeight: FontWeight.w700)),
                ),
              const SizedBox(height: 12),
              if (!widget.cloud) ...[const AddToHomeScreenTile(), const SizedBox(height: 8)],
              Text(
                widget.cloud
                    ? 'İnternet olan her yerden çalışır. İlk girişte Nohut POS’ta veya yönetici telefonunda onay istenir.'
                    : 'Telefon ve Windows POS aynı restoran Wi-Fi ağında olmalıdır. Adres: nohut.local:8787',
                textAlign: TextAlign.center,
                style: TextStyle(color: nc.muted, fontSize: 12),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// "Ana ekrana ekle" help for the browser app (iPhone: Safari Paylaş menüsü,
/// Android: Chrome ⋮ menüsü). Browsers do not allow a button to do it on a
/// plain http Wi-Fi address, so it shows the two taps.
class AddToHomeScreenTile extends StatelessWidget {
  const AddToHomeScreenTile({super.key});

  static void show(BuildContext context) {
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Ana ekrana ekle', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
            const SizedBox(height: 12),
            if (ios) ...const [
              _Step(n: 1, icon: Icons.ios_share, text: 'Safari’de alttaki Paylaş düğmesine dokunun.'),
              _Step(n: 2, icon: Icons.add_box_outlined, text: '“Ana Ekrana Ekle”yi seçin, sonra “Ekle”.'),
            ] else ...const [
              _Step(n: 1, icon: Icons.more_vert, text: 'Chrome’da sağ üstteki ⋮ menüsüne dokunun.'),
              _Step(n: 2, icon: Icons.add_to_home_screen, text: '“Ana ekrana ekle”yi seçin, sonra “Ekle”.'),
            ],
            const SizedBox(height: 8),
            const Text('Simge, uygulama gibi açılır ve adres (nohut.local) değişmez. '
                'Bildirimler uygulama açıkken ekranda çıkar; kilit ekranı bildirimi için Android’de Nohut Personel uygulamasını kullanın.',
                style: TextStyle(fontSize: 13)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        key: const ValueKey('web-add-home'),
        onPressed: () => show(context),
        icon: const Icon(Icons.add_to_home_screen),
        label: const Text('Ana ekrana ekle'),
      );
}

class _Step extends StatelessWidget {
  const _Step({required this.n, required this.icon, required this.text});
  final int n;
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          CircleAvatar(radius: 12, child: Text('$n', style: const TextStyle(fontSize: 12))),
          const SizedBox(width: 10),
          Icon(icon, size: 22),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ]),
      );
}
