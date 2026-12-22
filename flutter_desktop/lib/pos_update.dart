/// Updates from inside the POS (owner 2026-12-22): every tested build of
/// `main` is published as a GitHub release; the POS looks for a newer one,
/// fetches it in the background and, unless switched off, installs it by itself
/// in a quiet moment after a countdown anyone can put off. The Setup
/// is the same file as before: it is downloaded, checked against the
/// published SHA-256, a copy of the database is made, then Setup replaces the
/// program and opens it again. Orders and settings are never part of it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as paths;

import 'brand.dart';
import 'ledger_ui.dart';
import 'notice.dart';
import 'nohut_ui.dart' show NohutNote;

/// Set by CI (the run number, also the last part of the Setup version). Zero
/// on a developer's machine: such a program never updates itself.
const posBuild = int.fromEnvironment('NOHUT_BUILD');
const posReleasePrefix = 'pos-build-';
const posSetupName = 'NohutFalafelPOS-Setup.exe';
const posNotesAsset = 'assets/yenilikler.txt';
const seenBuildKey = 'seenBuild';

/// Installs by itself unless false (owner 2026-12-22: on by default).
const autoUpdateKey = 'autoUpdate';

/// Fetches by itself unless false. Fetching and installing are two switches
/// and two buttons (owner 2026-12-22).
const autoDownloadKey = 'autoDownload';

/// The build the owner chose to skip; the next one is offered again.
const skippedUpdateKey = 'skippedUpdate';

/// The last build that started by itself: one that failed is not tried again
/// and again, the owner's button still works.
const autoUpdateTriedKey = 'autoUpdateTried';
const _repository = 'abdallahkhayroun00-crypto/Nohut_POS';
const _maxSetupBytes = 400 * 1024 * 1024;

/// The news file: one part per version, newest first, with an empty line
/// between them.
List<({String date, List<String> items})> parsePosHistory(String text) => [
  for (final part in text.replaceAll('\r', '').split(RegExp(r'\n\s*\n'))) if (part.trim().isNotEmpty) _notes(part)];

/// The newest part.
({String date, List<String> items}) parsePosNotes(String text) =>
    parsePosHistory(text).firstOrNull ?? (date: '', items: const []);

/// First line: the date; every other line one change.
({String date, List<String> items}) _notes(String text) {
  final lines = [for (final l in const LineSplitter().convert(text)) if (l.trim().isNotEmpty) l.trim()];
  return (date: lines.first, items: [for (final l in lines.skip(1)) l.replaceFirst(RegExp(r'^[-•]\s*'), '')]);
}

class PosRelease {
  const PosRelease({required this.build, required this.setup, required this.sha256, required this.bytes,
    this.date = '', this.notes = const []});
  final int build, bytes;
  final Uri setup;
  final String sha256, date;
  final List<String> notes;
}

/// The network, replaceable in tests.
abstract class PosUpdateSource {
  Future<Object?> json(Uri url);
  Future<void> download(Uri url, File to, void Function(int received) progress);
}

class GithubUpdateSource implements PosUpdateSource {
  Future<T> _get<T>(Uri url, Future<T> Function(HttpClientResponse) read) async {
    if (url.scheme != 'https') throw const HttpException('https gerekli');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12)..userAgent = 'NohutPOS';
    try {
      final request = await client.getUrl(url);
      final response = await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
      return await read(response);
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<Object?> json(Uri url) => _get(url, (r) async =>
      jsonDecode(await r.transform(utf8.decoder).join().timeout(const Duration(seconds: 20))));

  @override
  Future<void> download(Uri url, File to, void Function(int) progress) => _get(url, (r) async {
    final out = to.openWrite();
    var received = 0;
    try {
      await for (final part in r.timeout(const Duration(seconds: 40))) {
        received += part.length;
        if (received > _maxSetupBytes) throw const HttpException('Dosya beklenenden büyük');
        out.add(part);
        progress(received);
      }
      await out.flush();
    } finally {
      await out.close();
    }
  });
}

bool _ours(Uri? url) => url != null && url.scheme == 'https' && url.host == 'github.com' &&
    url.path.startsWith('/$_repository/releases/download/');

/// The newest release above [current] whose files are complete, or null.
Future<PosRelease?> newestPosRelease(PosUpdateSource source, int current) async {
  final list = await source.json(Uri.https('api.github.com', '/repos/$_repository/releases', {'per_page': '20'}));
  if (list is! List) throw const FormatException('Yanıt okunamadı');
  final found = <(int, Uri, Uri)>[];
  for (final r in list.whereType<Map>()) {
    final tag = '${r['tag_name']}';
    final build = tag.startsWith(posReleasePrefix) ? int.tryParse(tag.substring(posReleasePrefix.length)) : null;
    if (build == null || build <= current || r['draft'] == true || r['prerelease'] == true) continue;
    Uri? asset(String name) => [for (final a in (r['assets'] as List? ?? const []).whereType<Map>())
      if (a['name'] == name && a['state'] == 'uploaded') Uri.tryParse('${a['browser_download_url']}')].firstOrNull;
    final setup = asset(posSetupName), manifest = asset('nohut-pos-update.json');
    if (_ours(setup) && _ours(manifest)) found.add((build, setup!, manifest!));
  }
  if (found.isEmpty) return null;
  found.sort((a, b) => b.$1.compareTo(a.$1));
  final (build, setup, manifestUrl) = found.first;
  final m = await source.json(manifestUrl);
  if (m is! Map || m['build'] != build || m['bytes'] is! int ||
      !RegExp(r'^[0-9a-f]{64}$').hasMatch('${m['sha256']}')) {
    throw const FormatException('Güncelleme bilgisi geçersiz');
  }
  final notes = parsePosNotes('${m['notes'] ?? ''}');
  return PosRelease(build: build, setup: setup, sha256: '${m['sha256']}', bytes: m['bytes'] as int,
    date: notes.date, notes: notes.items);
}

/// What the owner can press; "later" is one hour.
enum UpdateChoice { install, download, later, tomorrow, skip }

enum PosUpdatePhase { idle, checking, downloading, waiting, copying, starting }

class PosUpdater extends ChangeNotifier {
  PosUpdater({this.current = posBuild, PosUpdateSource? source, Directory? folder,
    required this.copyData, required this.busy, Future<void> Function(File setup)? launch, this.onFound,
    bool Function()? automatic, int Function()? skipped, this.onSkip,
    this.pause = const Duration(seconds: 2)})
    : source = source ?? GithubUpdateSource(),
      folder = folder ?? Directory(paths.join(Directory.systemTemp.path, 'NohutPOS-Update')),
      automatic = automatic ?? (() => false),
      skipped = skipped ?? (() => 0),
      launch = launch ?? _start;

  static const interval = Duration(hours: 1);

  final int current;
  final PosUpdateSource source;
  final Directory folder;

  /// Copies the database before anything is replaced.
  final Future<void> Function(int build) copyData;

  /// What must finish first (a payment, a slip); null = free.
  final String? Function() busy;
  final Future<void> Function(File setup) launch;
  /// Called once for each new build.
  final void Function(PosRelease release)? onFound;

  /// The owner's switch: download without a button.
  final bool Function() automatic;
  final int Function() skipped;
  final void Function(int build)? onSkip;

  /// How often a waiting install looks whether the work is done.
  final Duration pause;

  /// The small card in the corner is open. It never covers the page.
  bool open = false;

  /// Seconds until it installs by itself; null when nothing counts.
  int? countdown;
  Timer? _count;
  bool _cancelled = false;

  void show(bool value) {
    if (open == value) return;
    open = value;
    if (!_disposed) notifyListeners();
  }

  /// Counts down in the corner. [onStart] just before it installs.
  void startCountdown(void Function(int build) onStart, {int seconds = countdownSeconds}) {
    if (countdown != null || available == null || installing) return;
    countdown = seconds;
    open = true;
    notifyListeners();
    _count = Timer.periodic(const Duration(seconds: 1), (_) {
      if (countdown! > 1) { countdown = countdown! - 1; notifyListeners(); return; }
      stopCountdown();
      onStart(available!.build);
      unawaited(install());
    });
  }

  /// Someone came back to the till, or chose something else.
  void stopCountdown({bool close = false}) {
    _count?.cancel();
    _count = null;
    if (countdown == null) return;
    countdown = null;
    if (close) open = false;
    if (!_disposed) notifyListeners();
  }

  /// "Not now": nothing starts or asks by itself before this.
  DateTime? putOffUntil;

  bool get isSkipped => available != null && skipped() == available!.build;

  void choose(UpdateChoice choice) {
    stopCountdown();
    if (choice != UpdateChoice.install && choice != UpdateChoice.download) {
      open = false;
      _cancelled = true;
    }
    switch (choice) {
      case UpdateChoice.install: unawaited(install());
      case UpdateChoice.download: unawaited(prepare());
      case UpdateChoice.later: putOffUntil = DateTime.now().add(const Duration(hours: 1));
      case UpdateChoice.tomorrow: putOffUntil = DateTime.now().add(const Duration(hours: 20));
      case UpdateChoice.skip: if (available case final r?) onSkip?.call(r.build);
    }
    if (!_disposed) notifyListeners();
  }

  PosRelease? available;

  /// Downloaded and checked, waiting to be installed.
  bool get ready => _file != null && _fileBuild == available?.build;
  File? _file;
  int _fileBuild = 0;
  Future<File>? _fetching;
  bool _installing = false;
  PosUpdatePhase phase = PosUpdatePhase.idle;
  double progress = 0;
  String? error;
  DateTime? checkedAt;
  Timer? _timer;
  bool _disposed = false;
  int _announced = 0;

  bool get enabled => current > 0;
  bool get installing => _installing;
  bool get downloading => phase == PosUpdatePhase.downloading;

  void start() {
    if (!enabled) return;
    // The Setup of the last update is not needed any more.
    unawaited(_clean());
    _timer = Timer(const Duration(seconds: 40), () {
      unawaited(check());
      _timer = Timer.periodic(interval, (_) => unawaited(check()));
    });
  }

  Future<void> _clean() async {
    try { if (await folder.exists()) await folder.delete(recursive: true); } catch (_) { /* still open: next time */ }
  }

  void _set(PosUpdatePhase p, {String? error}) {
    if (_disposed) return;
    phase = p;
    this.error = error;
    notifyListeners();
  }

  Future<void> check() async {
    if (!enabled || phase != PosUpdatePhase.idle) return;
    _set(PosUpdatePhase.checking);
    try {
      available = await newestPosRelease(source, current);
      checkedAt = DateTime.now();
      _set(PosUpdatePhase.idle);
      final r = available;
      if (r != null && r.build > _announced && !_disposed && !isSkipped) {
        _announced = r.build;
        onFound?.call(r);
      }
      if (r != null && !isSkipped && automatic()) await prepare();
    } catch (e) {
      _set(PosUpdatePhase.idle, error: _why(e, 'Güncelleme kontrol edilemedi.'));
    }
  }

  static String _why(Object e, String otherwise) => switch (e) {
    SocketException() || TimeoutException() || HandshakeException() => 'İnternete ulaşılamadı. Biraz sonra yeniden deneyin.',
    FileSystemException() => 'Bu bilgisayara dosya yazılamadı. Boş yer olduğundan emin olun.',
    FormatException(:final message) => message,
    _ => otherwise,
  };

  /// Fetches the new version while the POS keeps working. A problem is only
  /// noted; the next look tries again.
  Future<bool> prepare() async {
    if (available == null || _installing) return false;
    if (ready) return true;
    try {
      await _fetch(available!);
      _set(PosUpdatePhase.idle);
      return true;
    } catch (e) {
      if (!_installing) _set(PosUpdatePhase.idle, error: _why(e, 'Güncelleme indirilemedi. Kendiliğinden yeniden denenecek.'));
      return false;
    }
  }

  static Future<bool> _whole(File f, PosRelease r) async => await f.exists() && await f.length() == r.bytes &&
      '${await sha256.bind(f.openRead()).first}' == r.sha256;

  /// One download at a time: the button joins the one already running.
  Future<File> _fetch(PosRelease r) => _fetching ??= () async {
    try {
      progress = 0;
      _set(PosUpdatePhase.downloading);
      await folder.create(recursive: true);
      final file = File(paths.join(folder.path, posSetupName));
      if (await file.exists()) await file.delete();
      await source.download(r.setup, file, (n) {
        final now = r.bytes <= 0 ? 0.0 : (n / r.bytes).clamp(0, 1).toDouble();
        if (now - progress < .01 && now < 1) return;
        progress = now;
        if (!_disposed) notifyListeners();
      });
      if (!await _whole(file, r)) {
        await file.delete();
        throw const FormatException('İnen dosya eksik veya bozuk, kurulmadı. Yeniden deneyin.');
      }
      _file = file;
      _fileBuild = r.build;
      return file;
    } finally {
      _fetching = null;
    }
  }();

  /// Downloads if needed, checks, copies the data and hands over to Setup. On
  /// any problem the running program stays exactly as it is.
  Future<bool> install() async {
    final r = available;
    if (r == null || _installing) return false;
    _installing = true;
    _cancelled = false;
    open = true;
    _set(PosUpdatePhase.downloading);
    try {
      var file = ready ? _file! : await _fetch(r);
      // It may have waited for hours in the temporary folder.
      if (!await _whole(file, r)) { _file = null; file = await _fetch(r); }
      // Work goes first: it waits for the payment, the slip or the open
      // window, and can still be put off.
      while (busy() != null && !_cancelled && !_disposed) {
        if (phase != PosUpdatePhase.waiting) _set(PosUpdatePhase.waiting);
        await Future<void>.delayed(pause);
      }
      if (_cancelled || _disposed) { _installing = false; _set(PosUpdatePhase.idle); return false; }
      _set(PosUpdatePhase.copying);
      await copyData(current);
      _set(PosUpdatePhase.starting);
      await launch(file);
      return true;
    } catch (e) {
      _installing = false;
      _set(PosUpdatePhase.idle, error: _why(e, 'Güncelleme kurulamadı. Program eskisi gibi çalışmaya devam ediyor.'));
      return false;
    }
  }

  static const setupArguments = ['/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS',
    '/FORCECLOSEAPPLICATIONS', '/LANG=turkish', '/POSUPDATE=1'];

  static Future<void> _start(File setup) async {
    await Process.start(setup.path, setupArguments, mode: ProcessStartMode.detached);
    // Setup replaces the program files, so this one has to go.
    Timer(const Duration(milliseconds: 600), () => exit(0));
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _count?.cancel();
    super.dispose();
  }
}

/// Copies made before an update: the newest three stay.
Future<void> copyBeforeUpdate(String databaseFile, int build, void Function(String to) backup, {DateTime? now}) async {
  final dir = Directory(paths.join(paths.dirname(databaseFile), 'guncelleme-oncesi'));
  await dir.create(recursive: true);
  final stamp = (now ?? DateTime.now()).toUtc().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
  backup(paths.join(dir.path, 'nohut-pos-$stamp-surum$build.sqlite3'));
  final name = RegExp(r'^nohut-pos-.+-surum\d+\.sqlite3$');
  final copies = [for (final f in dir.listSync().whereType<File>()) if (name.hasMatch(paths.basename(f.path))) f]
    ..sort((a, b) => b.path.compareTo(a.path));
  for (final old in copies.skip(3)) {
    try { old.deleteSync(); } catch (_) { /* next time */ }
  }
}

/// When the POS may update itself: nobody touched it for a while and nothing
/// is open on the screen.
const quietBeforeUpdate = Duration(minutes: 5);
const countdownSeconds = 60;

bool mayUpdateNow({required PosUpdater updater, required Map? settings, required DateTime now,
    required DateTime lastTouch, required bool screenFree}) =>
  settings?[autoUpdateKey] != false && updater.countdown == null && updater.ready && !updater.installing && updater.busy() == null &&
  settings?[autoUpdateTriedKey] != updater.available!.build && !updater.isSkipped && screenFree &&
  now.difference(lastTouch) >= quietBeforeUpdate && (updater.putOffUntil == null || !now.isBefore(updater.putOffUntil!));


/// The new version in the corner: what it brings, the countdown, the progress.
/// It is not a window, everything behind it keeps working (owner 2026-12-22).
class PosUpdateCard extends StatelessWidget {
  const PosUpdateCard({super.key, required this.updater, this.onTouch});
  final PosUpdater updater;
  /// A press on the card itself is not "someone is working".
  final VoidCallback? onTouch;

  static const _steps = {
    PosUpdatePhase.downloading: 'Yeni sürüm indiriliyor',
    PosUpdatePhase.waiting: 'Hazır. Açık işiniz bitince kurulacak',
    PosUpdatePhase.copying: 'Verilerin kopyası alınıyor',
    PosUpdatePhase.starting: 'Program yeniden açılacak',
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: updater, builder: (context, _) {
    final r = updater.available;
    if (r == null || !updater.open) return const SizedBox.shrink();
    final count = updater.countdown, error = updater.error, loading = updater.downloading && !updater.ready;
    final (double? value, String label) = count != null ? (count / countdownSeconds, '$count')
      : loading ? (updater.progress, '%${(updater.progress * 100).round()}')
      : updater.installing ? (null, '') : (updater.ready ? 1.0 : 0.0, '');
    final title = error != null && !loading && !updater.installing ? 'Güncellenmedi'
      : count != null ? 'Güncelleme başlıyor' : updater.installing ? 'Güncelleniyor'
      : loading ? 'İndiriliyor' : updater.ready ? 'Kurulmaya hazır' : 'Yeni sürüm var';
    final text = error != null && !loading && !updater.installing ? error
      : count != null ? '$count saniye sonra kurulur. Çalışmaya başlarsanız kendiliğinden ertelenir.'
      : updater.installing ? _steps[updater.phase] ?? ''
      : loading ? '${(updater.progress * r.bytes / 1048576).round()} / ${(r.bytes / 1048576).round()} MB · çalışmaya devam edebilirsiniz'
      : 'Sürüm ${r.build}${r.date.isEmpty ? '' : ' · ${r.date}'}. Siparişler ve ayarlar yerinde kalır.';
    final hand = updater.installing && updater.phase.index >= PosUpdatePhase.copying.index;
    return Listener(onPointerDown: (_) => onTouch?.call(), child: Material(key: const ValueKey('pos-update-card'), elevation: 10,
      color: Colors.white, borderRadius: BorderRadius.circular(NohutBrand.radius), clipBehavior: Clip.antiAlias,
      child: Container(width: 340, padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
        decoration: BoxDecoration(border: Border.all(color: NohutBrand.line), borderRadius: BorderRadius.circular(NohutBrand.radius)),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: UpdateRing(value: value, label: label,
              icon: updater.ready ? Icons.check : Icons.system_update_alt)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 17, color: NohutBrand.green)),
              const SizedBox(height: 2),
              Text(text, key: const ValueKey('pos-update-text'), style: Ledger.small),
            ])),
            if (!hand) IconButton(key: const ValueKey('pos-update-hide'), tooltip: 'Küçült', visualDensity: VisualDensity.compact,
              onPressed: () => count != null ? updater.choose(UpdateChoice.later) : updater.show(false),
              icon: const Icon(Icons.keyboard_arrow_down, size: 20, color: NohutBrand.muted)),
          ]),
          if (!hand) Row(children: [
            PopupMenuButton<UpdateChoice>(key: const ValueKey('update-more'), tooltip: 'Diğer seçenekler',
              icon: const Icon(Icons.more_horiz, color: NohutBrand.green), onSelected: updater.choose,
              itemBuilder: (_) => [
                const PopupMenuItem(value: UpdateChoice.later, child: Text('1 saat sonra')),
                const PopupMenuItem(value: UpdateChoice.tomorrow, child: Text('Yarın')),
                const PopupMenuItem(key: ValueKey('update-skip'), value: UpdateChoice.skip, child: Text('Bu sürümü atla')),
                PopupMenuItem(onTap: () => showReleaseNotes(context, r), child: const Text('Neler yeni?')),
              ]),
            const Spacer(),
            TextButton(key: const ValueKey('update-not-now'), onPressed: () => updater.choose(UpdateChoice.later), child: const Text('Şimdi Değil')),
            if (!updater.installing) const SizedBox(width: 4),
            if (!updater.installing) updater.ready
              ? FilledButton(key: const ValueKey('pos-update-install'), onPressed: () => updater.choose(UpdateChoice.install), child: const Text('Şimdi Kur'))
              : FilledButton(key: const ValueKey('pos-update-download'),
                  onPressed: loading ? null : () => updater.choose(UpdateChoice.download), child: const Text('Şimdi İndir')),
          ]),
        ]))));
  });
}

/// A thick circle that fills, with the number or a sign inside. No [value]:
/// it turns.
class UpdateRing extends StatelessWidget {
  const UpdateRing({super.key, required this.value, required this.label, this.icon});
  final double? value;
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => SizedBox.square(dimension: 48, child: Stack(fit: StackFit.expand, children: [
    CircularProgressIndicator(value: value, strokeWidth: 5, strokeCap: StrokeCap.round,
      color: NohutBrand.green, backgroundColor: Ledger.rule),
    Center(child: label.isEmpty ? Icon(icon, size: 20, color: NohutBrand.green)
      : Text(label, key: const ValueKey('update-ring-label'), style: Ledger.figure(14, color: NohutBrand.green))),
  ]));
}

Future<void> showReleaseNotes(BuildContext context, PosRelease r) => showDialog<void>(context: context,
  builder: (ctx) => AlertDialog(
    title: NoticeTitle('Neler yeni?', kicker: 'SÜRÜM ${r.build}', icon: Icons.auto_awesome_outlined),
    content: SizedBox(width: 460, child: SingleChildScrollView(child: NoticeDetails(r.date, items: r.notes))),
    actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Tamam'))]));

/// In the top bar, only while a newer version waits or is being fetched.
class PosUpdateChip extends StatelessWidget {
  const PosUpdateChip({super.key, required this.updater});
  final PosUpdater updater;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: updater, builder: (context, _) =>
    updater.available == null || updater.isSkipped && !updater.downloading ? const SizedBox.shrink() : Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ActionChip(key: const ValueKey('pos-update-chip'),
        tooltip: updater.downloading ? 'Yeni sürüm indiriliyor, çalışmaya devam edebilirsiniz' : 'Yeni sürümü gör ve kur',
        avatar: updater.downloading
          ? SizedBox.square(dimension: 16, child: CircularProgressIndicator(value: updater.progress, strokeWidth: 3,
              color: Colors.white, backgroundColor: Colors.white24))
          : const Icon(Icons.system_update_alt, size: 17, color: Colors.white),
        label: Text(updater.downloading ? 'İndiriliyor %${(updater.progress * 100).round()}'
          : updater.ready ? 'Güncelleme hazır' : 'Güncelleme var'),
        labelStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontFamily: NohutBrand.bodyFont),
        backgroundColor: NohutBrand.green, side: BorderSide.none,
        onPressed: () => updater.show(!updater.open))));
}

/// The version rows in Ayarlar › Durum.
class PosUpdateSetting extends StatelessWidget {
  const PosUpdateSetting({super.key, required this.updater, this.auto = true, this.onAuto, this.autoDownload = true, this.onAutoDownload});
  final PosUpdater updater;
  final bool auto, autoDownload;
  final ValueChanged<bool>? onAuto, onAutoDownload;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: updater, builder: (context, _) {
    final r = updater.available, at = updater.checkedAt;
    String two(int n) => '$n'.padLeft(2, '0');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LedgerLine(label: 'Program sürümü ${updater.enabled ? updater.current : ''}'.trim(), rule: false,
        note: !updater.enabled ? 'Bu kopya kendiliğinden güncellenmez.'
          : updater.downloading ? 'Yeni sürüm indiriliyor: %${(updater.progress * 100).round()}'
          : r != null ? '${updater.isSkipped ? 'Atlanan sürüm' : updater.ready ? 'İndirildi, kurulmaya hazır' : 'Yeni sürüm var'}: ${r.build}${r.date.isEmpty ? '' : ' · ${r.date}'}'
          : at == null ? 'Yeni sürüm saatte bir kendiliğinden aranır.'
          : 'Program güncel · son kontrol ${two(at.hour)}:${two(at.minute)}',
        trailing: Wrap(spacing: 8, children: [
          TextButton(key: const ValueKey('pos-update-notes'), onPressed: () => showPosNotes(context),
            child: const Text('Yenilikler')),
          if (r != null) ...[
            if (!updater.ready) OutlinedButton(key: const ValueKey('pos-update-download-now'),
              onPressed: updater.downloading ? null : () => updater.choose(UpdateChoice.download), child: const Text('Şimdi İndir')),
            if (updater.ready) FilledButton.icon(key: const ValueKey('pos-update-now'),
              onPressed: updater.installing ? null : () => updater.choose(UpdateChoice.install),
              icon: const Icon(Icons.system_update_alt, size: 18), label: const Text('Şimdi Kur')),
          ]
          else if (updater.enabled) OutlinedButton(key: const ValueKey('pos-update-check'),
              onPressed: updater.phase == PosUpdatePhase.idle ? () => unawaited(updater.check()) : null,
              child: Text(updater.phase == PosUpdatePhase.checking ? 'Bakılıyor…' : 'Şimdi Kontrol Et')),
        ])),
      if (updater.downloading) Padding(padding: const EdgeInsets.only(bottom: 10), child: ClipRRect(
        borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(minHeight: 8, value: updater.progress))),
      if (onAutoDownload != null) LedgerLine(label: 'Kendiliğinden indir', rule: false,
        note: autoDownload ? 'Açık. Yeni sürüm siz çalışırken arkada iner.' : 'Kapalı. “Şimdi İndir”e basınca iner.',
        trailing: Switch.adaptive(key: const ValueKey('auto-download'), value: autoDownload, onChanged: (v) {
          onAutoDownload!(v);
          if (v) unawaited(updater.check());
        })),
      if (onAuto != null) LedgerLine(label: 'Kendiliğinden kur', rule: false,
        note: auto ? 'Açık. İnen sürüm, 5 dakika kimse kullanmayınca 1 dakika geri sayıp kurulur. İşiniz bölünmez.'
          : 'Kapalı. İnen sürüm yalnız “Şimdi Kur”a basınca kurulur.',
        trailing: Switch.adaptive(key: const ValueKey('auto-update'), value: auto, onChanged: onAuto)),
      if (updater.error case final e?) NohutNote(e, tone: NoticeTone.danger),
    ]);
  });
}

/// What each version brought, newest first.
Future<void> showPosNotes(BuildContext context, {bool updated = false}) async {
  final all = parsePosHistory(await rootBundle.loadString(posNotesAsset));
  if (!context.mounted || all.isEmpty) return;
  final shown = updated ? all.take(1).toList() : all;
  await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
    title: NoticeTitle(updated ? 'Program güncellendi' : 'Yenilikler', icon: Icons.auto_awesome_outlined,
      tone: NoticeTone.success, kicker: updated ? trUpper(shown.first.date) : posBuild > 0 ? 'SÜRÜM $posBuild' : 'NOHUT POS'),
    content: SizedBox(width: 500, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, n) in shown.indexed) ...[
          if (!updated) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 18, bottom: 4),
            child: Text(n.date, style: const TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 18, color: NohutBrand.green))),
          NoticeDetails('', items: n.items),
        ],
      ]))),
    actions: [FilledButton(key: const ValueKey('pos-notes-ok'), onPressed: () => Navigator.pop(ctx), child: const Text('Tamam'))],
  ));
}
