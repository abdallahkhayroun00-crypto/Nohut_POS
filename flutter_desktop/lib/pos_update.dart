/// Updates from inside the POS (owner 2026-12-22): every tested build of
/// `main` is published as a GitHub release; the POS looks for a newer one,
/// says so, and installs it only when the owner presses the button. The Setup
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
const _repository = 'abdallahkhayroun00-crypto/Nohut_POS';
const _maxSetupBytes = 400 * 1024 * 1024;

/// First line: the date; every other line one change.
({String date, List<String> items}) parsePosNotes(String text) {
  final lines = [for (final l in const LineSplitter().convert(text)) if (l.trim().isNotEmpty) l.trim()];
  if (lines.isEmpty) return (date: '', items: const []);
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

enum PosUpdatePhase { idle, checking, downloading, copying, starting }

class PosUpdater extends ChangeNotifier {
  PosUpdater({this.current = posBuild, PosUpdateSource? source, Directory? folder,
    required this.copyData, required this.busy, Future<void> Function(File setup)? launch, this.onFound})
    : source = source ?? GithubUpdateSource(),
      folder = folder ?? Directory(paths.join(Directory.systemTemp.path, 'NohutPOS-Update')),
      launch = launch ?? _start;

  static const interval = Duration(hours: 6);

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

  PosRelease? available;
  PosUpdatePhase phase = PosUpdatePhase.idle;
  double progress = 0;
  String? error;
  DateTime? checkedAt;
  Timer? _timer;
  bool _disposed = false;
  int _announced = 0;

  bool get enabled => current > 0;
  bool get installing => phase.index > PosUpdatePhase.checking.index;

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
      if (r != null && r.build > _announced && !_disposed) {
        _announced = r.build;
        onFound?.call(r);
      }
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

  /// Downloads, checks, copies the data and hands over to Setup. On any
  /// problem the running program stays exactly as it is.
  Future<bool> install() async {
    final r = available;
    if (r == null || phase != PosUpdatePhase.idle) return false;
    if (busy() case final reason?) { _set(PosUpdatePhase.idle, error: reason); return false; }
    progress = 0;
    _set(PosUpdatePhase.downloading);
    try {
      await folder.create(recursive: true);
      final file = File(paths.join(folder.path, posSetupName));
      if (await file.exists()) await file.delete();
      await source.download(r.setup, file, (n) {
        final now = r.bytes <= 0 ? 0.0 : (n / r.bytes).clamp(0, 1).toDouble();
        if (now - progress < .01 && now < 1) return;
        progress = now;
        if (!_disposed) notifyListeners();
      });
      final digest = await sha256.bind(file.openRead()).first;
      if (await file.length() != r.bytes || '$digest' != r.sha256) {
        await file.delete();
        throw const FormatException('İnen dosya eksik veya bozuk, kurulmadı. Yeniden deneyin.');
      }
      // A table may have started to pay during the download.
      if (busy() case final reason?) throw FormatException(reason);
      _set(PosUpdatePhase.copying);
      await copyData(current);
      _set(PosUpdatePhase.starting);
      await launch(file);
      return true;
    } catch (e) {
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

/// Asks, then shows the progress until the program closes.
Future<void> showPosUpdate(BuildContext context, PosUpdater updater) async {
  final r = updater.available;
  if (r == null) return;
  if (!updater.installing) {
    final yes = await askNotice(context, 'Yeni sürüm hazır',
      'Yüklü sürüm: ${updater.current}\nYeni sürüm: ${r.build}'
      '${r.date.isEmpty ? '' : '\nTarih: ${r.date}'}\nBoyut: ${(r.bytes / 1048576).round()} MB\n'
      'Program kapanır, güncellenir ve yeniden açılır. Siparişler, ödemeler, personel ve ayarlar yerinde kalır.',
      items: r.notes, confirm: 'Şimdi Güncelle', cancel: 'Sonra', kicker: 'GÜNCELLEME',
      icon: Icons.system_update_alt, confirmKey: const ValueKey('pos-update-confirm'));
    if (!yes || !context.mounted) return;
    unawaited(updater.install());
  }
  await showDialog<void>(context: context, barrierDismissible: false,
    builder: (_) => _UpdateProgress(updater: updater));
}

class _UpdateProgress extends StatelessWidget {
  const _UpdateProgress({required this.updater});
  final PosUpdater updater;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: updater, builder: (context, _) {
    final failed = updater.error;
    return PopScope(canPop: !updater.installing, child: AlertDialog(
      title: NoticeTitle(failed != null ? 'Güncellenmedi' : 'Güncelleniyor', icon: failed == null ? Icons.system_update_alt : null,
        tone: failed != null ? NoticeTone.danger : NoticeTone.ask, kicker: failed == null ? 'GÜNCELLEME' : null),
      content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch, children: failed != null
          ? [Text(failed, key: const ValueKey('pos-update-error'))]
          : [
            Text(switch (updater.phase) {
              PosUpdatePhase.downloading => 'İndiriliyor · %${(updater.progress * 100).round()}',
              PosUpdatePhase.copying => 'Verilerin kopyası alınıyor…',
              _ => 'Kurulum başlıyor. Program birazdan kapanıp yeniden açılacak.',
            }, key: const ValueKey('pos-update-phase'), style: Ledger.body),
            const SizedBox(height: 12),
            ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(minHeight: 8,
              value: updater.phase == PosUpdatePhase.downloading ? updater.progress : null)),
            const SizedBox(height: 12),
            const Text('Lütfen bilgisayarı kapatmayın.', style: Ledger.small),
          ])),
      actions: [
        if (failed != null) TextButton(onPressed: () => Navigator.pop(context), child: const Text('Kapat')),
        if (failed != null) FilledButton(key: const ValueKey('pos-update-retry'),
          onPressed: () => unawaited(updater.install()), child: const Text('Yeniden Dene')),
      ],
    ));
  });
}

/// In the top bar, only while a newer version waits.
class PosUpdateChip extends StatelessWidget {
  const PosUpdateChip({super.key, required this.updater});
  final PosUpdater updater;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: updater, builder: (context, _) =>
    updater.available == null ? const SizedBox.shrink() : Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ActionChip(key: const ValueKey('pos-update-chip'),
        avatar: const Icon(Icons.system_update_alt, size: 17, color: Colors.white),
        label: const Text('Güncelleme var'),
        labelStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontFamily: NohutBrand.bodyFont),
        backgroundColor: NohutBrand.green, side: BorderSide.none,
        onPressed: () => showPosUpdate(context, updater))));
}

/// The version row in Ayarlar › Durum.
class PosUpdateSetting extends StatelessWidget {
  const PosUpdateSetting({super.key, required this.updater});
  final PosUpdater updater;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: updater, builder: (context, _) {
    final r = updater.available, at = updater.checkedAt;
    String two(int n) => '$n'.padLeft(2, '0');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LedgerLine(label: 'Program sürümü ${updater.enabled ? updater.current : ''}'.trim(), rule: false,
        note: !updater.enabled ? 'Bu kopya kendiliğinden güncellenmez.'
          : r != null ? 'Yeni sürüm hazır: ${r.build}${r.date.isEmpty ? '' : ' · ${r.date}'}'
          : at == null ? 'Yeni sürüm 6 saatte bir kendiliğinden aranır. Siz onaylamadan kurulmaz.'
          : 'Program güncel · son kontrol ${two(at.hour)}:${two(at.minute)}',
        trailing: Wrap(spacing: 8, children: [
          TextButton(key: const ValueKey('pos-update-notes'), onPressed: () => showPosNotes(context),
            child: const Text('Yenilikler')),
          if (r != null) FilledButton.icon(key: const ValueKey('pos-update-now'),
              onPressed: () => showPosUpdate(context, updater),
              icon: const Icon(Icons.system_update_alt, size: 18), label: const Text('Güncelle'))
          else if (updater.enabled) OutlinedButton(key: const ValueKey('pos-update-check'),
              onPressed: updater.phase == PosUpdatePhase.idle ? () => unawaited(updater.check()) : null,
              child: Text(updater.phase == PosUpdatePhase.checking ? 'Bakılıyor…' : 'Şimdi Kontrol Et')),
        ])),
      if (updater.error case final e?) NohutNote(e, tone: NoticeTone.danger),
    ]);
  });
}

/// What this version brought.
Future<void> showPosNotes(BuildContext context, {bool updated = false}) async {
  final notes = parsePosNotes(await rootBundle.loadString(posNotesAsset));
  if (!context.mounted) return;
  await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
    title: NoticeTitle(updated ? 'Program güncellendi' : 'Yenilikler', icon: Icons.auto_awesome_outlined,
      tone: NoticeTone.success, kicker: trUpper(notes.date)),
    content: SizedBox(width: 460, child: SingleChildScrollView(child: NoticeDetails('', items: notes.items))),
    actions: [FilledButton(key: const ValueKey('pos-notes-ok'), onPressed: () => Navigator.pop(ctx), child: const Text('Tamam'))],
  ));
}
