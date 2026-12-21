/// Notifications of the APK (owner 2026-12-22): makes sure Android lets Nohut
/// notify and keep working in the background, and keeps the background
/// service on while this person is alerted.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'cloud_link.dart';
import 'pos_api.dart' show StaffNotifications;
import 'style.dart';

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
    if (available) await _do(on ? 'start' : 'stop');
  }

  Future<void> test() async {
    if (!phone.initialized) await phone.init();
    await phone.feedEvent({'id': 'test-${DateTime.now().millisecondsSinceEpoch}',
      'title': 'Deneme bildirimi', 'body': 'Bildirimler bu telefona geliyor.'});
  }

  static Future<void> _do(String method) async {
    try {
      await channel.invokeMethod<void>(method);
    } catch (_) {}
  }

  /// Phones that also stop apps by a switch of their own.
  static bool autoStart(String maker) => const ['xiaomi', 'redmi', 'poco', 'huawei', 'honor', 'oppo',
    'realme', 'vivo', 'oneplus', 'tecno', 'infinix'].any(maker.contains);
}

/// The signed-in app with a bar on top while a permission is missing.
class WithPhoneAlerts extends StatefulWidget {
  const WithPhoneAlerts({super.key, required this.link, required this.always, required this.child, this.alerts});
  final CloudLink link;
  /// Yönetici: alerted all the time. Personel: while Varım is on.
  final bool always;
  final Widget child;
  final PhoneAlerts? alerts;
  @override
  State<WithPhoneAlerts> createState() => _WithPhoneAlertsState();
}

class _WithPhoneAlertsState extends State<WithPhoneAlerts> with WidgetsBindingObserver {
  PhoneAlerts get alerts => widget.alerts ?? PhoneAlerts.instance;
  AlertStatus? _status;
  bool _later = false;
  bool? _running;

  @override
  void initState() {
    super.initState();
    if (!alerts.available) return;
    WidgetsBinding.instance.addObserver(this);
    widget.link.presence.addListener(_service);
    unawaited(_check());
  }

  @override
  void dispose() {
    if (alerts.available) {
      WidgetsBinding.instance.removeObserver(this);
      widget.link.presence.removeListener(_service);
      unawaited(alerts.keepRunning(false)); // Çıkış
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _check() async {
    final s = await alerts.status();
    if (!mounted) return;
    setState(() => _status = s);
    _service();
  }

  void _service() {
    final p = widget.link.presence.value;
    final on = (_status?.allowed ?? false) && (widget.always || (p != null && (p.always || p.on)));
    if (_running == on) return;
    _running = on;
    unawaited(alerts.keepRunning(on));
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    final bar = s != null && !_later && !(s.allowed && s.battery);
    final colors = NohutStyle.theme.colorScheme;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(children: [
        // Always the same tree, so the app below is never rebuilt from zero.
        if (bar) Theme(
          data: NohutStyle.theme,
          child: Material(
            color: colors.primaryContainer,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
                child: Row(children: [
                  Icon(s.allowed ? Icons.battery_alert_outlined : Icons.notifications_off_outlined, color: colors.onPrimaryContainer),
                  const SizedBox(width: 10),
                  Expanded(child: Text(
                    s.allowed ? 'Uygulama kapalıyken de bildirim gelsin' : 'Bildirimler kapalı',
                    key: const ValueKey('alerts-bar'),
                    style: TextStyle(color: colors.onPrimaryContainer, fontWeight: FontWeight.w700))),
                  TextButton(key: const ValueKey('alerts-later'),
                      onPressed: () => setState(() => _later = true), child: const Text('Sonra')),
                  FilledButton(key: const ValueKey('alerts-allow'), onPressed: () async {
                    s.allowed ? await alerts.allowBattery() : await alerts.allow();
                    await _check();
                  }, child: Text(s.allowed ? 'İzin ver' : 'Aç')),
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

/// Ayarlar › Bildirimler of the APK.
class AlertSettings extends StatefulWidget {
  const AlertSettings({super.key, this.alerts});
  final PhoneAlerts? alerts;
  @override
  State<AlertSettings> createState() => _AlertSettingsState();
}

class _AlertSettingsState extends State<AlertSettings> with WidgetsBindingObserver {
  PhoneAlerts get alerts => widget.alerts ?? PhoneAlerts.instance;
  AlertStatus? _status;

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
    final s = await alerts.status();
    if (mounted) setState(() => _status = s);
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    if (s == null) return const SizedBox.shrink();
    Widget row(String key, IconData icon, String title, bool ok, Future<void> Function() open) => ListTile(
      key: ValueKey(key),
      leading: Icon(icon),
      title: Text(title),
      trailing: NohutPill(ok ? 'Açık' : 'Kapalı', tone: ok ? NohutTone.success : NohutTone.danger),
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
        ListTile(key: const ValueKey('alerts-test'), leading: const Icon(Icons.campaign_outlined),
          title: const Text('Deneme bildirimi gönder'), onTap: s.allowed ? alerts.test : null),
      ])),
    ]);
  }
}
