/// The language of the app on this phone (owner 2026-12-22): chosen in
/// Ayarlar, before the sign-in, or in the pop-up of the first update.
library;

import 'dart:async';

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'style.dart';
import 'tr.dart';

const _storage = FlutterSecureStorage();
const _key = 'app_lang', _askedKey = 'app_lang_asked';

/// True once a language was chosen here. Only the real start of the app
/// ([loadAppLang]) can make it false.
final langChosen = ValueNotifier<bool>(true);

/// Reads the language of the signed-in person in the cloud, or saves [lang].
typedef LangServer = Future<String?> Function([String? lang]);
LangServer? _server;

int _asked = 0;
bool _saved = false;
Future<void> _loading = Future.value();

Future<void> loadAppLang() => _loading = _load();

/// Notifications arrive in the language of the person, so the cloud knows it:
/// the choice of this phone is saved, a new phone takes the saved one. Without
/// a connection the next start does it.
Future<void> syncAppLang(LangServer server) async {
  _server = server;
  try {
    await _loading;
    if (_saved) { await server(appLang.value.name); return; }
    final known = await server();
    final l = AppLang.values.where((l) => l.name == known).firstOrNull;
    if (l == null || _saved) return;
    await _keep(l);
  } catch (_) {}
}

Future<void> _load() async {
  try {
    final v = await _storage.read(key: _key);
    appLang.value = AppLang.values.where((l) => l.name == v).firstOrNull ?? AppLang.tr;
    _asked = int.tryParse(await _storage.read(key: _askedKey) ?? '') ?? 0;
    _saved = v != null;
    langChosen.value = _saved || _asked >= 3;
    redrawAll();
  } catch (_) {/* Turkish */}
}

Future<void> setAppLang(AppLang lang) async {
  await _keep(lang);
  try { await _server?.call(lang.name); } catch (_) {/* the next start saves it */}
}

Future<void> _keep(AppLang lang) async {
  appLang.value = lang;
  langChosen.value = true;
  redrawAll();
  _saved = true;
  try { await _storage.write(key: _key, value: lang.name); } catch (_) {}
}

/// The language of the phone itself, when the app has it.
AppLang phoneLang() {
  final code = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
  return AppLang.values.where((l) => l.name == code).firstOrNull ?? AppLang.tr;
}

/// Four buttons, each in its own language.
class LanguagePicker extends StatelessWidget {
  const LanguagePicker({super.key, required this.value, required this.onPick});
  final AppLang value;
  final ValueChanged<AppLang> onPick;

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    Widget cell(AppLang l) {
      final on = l == value;
      return Expanded(child: Padding(padding: const EdgeInsets.all(4), child: Material(
        color: on ? nc.heading : nc.heading.withValues(alpha: .07),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: on ? NohutStyle.gold : NohutStyle.gold.withValues(alpha: .35))),
        clipBehavior: Clip.antiAlias,
        child: InkWell(key: ValueKey('lang-${l.name}'), onTap: () { HapticFeedback.selectionClick(); onPick(l); },
          child: Semantics(selected: on, button: true, child: SizedBox(height: 48, child: Center(child: FittedBox(fit: BoxFit.scaleDown,
            child: Text('${l.label}¦', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5,
                color: on ? Theme.of(context).colorScheme.surface : nc.heading))))))))));
    }
    // The order stays the same in every language.
    return Directionality(textDirection: TextDirection.ltr, child: Column(mainAxisSize: MainAxisSize.min, children: [
      Row(children: [cell(AppLang.tr), cell(AppLang.en)]),
      Row(children: [cell(AppLang.fr), cell(AppLang.ar)]),
    ]));
  }
}

/// The card in Ayarlar.
class LanguageCard extends StatelessWidget {
  const LanguageCard({super.key});
  @override
  Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 10), child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(6, 0, 6, 6), child: Row(children: [
        Icon(Icons.translate, size: 20, color: context.nohut.heading), const SizedBox(width: 8),
        const Expanded(child: Text('Uygulama dili', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5))),
      ])),
      ValueListenableBuilder<AppLang>(valueListenable: appLang, builder: (_, l, _) => LanguagePicker(value: l, onPick: setAppLang)),
      Padding(padding: const EdgeInsets.fromLTRB(6, 6, 6, 0), child: Text('Bildirimler de bu dilde gelir.',
          style: TextStyle(color: context.nohut.muted, fontSize: 12.5))),
    ])));
}

/// Asks once after the update that brought the languages; "Daha sonra" asks
/// again at the next start, three times at most.
class LanguageOffer extends StatefulWidget {
  const LanguageOffer({super.key, required this.server, required this.child});
  final LangServer server;
  final Widget child;
  @override
  State<LanguageOffer> createState() => _LanguageOfferState();
}

class _LanguageOfferState extends State<LanguageOffer> {
  bool _open = false;
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    // Someone who chose on another phone is not asked again.
    _wait = Timer(const Duration(seconds: 4), _ready);
    unawaited(syncAppLang(widget.server).whenComplete(_ready));
  }
  @override
  void dispose() { _wait?.cancel(); langChosen.removeListener(_ask); super.dispose(); }

  void _ready() {
    _wait?.cancel();
    if (!mounted || _listening) return;
    _listening = true;
    langChosen.addListener(_ask);
    _ask();
  }
  bool _listening = false;

  void _ask() {
    if (langChosen.value || _open) return;
    _open = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final l = await showDialog<AppLang>(context: context, builder: (_) => const LanguageDialog());
      if (l != null) return setAppLang(l);
      langChosen.value = true;
      try { await _storage.write(key: _askedKey, value: '${++_asked}'); } catch (_) {}
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class LanguageDialog extends StatefulWidget {
  const LanguageDialog({super.key});
  @override
  State<LanguageDialog> createState() => _LanguageDialogState();
}

class _LanguageDialogState extends State<LanguageDialog> {
  late AppLang lang = phoneLang();

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    // Speaks the language that is picked, before it is applied.
    String t(String text) => tr(text, lang);
    return Directionality(textDirection: lang == AppLang.ar ? TextDirection.rtl : TextDirection.ltr, child: Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            decoration: const BoxDecoration(color: NohutStyle.green, border: Border(bottom: BorderSide(color: NohutStyle.gold, width: 2))),
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
            child: Column(children: [
              Image.asset('assets/nohut-logo.webp', height: 84),
              const SizedBox(height: 12),
              Text(t('Yeni güncelleme'), textAlign: TextAlign.center,
                  style: const TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 23, color: Colors.white)),
            ])),
          Padding(padding: const EdgeInsets.fromLTRB(18, 16, 18, 14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(t('Artık uygulamayı kendi dilinizde kullanabilirsiniz.'), textAlign: TextAlign.center,
                style: TextStyle(color: nc.ink, fontSize: 15.5, height: 1.35, fontWeight: FontWeight.w600)),
            const SizedBox(height: 14),
            LanguagePicker(value: lang, onPick: (l) => setState(() => lang = l)),
            const SizedBox(height: 14),
            FilledButton(key: const ValueKey('lang-ok'), onPressed: () => Navigator.pop(context, lang), child: Text(t('Kaydet'))),
            TextButton(key: const ValueKey('lang-later'), onPressed: () => Navigator.pop(context), child: Text(t('Daha sonra'))),
            Text(t('İstediğiniz zaman Ayarlar’dan değiştirebilirsiniz.'), textAlign: TextAlign.center,
                style: TextStyle(color: nc.muted, fontSize: 12.5)),
          ])),
        ])))));
  }
}
