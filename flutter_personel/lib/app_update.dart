/// The Android app renews itself like Nohut POS (owner 2026-12-22): every
/// tested build of `main` is a GitHub release `apk-build-N`. The app looks for
/// a newer one, fetches it in the background, checks it against the published
/// SHA-256 and hands it to Android, which also refuses a file signed with
/// another key. Sign-in and settings stay. The browser app and iPhone renew
/// themselves already; nothing of this runs there.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'tr.dart';
import 'app_prefs.dart' show appTheme;
import 'style.dart';

/// Set by CI (the run number, also Android's versionCode). Zero elsewhere:
/// such an app never updates itself.
const appBuild = int.fromEnvironment('NOHUT_BUILD');
const _repository = 'abdallahkhayroun00-crypto/Nohut_POS';
const _prefix = 'apk-build-', _apkName = 'Nohut.apk', _infoName = 'nohut-apk-update.json';
const _maxBytes = 300 * 1024 * 1024;

typedef AppNews = ({String date, List<String> items});

/// Same file format as the POS: one part per version, newest first; the first
/// line is the date.
List<AppNews> parseAppNews(String text) => [
  for (final part in text.replaceAll('\r', '').split(RegExp(r'\n\s*\n')))
    if (part.trim().isNotEmpty) () {
      final lines = [for (final l in part.split('\n')) if (l.trim().isNotEmpty) l.trim()];
      return (date: lines.first, items: lines.skip(1).toList());
    }(),
];

class AppRelease {
  const AppRelease({required this.build, required this.apk, required this.sha256, required this.bytes, required this.news});
  final int build, bytes;
  final Uri apk;
  final String sha256;
  final AppNews news;
}

bool _ours(Uri? u) => u != null && u.scheme == 'https' && u.host == 'github.com' &&
    u.path.startsWith('/$_repository/releases/download/');

/// The newest complete release above [current], or null.
Future<AppRelease?> newestAppRelease(http.Client client, int current) async {
  Future<Object?> json(Uri url) async {
    final r = await client.get(url).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw HttpException('HTTP ${r.statusCode}');
    return jsonDecode(utf8.decode(r.bodyBytes));
  }
  // GitHub lists them by name, so every POS release comes before the app's.
  final all = <Map>[];
  for (var page = 1; page <= 5; page++) {
    final list = await json(Uri.https('api.github.com', '/repos/$_repository/releases', {'per_page': '100', 'page': '$page'}));
    if (list is! List) throw const FormatException('Güncelleme listesi okunamadı.');
    all.addAll(list.whereType<Map>());
    if (list.length < 100) break;
  }
  (int, Uri, Uri)? best;
  for (final r in all) {
    final tag = '${r['tag_name']}';
    final build = tag.startsWith(_prefix) ? int.tryParse(tag.substring(_prefix.length)) : null;
    if (build == null || build <= current || build <= (best?.$1 ?? 0) || r['draft'] == true || r['prerelease'] == true) continue;
    Uri? asset(String name) => [for (final a in (r['assets'] as List? ?? const []).whereType<Map>())
      if (a['name'] == name && a['state'] == 'uploaded') Uri.tryParse('${a['browser_download_url']}')].firstOrNull;
    final apk = asset(_apkName), info = asset(_infoName);
    if (_ours(apk) && _ours(info)) best = (build, apk!, info!);
  }
  if (best == null) return null;
  final m = await json(best.$3);
  if (m is! Map || m['build'] != best.$1 || m['bytes'] is! int || !RegExp(r'^[0-9a-f]{64}$').hasMatch('${m['sha256']}')) {
    throw const FormatException('Güncelleme bilgisi geçersiz.');
  }
  return AppRelease(build: best.$1, apk: best.$2, sha256: '${m['sha256']}', bytes: m['bytes'] as int,
    news: parseAppNews('${m['notes'] ?? ''}').firstOrNull ?? (date: '', items: const []));
}

/// What Android says: may Nohut install, will it ask, is one being installed.
typedef InstallState = ({bool allowed, bool silent, bool working, bool alerts, String? problem});

/// "Samsung SM-A546B · Android 14", or null outside Android.
Future<String?> androidPhoneName() async {
  if (kIsWeb || !Platform.isAndroid) return null;
  try { return await AppInstaller._channel.invokeMethod<String>('phone'); } catch (_) { return null; }
}

/// Android's side, replaceable in tests.
class AppInstaller {
  const AppInstaller();
  static const _channel = MethodChannel('nohut/update');
  Future<InstallState?> status() async {
    try {
      final s = await _channel.invokeMapMethod<String, Object?>('status');
      return s == null ? null : (allowed: s['allowed'] == true, silent: s['silent'] == true, working: s['working'] == true,
        alerts: s['alerts'] == true, problem: s['problem'] as String?);
    } catch (_) {
      return null;
    }
  }
  Future<void> allow() => _channel.invokeMethod<void>('allow');
  Future<void> install(String path) => _channel.invokeMethod<void>('install', path);
}

class AppUpdater extends ChangeNotifier {
  AppUpdater({this.current = appBuild, http.Client Function()? client, this.installer = const AppInstaller(),
    Directory? folder, FlutterSecureStorage? storage, bool? available, DateTime Function()? clock})
    : _client = client ?? http.Client.new, _folderOf = folder, _storage = storage ?? const FlutterSecureStorage(),
      enabled = (available ?? (!kIsWeb && Platform.isAndroid)) && current > 0, _now = clock ?? DateTime.now;
  static final instance = AppUpdater();

  final int current;
  final bool enabled;
  final AppInstaller installer;
  final http.Client Function() _client;
  final FlutterSecureStorage _storage;
  final DateTime Function() _now;
  final Directory? _folderOf;
  Directory get _folder => _folderOf ?? Directory('${Directory.systemTemp.path}/nohut-update');

  AppRelease? found;
  bool autoDownload = true, autoInstall = true;
  int skipped = 0;
  DateTime? putOffUntil, checkedAt;
  bool checking = false, downloading = false, installing = false;
  /// The person pressed "Kur" and first had to allow it on Android's page.
  bool _wants = false;
  double progress = 0;
  String? error;
  File? _file;
  int _fileBuild = 0, _tried = 0;
  Timer? _timer;
  bool _started = false;

  bool get ready => _file != null && _fileBuild == found?.build;
  /// The card is shown: something new, neither skipped nor put off.
  bool get offers => found != null && found!.build != skipped && !(putOffUntil?.isAfter(_now()) ?? false);

  Future<void> start() async {
    if (!enabled || _started) return;
    _started = true;
    try {
      final v = await _storage.read(key: 'app_update');
      final m = v == null ? const {} : jsonDecode(v) as Map;
      autoDownload = m['download'] != false;
      autoInstall = m['install'] != false;
      skipped = m['skipped'] is int ? m['skipped'] as int : 0;
    } catch (_) {/* the defaults */}
    // The file of the last update is not needed any more.
    try { if (await _folder.exists()) await _folder.delete(recursive: true); } catch (_) {}
    unawaited(check());
    _timer = Timer.periodic(const Duration(hours: 1), (_) => unawaited(check()));
  }

  Future<void> _save() async {
    try {
      await _storage.write(key: 'app_update', value: jsonEncode({'download': autoDownload, 'install': autoInstall, 'skipped': skipped}));
    } catch (_) {}
  }

  void setAuto({bool? download, bool? install}) {
    autoDownload = download ?? autoDownload;
    autoInstall = install ?? autoInstall;
    unawaited(_save());
    notifyListeners();
    if (download == true && found != null && !ready) unawaited(this.download());
  }

  void later(Duration time) { putOffUntil = _now().add(time); _wants = false; notifyListeners(); }
  void skip() { skipped = found?.build ?? skipped; _wants = false; unawaited(_save()); notifyListeners(); }
  /// Shows it again from Ayarlar.
  void bringBack() { putOffUntil = null; skipped = 0; unawaited(_save()); notifyListeners(); }

  static String _why(Object e, String otherwise) => switch (e) {
    FormatException(:final message) => message,
    SocketException() || TimeoutException() || http.ClientException() || HandshakeException() => 'İnternete ulaşılamadı. Yeniden denenecek.',
    FileSystemException() => 'Telefona yazılamadı. Boş yer olduğundan emin olun.',
    _ => otherwise,
  };

  Future<void> check() async {
    if (!enabled || checking || downloading || installing) return;
    checking = true;
    error = null;
    notifyListeners();
    final client = _client();
    try {
      found = await newestAppRelease(client, current);
      checkedAt = _now();
    } catch (e) {
      error = _why(e, 'Güncelleme kontrol edilemedi.');
    } finally {
      client.close();
      checking = false;
      notifyListeners();
    }
    if (found != null && found!.build != skipped && autoDownload && !ready) await download();
  }

  Future<bool> download() async {
    final r = found;
    if (r == null || downloading) return false;
    if (ready) return true;
    downloading = true;
    progress = 0;
    error = null;
    notifyListeners();
    final client = _client();
    IOSink? out;
    try {
      await _folder.create(recursive: true);
      final file = File('${_folder.path}/$_apkName');
      final response = await client.send(http.Request('GET', r.apk)).timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
      out = file.openWrite();
      var got = 0;
      await for (final part in response.stream.timeout(const Duration(seconds: 45))) {
        got += part.length;
        if (got > _maxBytes) throw const FormatException('Dosya beklenenden büyük.');
        out.add(part);
        final now = r.bytes <= 0 ? 0.0 : (got / r.bytes).clamp(0, 1).toDouble();
        if (now - progress >= .01) { progress = now; notifyListeners(); }
      }
      await out.flush();
      await out.close();
      out = null;
      if (await file.length() != r.bytes || '${await sha256.bind(file.openRead()).first}' != r.sha256) {
        await file.delete();
        throw const FormatException('İnen dosya eksik veya bozuk, kurulmadı. Yeniden deneyin.');
      }
      _file = file;
      _fileBuild = r.build;
      return true;
    } catch (e) {
      error = _why(e, 'Güncelleme indirilemedi. Yeniden denenecek.');
      return false;
    } finally {
      try { await out?.close(); } catch (_) {}
      client.close();
      downloading = false;
      notifyListeners();
    }
  }

  /// The button: fetch if needed, ask for Android's permission once, install.
  Future<void> install() async {
    if (installing || !await download()) return;
    final s = await installer.status();
    if (s == null) { error = 'Bu telefonda kendiliğinden kurulamıyor.'; notifyListeners(); return; }
    if (!s.allowed) {
      _wants = true;
      error = 'Açılan sayfada “Bu kaynağa izin ver”i açın, sonra geri dönün.';
      notifyListeners();
      await installer.allow();
      return;
    }
    await _handOver();
  }

  Future<void> _handOver() async {
    _wants = false;
    installing = true;
    error = null;
    notifyListeners();
    try {
      await installer.install(_file!.path);
      // Done when Android closes the app; otherwise its answer is read here.
      for (var i = 0; i < 90; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        final s = await installer.status();
        if (s == null || !s.working) { error = s?.problem; break; }
      }
    } catch (_) {
      error = 'Kurulum başlatılamadı. Yeniden deneyin.';
    }
    installing = false;
    notifyListeners();
  }

  /// Back in the app: go on after the permission page, and look again when the
  /// last look is old.
  Future<void> resumed() async {
    if (!enabled) return;
    if (_wants && ready && (await installer.status())?.allowed == true) return _handOver();
    final at = checkedAt;
    if (at == null || _now().difference(at) > const Duration(hours: 1)) await check();
  }

  /// The person left the app. Installs by itself only where Android will not
  /// ask, and never while this phone is waiting for order notices: the update
  /// closes the app and with it the notices.
  Future<void> left() async {
    if (!enabled || !autoInstall || !ready || installing || !offers || _tried == found!.build) return;
    final s = await installer.status();
    if (s == null || !s.silent || s.alerts) return;
    _tried = found!.build;
    await _handOver();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// The signed-in app with a small card at the bottom while a new version waits.
class WithAppUpdate extends StatefulWidget {
  const WithAppUpdate({super.key, required this.child, this.updater});
  final Widget child;
  final AppUpdater? updater;
  @override
  State<WithAppUpdate> createState() => _WithAppUpdateState();
}

class _WithAppUpdateState extends State<WithAppUpdate> with WidgetsBindingObserver {
  AppUpdater get u => widget.updater ?? AppUpdater.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(u.start());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(u.resumed());
    if (state == AppLifecycleState.paused) unawaited(u.left());
  }

  @override
  Widget build(BuildContext context) => Directionality(textDirection: rtl ? TextDirection.rtl : TextDirection.ltr, child: Column(children: [
    Expanded(key: const ValueKey('update-app'), child: ListenableBuilder(listenable: u, child: widget.child,
      builder: (context, child) => MediaQuery.removePadding(context: context, removeBottom: u.offers, child: child!))),
    ListenableBuilder(listenable: u, builder: (context, _) => u.offers
      ? Theme(data: appTheme.value == ThemeMode.dark || appTheme.value == ThemeMode.system &&
            MediaQuery.platformBrightnessOf(context) == Brightness.dark ? NohutStyle.darkTheme : NohutStyle.theme,
          child: AppUpdateCard(updater: u))
      : const SizedBox.shrink()),
  ]));
}

class AppUpdateCard extends StatefulWidget {
  const AppUpdateCard({super.key, required this.updater});
  final AppUpdater updater;
  @override
  State<AppUpdateCard> createState() => _AppUpdateCardState();
}

class _AppUpdateCardState extends State<AppUpdateCard> {
  /// "…": what is new, tomorrow, skip.
  bool _more = false;

  @override
  Widget build(BuildContext context) {
    final u = widget.updater, r = u.found!, c = context.nohut;
    final busy = u.downloading || u.installing;
    final title = u.installing ? 'Güncelleniyor' : u.downloading ? 'İndiriliyor' : u.ready ? 'Güncelleme hazır' : 'Yeni sürüm var';
    final text = u.error ?? (u.installing ? 'Uygulama birazdan kapanıp yenilenir. Girişiniz korunur.'
      : u.downloading ? 'Çalışmaya devam edebilirsiniz' : 'Bir dakikadan kısa sürer. Girişiniz korunur.');
    return Material(key: const ValueKey('app-update-card'), color: c.card,
      shape: Border(top: BorderSide(color: c.outline)), child: SafeArea(top: false, child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 8, 8),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            SizedBox.square(dimension: 42, child: Stack(fit: StackFit.expand, children: [
              CircularProgressIndicator(value: u.installing ? null : u.downloading ? u.progress : u.ready ? 1 : 0,
                strokeWidth: 4, backgroundColor: c.outline),
              Center(child: u.downloading ? Text('%${(u.progress * 100).round()}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700))
                : Icon(u.ready ? Icons.check : Icons.system_update_alt, size: 18, color: c.heading)),
            ])),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 18)),
              Text(text, key: const ValueKey('app-update-text'), style: TextStyle(color: u.error != null ? c.danger : c.muted, fontSize: 13)),
            ])),
            if (!u.installing) IconButton(key: const ValueKey('app-update-more'),
              onPressed: () => setState(() => _more = !_more), icon: const Icon(Icons.more_horiz)),
          ]),
          if (_more && !u.installing) ...[
            const SizedBox(height: 8),
            for (final n in r.news.items) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('•  ${tr(n)}', style: const TextStyle(fontSize: 13.5))),
            Wrap(alignment: WrapAlignment.end, children: [
              TextButton(key: const ValueKey('app-update-tomorrow'), onPressed: () => u.later(const Duration(hours: 20)), child: const Text('Yarın')),
              TextButton(key: const ValueKey('app-update-skip'), onPressed: u.skip, child: const Text('Bu sürümü atla')),
            ]),
          ],
          if (!busy) Padding(padding: const EdgeInsets.only(top: 6), child: Wrap(alignment: WrapAlignment.end, spacing: 6, children: [
            TextButton(key: const ValueKey('app-update-later'), onPressed: () => u.later(const Duration(hours: 1)), child: const Text('Şimdi Değil')),
            u.ready
              ? FilledButton(key: const ValueKey('app-update-install'), onPressed: () => unawaited(u.install()), child: const Text('Şimdi Kur'))
              : FilledButton(key: const ValueKey('app-update-download'), onPressed: () => unawaited(u.download()), child: const Text('Şimdi İndir')),
          ])),
        ]))));
  }
}

/// Ayarlar › Uygulama sürümü. Nothing on the browser app.
class AppUpdateSettings extends StatelessWidget {
  const AppUpdateSettings({super.key, this.updater});
  final AppUpdater? updater;

  @override
  Widget build(BuildContext context) {
    final u = updater ?? AppUpdater.instance;
    if (!u.enabled) return const SizedBox.shrink();
    String two(int n) => '$n'.padLeft(2, '0');
    return ListenableBuilder(listenable: u, builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const NohutSection('Uygulama sürümü'),
      Card(child: Column(children: [
        ListTile(key: const ValueKey('app-version'), leading: const Icon(Icons.system_update_alt), title: Text('Sürüm ${u.current}'),
          subtitle: Text(u.checking ? 'Aranıyor…' : u.found != null
            ? u.found!.build == u.skipped ? 'Sürüm ${u.found!.build} atlandı' : 'Yeni sürüm var: ${u.found!.build}'
            : u.error ?? (u.checkedAt == null ? 'Saatte bir aranır' : 'Güncel · ${two(u.checkedAt!.hour)}:${two(u.checkedAt!.minute)}')),
          trailing: TextButton(key: const ValueKey('app-update-check'),
            onPressed: u.checking ? null : u.found != null ? u.bringBack : () => unawaited(u.check()),
            child: Text(u.found != null ? 'Göster' : 'Kontrol et'))),
        const Divider(height: 1),
        ListTile(key: const ValueKey('app-news'), leading: const Icon(Icons.auto_awesome_outlined), title: const Text('Yenilikler'),
          trailing: const Icon(Icons.chevron_right), onTap: () => _showNews(context)),
        const Divider(height: 1),
        SwitchListTile(key: const ValueKey('app-auto-download'), title: const Text('Otomatik indir'),
          value: u.autoDownload, onChanged: (v) => u.setAuto(download: v)),
        const Divider(height: 1),
        SwitchListTile(key: const ValueKey('app-auto-install'), title: const Text('Otomatik kur'),
          subtitle: const Text('Android 12 ve üstünde, siz uygulamadan çıkınca. Bildirim beklerken kurmaz, sorar.'),
          value: u.autoInstall, onChanged: (v) => u.setAuto(install: v)),
      ])),
    ]));
  }

  static Future<void> _showNews(BuildContext context) async {
    final news = parseAppNews(await rootBundle.loadString('assets/yenilikler.txt'));
    if (!context.mounted) return;
    await showModalBottomSheet<void>(context: context, showDragHandle: true, isScrollControlled: true, builder: (context) =>
      SafeArea(child: ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .7),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
          for (final n in news) ...[
            Text(n.date, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            for (final i in n.items) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('•  ${tr(i)}')),
            const SizedBox(height: 10),
          ],
        ]))));
  }
}
