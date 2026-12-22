import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_lang.dart';
import 'tr.dart';
import 'pin_pad.dart';
import 'sign_in_people.dart';
import 'style.dart';

/// Restaurant browser sign-in (owner 2026-12-18): one address for everyone,
/// three short steps, who are you? (Personel / Yönetici) → username → PIN.
typedef WebLogin = Future<void> Function(String username, String pin);

/// Checks the username before the PIN step: an error stops there, a note is
/// shown on the PIN step. `unknown` means the name is not registered: the
/// sign-in stops with an error and offers an explicit "Yeni hesap iste".
typedef WebCheckUser = Future<({String? error, String? note, bool unknown})> Function(String username);

class WebSignIn extends StatefulWidget {
  const WebSignIn({super.key, required this.role, required this.login, required this.onRole, this.askRole = true, this.cloud = false, this.checkUser, this.people});

  /// Who can sign in on this side: tap the photo, then the PIN.
  final Stream<List<SignInPerson>> Function()? people;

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
  final userFocus = FocusNode();
  bool busy = false, unknown = false;
  List<SignInPerson> people = const [];
  SignInPerson? person;
  late bool asking = widget.people != null, typing = widget.people == null || WebSignIn.carriedUsername.isNotEmpty;
  StreamSubscription<List<SignInPerson>>? _people;
  String? error, note;

  @override
  void initState() {
    super.initState();
    _people = widget.people?.call().listen((p) {
      if (mounted) setState(() { people = p; asking = asking && p.isEmpty; });
    }, onDone: () { if (mounted) setState(() { asking = false; if (people.isEmpty) typing = true; }); });
  }

  void _pickPerson(SignInPerson p) => setState(() {
    person = p;
    user.text = p.username;
    step = 2;
    error = note = null;
  });

  @override
  void dispose() {
    unawaited(_people?.cancel());
    user.dispose();
    pin.dispose();
    userFocus.dispose();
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
    if (typing) userFocus.requestFocus();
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

  void _back() => setState(() {
    if (person != null) user.clear();
    if (step == 1 && typing && people.isNotEmpty) { typing = false; } else { step--; }
    person = null; error = null; note = null; unknown = false; pin.clear();
  });

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final scheme = Theme.of(context).colorScheme;
    Widget roleButton(String role, IconData icon, String label, String hint) => Expanded(child: Material(
      color: nc.heading.withValues(alpha: .07),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: NohutStyle.gold.withValues(alpha: .55))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(key: ValueKey('web-role-$role'), onTap: () => _pick(role), child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 10),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 38, color: nc.heading),
          const SizedBox(height: 10),
          Text(label, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: nc.heading)),
          const SizedBox(height: 2),
          Text(hint, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: nc.muted)),
        ])))));

    final who = widget.role == 'yonetici' ? 'Yönetici' : tr('Personel¦kişi');
    final (title, help) = switch (step) {
      0 => ('Hoş geldiniz', 'Kim olarak giriyorsunuz?'),
      1 when !typing => ('Siz kimsiniz?', '$who girişi · fotoğrafınıza dokunun'),
      1 => ('Kullanıcı adınız', '$who girişi'),
      _ => (person?.name ?? user.text.trim(), '$who · PIN’inizi girin'),
    };
    return SignInFrame(onBack: step == 0 || busy ? null : _back, children: [
      if (step != 1 || typing) SignInPicture(size: step == 2 ? (person == null ? 88 : 116) : 128,
          photo: person?.photo, name: person?.name ?? '', letter: person != null),
      const SizedBox(height: 14),
      if (step < 2) Text('Nohut Falafel', textAlign: TextAlign.center,
          style: TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 16, color: nc.muted)),
      Text(title, textAlign: TextAlign.center, style: TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 28, color: nc.heading)),
      const SizedBox(height: 2),
      Text(help, textAlign: TextAlign.center, style: TextStyle(color: nc.muted, fontSize: 15)),
      if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, key: const ValueKey('web-error'),
          textAlign: TextAlign.center, style: TextStyle(color: scheme.error, fontWeight: FontWeight.w700))),
      const SizedBox(height: 22),
      if (step == 0) Row(children: [
        roleButton('personel', Icons.badge_outlined, 'Personel', 'Sipariş, masa, mesai'),
        const SizedBox(width: 12),
        roleButton('yonetici', Icons.admin_panel_settings_outlined, 'Yönetici', 'Yönetim ve sipariş'),
      ]),
      if (step == 0) Padding(padding: const EdgeInsets.only(top: 18), child: ValueListenableBuilder<AppLang>(valueListenable: appLang,
          builder: (_, l, _) => LanguagePicker(value: l, onPick: setAppLang))),
      if (step == 1 && !typing) ...[
        if (asking) const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator())),
        PeoplePicker(people: people, onPick: _pickPerson),
        const SizedBox(height: 18),
        TextButton.icon(key: const ValueKey('type-username'), icon: const Icon(Icons.keyboard_outlined),
            onPressed: () => setState(() { typing = true; error = null; }), label: const Text('Kullanıcı adı yaz / yeni hesap')),
      ],
      if (step == 1 && typing) ...[
        TextField(
          key: const ValueKey('web-user'),
          controller: user,
          focusNode: userFocus,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          textInputAction: TextInputAction.next,
          onChanged: (_) { if (unknown) setState(() => unknown = false); },
          onSubmitted: (_) => _next(),
          decoration: const InputDecoration(hintText: 'Kullanıcı adı'),
        ),
        const SizedBox(height: 14),
        FilledButton(key: const ValueKey('web-next'), onPressed: busy ? null : _next, child: const Text('Devam')),
        if (busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
        if (unknown && !busy) TextButton.icon(
          key: const ValueKey('web-new-account'),
          onPressed: _requestNew,
          icon: const Icon(Icons.person_add_alt_1_outlined),
          label: const Text('Yeni hesap iste')),
      ],
      if (step == 2) ...[
        if (note != null) Padding(
          key: const ValueKey('web-user-note'),
          padding: const EdgeInsets.only(bottom: 14),
          child: Text(note!, textAlign: TextAlign.center, style: TextStyle(color: scheme.tertiary, fontWeight: FontWeight.w600))),
        PinPad(key: const ValueKey('web-pin'), controller: pin, busy: busy, onDone: _submit,
            visible: note?.startsWith('Yeni hesap') ?? false),
      ],
      if (step < 2) ...[
        const SizedBox(height: 26),
        if (!widget.cloud) ...[const AddToHomeScreenTile(), const SizedBox(height: 10)],
        Text(
          widget.cloud
              ? 'İnternet olan her yerden çalışır. İlk girişte Nohut POS’ta veya yönetici telefonunda onay istenir.'
              : 'Telefon ve Windows POS aynı restoran Wi-Fi ağında olmalıdır. Adres: nohut.local:8787',
          textAlign: TextAlign.center,
          style: TextStyle(color: nc.muted, fontSize: 12.5)),
      ],
    ]);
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
