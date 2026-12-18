import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'activation_page.dart';
import 'pos_api.dart';
import 'style.dart';

/// First sign-in on a phone: find the laptop on the Wi-Fi by itself, then
/// username + 5-digit PIN. No QR, no pairing code, no password. Signing in
/// also registers this phone with the laptop (revocable per device).
class PairPage extends StatefulWidget {
  const PairPage({super.key, required this.controller, required this.onPaired});
  final PersonelController controller;
  final VoidCallback onPaired;

  @override
  State<PairPage> createState() => _PairPageState();
}

class _PairPageState extends State<PairPage> {
  final user = TextEditingController();
  final pin = TextEditingController();
  final address = TextEditingController();
  Uri? url;
  bool searching = false;
  bool submitting = false;
  String? error;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    user.dispose();
    pin.dispose();
    address.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() { searching = true; error = null; });
    final found = await widget.controller.api.findServer();
    if (!mounted) return;
    setState(() {
      searching = false;
      if (found != null) {
        url = found;
        address.text = found.toString();
      }
    });
  }

  Uri? get _target => NohutApi.normalizeQr(address.text) ?? url;

  bool get _cloudFallback => _target == null && widget.controller.api.cloud != null;

  Future<void> _signIn() async {
    final next = _target;
    if (next == null && !_cloudFallback) {
      setState(() => error = 'Restoran bilgisayarı bulunamadı. Aynı Wi-Fi’de olun veya adresi elle girin.');
      return;
    }
    if (user.text.trim().length < 3 || !RegExp(r'^[0-9]{5}$').hasMatch(pin.text)) {
      setState(() => error = 'Kullanıcı adınızı ve 5 haneli PIN’inizi girin.');
      return;
    }
    setState(() { submitting = true; error = null; });
    final api = widget.controller.api;
    try {
      if (next == null) {
        // Away from the restaurant Wi-Fi: same username + PIN, through the cloud.
        await api.cloud!.login(user.text, pin.text);
      } else {
        api.useServer(next);
        await api.login(user.text, pin.text);
      }
      await widget.controller.refresh();
      HapticFeedback.lightImpact();
      if (!mounted) return;
      widget.onPaired();
    } on FormatException catch (e) {
      HapticFeedback.heavyImpact();
      if (!api.paired) api.host = null;
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (!api.paired) api.host = null;
      if (mounted) setState(() => error = 'Restoran bilgisayarına ulaşılamadı.');
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  Future<void> _activate() async {
    final next = _target;
    if (next == null && !_cloudFallback) {
      setState(() => error = 'Önce restoran bilgisayarını bulun.');
      return;
    }
    final api = widget.controller.api;
    if (next != null) api.useServer(next);
    final ok = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => ActivationPage(api: api, cloudOnly: next == null)));
    if (ok == true && mounted) {
      await widget.controller.refresh();
      if (mounted) widget.onPaired();
    } else if (!api.paired) {
      api.host = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final nc = context.nohut;
    final found = _target;
    return Scaffold(
      appBar: AppBar(title: const Text('Nohut Personel')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: EdgeInsets.symmetric(horizontal: width < 400 ? 16 : 24, vertical: 16),
            children: [
              const NohutBrandHeader(subtitle: 'Kullanıcı adı ve PIN ile giriş'),
              const SizedBox(height: 18),
              Card(child: Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 16), child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  if (searching)
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  else
                    Icon(found != null ? Icons.check_circle : Icons.wifi_find, size: 18,
                        color: found != null ? nc.heading : nc.muted),
                  const SizedBox(width: 8),
                  Expanded(child: Text(
                    searching ? 'Restoran bilgisayarı aranıyor…'
                        : found != null ? 'Bilgisayar bulundu · ${found.host}'
                        : _cloudFallback ? 'Restoran Wi-Fi’sinde değilsiniz · bulut üzerinden girilecek'
                        : 'Bilgisayar bulunamadı',
                    key: const ValueKey('pair-found'),
                    style: TextStyle(color: found != null ? nc.heading : nc.muted, fontWeight: FontWeight.w700))),
                  TextButton(onPressed: searching ? null : _search, child: const Text('Yeniden Ara')),
                ]),
                Theme(data: Theme.of(context).copyWith(dividerColor: Colors.transparent), child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 4),
                  title: Text('Bulunamazsa adresi elle girin',
                    style: TextStyle(fontSize: 13.5, color: nc.muted, fontWeight: FontWeight.w600)),
                  children: [
                    TextField(
                      key: const ValueKey('pair-address'),
                      controller: address,
                      autocorrect: false,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'Bilgisayar adresi',
                        hintText: 'http://192.168.1.10:8787',
                        prefixIcon: Icon(Icons.wifi),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                )),
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('pair-user'),
                  controller: user,
                  autocorrect: false,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [AutofillHints.username],
                  decoration: const InputDecoration(
                    labelText: 'Kullanıcı adı', prefixIcon: Icon(Icons.person_outline)),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('pair-pin'),
                  controller: pin,
                  obscureText: true,
                  maxLength: 5,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  style: const TextStyle(letterSpacing: 6, fontWeight: FontWeight.w800, fontSize: 18),
                  onSubmitted: (_) => _signIn(),
                  decoration: const InputDecoration(
                    labelText: 'PIN (5 hane)',
                    prefixIcon: Icon(Icons.lock_outline),
                    counterText: '',
                  ),
                ),
              ]))),
              if (error != null)
                Padding(padding: const EdgeInsets.only(top: 10),
                  child: Text(error!, key: const ValueKey('pair-error'),
                    style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w600))),
              const SizedBox(height: 14),
              FilledButton.icon(
                key: const ValueKey('pair-submit'),
                onPressed: submitting ? null : _signIn,
                icon: submitting
                    ? const SizedBox(width: 17, height: 17,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.login),
                label: const Text('Giriş Yap'),
              ),
              const SizedBox(height: 6),
              TextButton.icon(
                key: const ValueKey('open-activation'),
                onPressed: submitting ? null : _activate,
                icon: const Icon(Icons.key_outlined),
                label: const Text('İlk kez mi? Aktivasyon kodum var'),
              ),
              // Restaurant browser: the owner opens the Yönetim app (same PC).
              if (kIsWeb)
                TextButton.icon(
                  key: const ValueKey('open-yonetim-web'),
                  onPressed: () => launchUrl(Uri.parse('/yonetim-app/'), webOnlyWindowName: '_self'),
                  icon: const Icon(Icons.admin_panel_settings_outlined),
                  label: const Text('İşletme sahibi misiniz? Yönetim girişi'),
                ),
              const SizedBox(height: 12),
              Text('Telefon ve Windows POS aynı restoran Wi-Fi ağında olmalıdır; internet gerekmez. '
                'Gün içinde uygulama kilitlenirse yalnızca PIN’inizi girersiniz.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: nc.muted, height: 1.4)),
            ],
          ),
        ),
      ),
    );
  }
}
