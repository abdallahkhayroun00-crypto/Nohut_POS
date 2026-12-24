/// Notifications of the APK (owner 2026-12-22): makes sure Android lets Nohut
/// notify and keep working in the background, and keeps the background
/// service on while this person is alerted.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'tr.dart';
import 'cloud_link.dart';
import 'heard_reviews.dart';
import 'pos_api.dart' show StaffNotifications;
import 'desk.dart' show onComputer;
import 'style.dart';
import 'web_push.dart' as push;

typedef AlertStatus = ({bool allowed, bool battery, String maker});

class PhoneAlerts {
  PhoneAlerts({this.available = !kIsWeb});
  static final instance = PhoneAlerts();
  static const channel = MethodChannel('nohut/alerts');
  /// The browser app has its own switch (Web Push).
  final bool available;
  final phone = StaffNotifications();

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      phone.plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  /// Null: not an Android phone, nothing to ask.
  Future<AlertStatus?> status() async {
    if (!available) return null;
    try {
      final s = await channel.invokeMapMethod<String, Object?>('status');
      if (s == null) return null;
      return (allowed: await _android?.areNotificationsEnabled() ?? true, battery: s['battery'] == true, maker: '${s['maker'] ?? ''}');
    } catch (_) {
      return null;
    }
  }

  Future<void> allow() async {
    final ok = await _android?.requestNotificationsPermission();
    // Refused before: Android no longer asks, only its settings page helps.
    if (ok != true) await _do('openNotificationSettings');
  }

  Future<void> allowBattery() => _do('askBattery');
  Future<void> openAppSettings() => _do('openAppSettings');
  Future<void> keepRunning(bool on) async {
    if (available) on ? await _do('start', [tr('Nohut bildirimleri açık'), tr('Yeni sipariş ve haberler telefonunuza gelir.'), tr('Arka planda çalışma')]) : await _do('stop');
  }

  Future<void> test() async {
    if (!phone.initialized) await phone.init();
    await phone.feedEvent({'id': 'test-${DateTime.now().millisecondsSinceEpoch}',
      'title': 'Deneme bildirimi', 'body': 'Bildirimler bu telefona geliyor.'});
  }

  static Future<void> _do(String method, [Object? args]) async {
    try {
      await channel.invokeMethod<void>(method, args);
    } catch (_) {}
  }

  /// Phones that also stop apps by a switch of their own.
  static bool autoStart(String maker) => const ['xiaomi', 'redmi', 'poco', 'huawei', 'honor', 'oppo',
    'realme', 'vivo', 'oneplus', 'tecno', 'infinix'].any(maker.contains);
}

/// Notifications of the browser app (iPhone and Android), owner 2026-12-22:
/// the state is checked every time the app is opened, asked again from the
/// bar or Ayarlar, and this browser is linked to the signed-in session.
class WebAlerts {
  WebAlerts({this.available = kIsWeb, this.state = push.webPushState, this.ask = push.webPushAsk,
    this.subscribe = push.webPushSubscribe, this.test = push.webPushTest, this.ios = push.webPushIos});
  static final instance = WebAlerts();
  final bool available;
  final String Function() state;
  final Future<String> Function() ask;
  final Future<String> Function(String key) subscribe;
  final Future<void> Function(String title, String body) test;
  final bool Function() ios;

  Future<bool> connect(CloudLink link) async {
    try {
      await link.savePush(await subscribe(await link.pushKey()));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Straight from a tap (iPhone rule). True: notifications will arrive.
  Future<bool> enable(CloudLink link) async => await ask() == 'granted' && await connect(link);

  /// What only the person can do now; null when a tap on "Aç" is enough.
  String? steps() => switch (state()) {
    'install' => 'iPhone bildirimi yalnız ana ekrandaki uygulamaya verir: Paylaş › Ana Ekrana Ekle, sonra Nohut’u oradan açın.',
    'denied' when ios() => 'İzin daha önce reddedilmiş; iPhone ikinci kez sormaz. iPhone Ayarlar › Bildirimler › Nohut › '
        '“Bildirimlere İzin Ver”i açın, sonra buraya dönün.',
    'denied' when onComputer => 'İzin daha önce reddedilmiş; tarayıcı ikinci kez sormaz. Adres çubuğunun solundaki simgeye basın › '
        'Bildirimler › İzin ver, sonra sayfayı yenileyin. Windows’ta Ayarlar › Sistem › Bildirimler de açık olmalı.',
    'denied' => 'İzin daha önce reddedilmiş; tarayıcı ikinci kez sormaz. Nohut simgesine basılı tutun › Uygulama bilgileri › '
        'Bildirimler’i açın (tarayıcıda: adres çubuğundaki simge › İzinler › Bildirimler), sonra buraya dönün.',
    'unsupported' => 'Bu tarayıcı bildirim göndermeyi desteklemiyor.',
    _ => null,
  };
}

/// The signed-in app with a bar on top while a permission is missing.
class WithPhoneAlerts extends StatefulWidget {
  const WithPhoneAlerts({super.key, required this.link, required this.always, required this.child, this.alerts, this.web});
  final CloudLink link;
  final WebAlerts? web;
  /// Yönetici: alerted all the time. Personel: while Varım is on.
  final bool always;
  final Widget child;
  final PhoneAlerts? alerts;
  @override
  State<WithPhoneAlerts> createState() => _WithPhoneAlertsState();
}

class _WithPhoneAlertsState extends State<WithPhoneAlerts> with WidgetsBindingObserver {
  PhoneAlerts get alerts => widget.alerts ?? PhoneAlerts.instance;
  WebAlerts get web => widget.web ?? WebAlerts.instance;
  AlertStatus? _status;
  String _webState = 'granted';
  bool _later = false, _steps = false;
  bool? _running;
  late final _heard = HeardSender(widget.link);

  @override
  void initState() {
    super.initState();
    if (web.available) {
      WidgetsBinding.instance.addObserver(this);
      _webState = web.state();
      // Every sign-in is a new session: link this browser to it again.
      if (_webState == 'granted') unawaited(web.connect(widget.link));
      return;
    }
    if (!alerts.available) return;
    _heard.start();
    WidgetsBinding.instance.addObserver(this);
    widget.link.presence.addListener(_service);
    appLang.addListener(_language);
    unawaited(_check());
  }

  @override
  void dispose() {
    if (web.available) {
      WidgetsBinding.instance.removeObserver(this);
    } else if (alerts.available) {
      _heard.stop();
      WidgetsBinding.instance.removeObserver(this);
      widget.link.presence.removeListener(_service);
      appLang.removeListener(_language);
      unawaited(alerts.keepRunning(false)); // Çıkış
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _check() async {
    if (web.available) {
      final now = web.state();
      if (now == _webState) return;
      if (now == 'granted') unawaited(web.connect(widget.link));
      return setState(() => _webState = now);
    }
    final s = await alerts.status();
    if (!mounted) return;
    setState(() => _status = s);
    _service();
  }

  /// The lasting notification says it in the new language.
  void _language() { if (_running == true) unawaited(alerts.keepRunning(true)); }

  void _service() {
    final p = widget.link.presence.value;
    final on = (_status?.allowed ?? false) && (widget.always || (p != null && (p.always || p.on)));
    if (_running == on) return;
    _running = on;
    unawaited(alerts.keepRunning(on));
  }

  @override
  Widget build(BuildContext context) {
    final s = web.available ? (allowed: false, battery: true, maker: '') : _status;
    final bar = s != null && !_later && (web.available ? const {'default', 'denied', 'install'}.contains(_webState) : !(s.allowed && s.battery));
    final colors = NohutStyle.theme.colorScheme;
    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Column(children: [
        // Always the same tree, so the app below is never rebuilt from zero.
        if (bar) Theme(
          data: NohutStyle.theme,
          child: Material(
            color: colors.primaryContainer,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 8, 6),
                child: Column(mainAxisSize: MainAxisSize.min, children: [Row(children: [
                  Icon(s.allowed ? Icons.battery_alert_outlined : Icons.notifications_off_outlined, color: colors.onPrimaryContainer),
                  const SizedBox(width: 10),
                  Expanded(child: Text(
                    s.allowed ? 'Uygulama kapalıyken de bildirim gelsin' : 'Bildirimler kapalı',
                    key: const ValueKey('alerts-bar'),
                    style: TextStyle(color: colors.onPrimaryContainer, fontWeight: FontWeight.w700))),
                  TextButton(key: const ValueKey('alerts-later'),
                      onPressed: () => setState(() => _later = true), child: const Text('Sonra')),
                  FilledButton(key: const ValueKey('alerts-allow'), onPressed: () async {
                    if (web.available) {
                      final steps = web.steps();
                      if (steps == null) {
                        await web.enable(widget.link);
                      } else {
                        setState(() => _steps = !_steps);
                      }
                      return _check();
                    }
                    s.allowed ? await alerts.allowBattery() : await alerts.allow();
                    await _check();
                  }, child: Text(web.available && web.steps() != null ? 'Nasıl?' : s.allowed ? 'İzin ver' : 'Aç')),
                ]),
                if (_steps && web.available) Padding(padding: const EdgeInsetsDirectional.fromSTEB(2, 0, 8, 6), child: Text(web.steps() ?? '',
                    key: const ValueKey('alerts-steps'), style: TextStyle(color: colors.onPrimaryContainer, height: 1.35))),
                ]),
              ),
            ),
          ),
        ),
        Expanded(key: const ValueKey('app'), child: MediaQuery.removePadding(context: context, removeTop: bar, child: widget.child)),
      ]),
    );
  }
}

/// Ayarlar › Bildirimler: is it on, turn it on, try it. APK and browser app.
class AlertSettings extends StatefulWidget {
  const AlertSettings({super.key, this.link, this.alerts, this.web});
  final CloudLink? link;
  final WebAlerts? web;
  final PhoneAlerts? alerts;
  @override
  State<AlertSettings> createState() => _AlertSettingsState();
}

class _AlertSettingsState extends State<AlertSettings> with WidgetsBindingObserver {
  PhoneAlerts get alerts => widget.alerts ?? PhoneAlerts.instance;
  WebAlerts get web => widget.web ?? WebAlerts.instance;
  AlertStatus? _status;
  String _webState = 'unsupported';
  /// The server knows this browser. Null: being checked.
  bool? _linked;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  Future<void> _load() async {
    if (web.available) {
      setState(() { _webState = web.state(); if (_webState == 'granted') _linked = null; });
      if (_webState != 'granted' || widget.link == null) return;
      final ok = await web.connect(widget.link!);
      if (mounted) setState(() => _linked = ok);
      return;
    }
    final s = await alerts.status();
    if (mounted) setState(() => _status = s);
  }

  Future<void> _enableWeb() async {
    setState(() => _busy = true);
    try {
      await web.ask();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _busy = false);
    await _load();
  }

  Future<void> _testWeb() async {
    var ok = true;
    try {
      await web.test(tr('Deneme bildirimi'), tr(onComputer ? 'Bildirimler bu bilgisayara geliyor.' : 'Bildirimler bu telefona geliyor.'));
    } catch (_) {
      ok = false;
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? 'Deneme bildirimi gönderildi.' : 'Gönderilemedi. “Tekrar kontrol et”e dokunun.')));
  }

  Widget _webCard(BuildContext context) {
    final granted = _webState == 'granted', steps = web.steps();
    final on = granted && _linked == true;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const NohutSection('Bildirimler'),
      Card(child: Column(children: [
        ListTile(key: const ValueKey('web-alerts-state'),
          leading: Icon(on ? Icons.notifications_active_outlined : Icons.notifications_off_outlined),
          title: Text(onComputer ? 'Bu bilgisayarda bildirimler' : 'Bu telefonda bildirimler'),
          subtitle: Text(on ? 'Açık. Uygulama kapalıyken de gelir.'
              : !granted ? steps ?? 'Kapalı. “Bildirimleri aç”a dokunun, sonra izin verin.'
              : _linked == null ? 'Kontrol ediliyor…' : 'İzin var ama sunucuya bağlanamadı. Tekrar kontrol edin.'),
          trailing: NohutPill(on ? 'Açık¦bildirim' : granted && _linked == null ? '…' : 'Kapalı¦bildirim', tone: on ? NohutTone.success : NohutTone.danger)),
        if (!granted && steps == null) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 14), child: SizedBox(width: double.infinity,
          child: FilledButton.icon(key: const ValueKey('web-alerts-enable'), onPressed: _busy ? null : _enableWeb,
              icon: const Icon(Icons.notifications_active_outlined), label: const Text('Bildirimleri aç')))),
        const Divider(height: 1),
        ListTile(key: const ValueKey('web-alerts-check'), leading: const Icon(Icons.refresh), title: const Text('Tekrar kontrol et'), onTap: _load),
        const Divider(height: 1),
        ListTile(key: const ValueKey('alerts-test'), leading: const Icon(Icons.campaign_outlined),
          title: const Text('Deneme bildirimi gönder'), enabled: granted, onTap: granted ? _testWeb : null),
      ])),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    if (web.available) return _webCard(context);
    final s = _status;
    if (s == null) return const SizedBox.shrink();
    Widget row(String key, IconData icon, String title, bool ok, Future<void> Function() open) => ListTile(
      key: ValueKey(key),
      leading: Icon(icon),
      title: Text(title),
      trailing: NohutPill(ok ? 'Açık¦bildirim' : 'Kapalı¦bildirim', tone: ok ? NohutTone.success : NohutTone.danger),
      onTap: ok ? null : () async {
        await open();
        await _load();
      });
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const NohutSection('Bildirimler'),
      Card(child: Column(children: [
        row('alerts-allowed', Icons.notifications_active_outlined, 'Bildirim izni', s.allowed, alerts.allow),
        const Divider(height: 1),
        row('alerts-battery', Icons.battery_saver_outlined, 'Arka planda çalışma', s.battery, alerts.allowBattery),
        if (PhoneAlerts.autoStart(s.maker)) ...[
          const Divider(height: 1),
          ListTile(leading: const Icon(Icons.restart_alt), title: const Text('Otomatik başlatma'),
            subtitle: const Text('Bu telefonda “Otomatik başlatma” iznini de açın.'),
            trailing: const Icon(Icons.chevron_right), onTap: alerts.openAppSettings),
        ],
        const Divider(height: 1),
        ListTile(key: const ValueKey('alerts-check'), leading: const Icon(Icons.refresh), title: const Text('Tekrar kontrol et'), onTap: _load),
        const Divider(height: 1),
        ListTile(key: const ValueKey('alerts-test'), leading: const Icon(Icons.campaign_outlined),
          title: const Text('Deneme bildirimi gönder'), onTap: s.allowed ? alerts.test : null),
        const HearReviewsTile(),
      ])),
    ]);
  }
}
