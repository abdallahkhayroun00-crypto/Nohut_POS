/// "Google Takvim" in Mesai & Vardiya (owner 2026-12-26, the merge of his two
/// designs): a small strip that opens into a card. Each person links their
/// own Google account; the planned Vardiya then go both ways by the server
/// (supabase/functions/google-calendar), also while the phone is off.
library;

import 'dart:async';

import 'package:url_launcher/url_launcher.dart';

import 'cloud_link.dart';
import 'style.dart';
import 'tr.dart';
import 'week_look.dart';
import 'work_page.dart' show WorkFormat;

class CalendarStrip extends StatefulWidget {
  const CalendarStrip({super.key, required this.link, this.open});
  final CloudLink link;
  /// Google's page opens in the real browser; Google refuses any other.
  final Future<bool> Function(Uri url)? open;
  @override
  State<CalendarStrip> createState() => _CalendarStripState();
}

class _CalendarStripState extends State<CalendarStrip> with WidgetsBindingObserver {
  /// Null until the server answered: then nothing is shown.
  Json? _view;
  bool _open = false, _busy = false;
  String? _error;
  Uri? _url;
  DateTime? _urlAt;
  /// Waiting for the person to come back from Google, or for a sync.
  Timer? _poll;
  int _polls = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _read();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _read();
  }

  String get _state => '${_view?['state']}';

  Future<void> _read() async {
    try {
      final v = await widget.link.read('nohut_gcal_view', {});
      if (mounted && v['status'] == 'ok') setState(() => _view = v);
    } catch (_) {/* shown as before */}
  }

  void _watch(bool Function() done) {
    _poll?.cancel();
    _polls = 0;
    _poll = Timer.periodic(const Duration(seconds: 4), (t) async {
      if (++_polls > 45) return t.cancel();
      await _read();
      if (done()) t.cancel();
    });
  }

  /// Asked for as the card opens, so the button can open the browser at
  /// once: a browser blocks a page that opens later than the tap.
  Future<void> _ticket() async {
    if (_url != null && DateTime.now().difference(_urlAt!) < const Duration(minutes: 8)) return;
    _url = null;
    final r = await widget.link.read('nohut_gcal_start', {});
    if (r['status'] == 'no_employee') throw const FormatException('Hesabınız bir personele bağlı değil.');
    _url = Uri.parse('${r['url']}');
    _urlAt = DateTime.now();
  }

  void _toggle() {
    setState(() { _open = !_open; _error = null; });
    if (_open && _state != 'on') unawaited(_ticket().catchError((_) {}));
    if (_open) unawaited(_read());
  }

  Future<void> _run(Future<void> Function() job) async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      await job();
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Bağlantı kurulamadı. Tekrar deneyin.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _connect() => _run(() async {
    final ready = _url != null && DateTime.now().difference(_urlAt!) < const Duration(minutes: 8);
    if (!ready) await _ticket();
    final url = _url!;
    _url = null;
    final opened = await (widget.open?.call(url) ?? launchUrl(url, mode: LaunchMode.externalApplication));
    if (!opened) throw const FormatException('Tarayıcı açılamadı. Tekrar deneyin.');
    _watch(() => _state == 'on');
  });

  void _sync() => _run(() async {
    final before = _view?['syncedAt'];
    await widget.link.read('nohut_gcal_now', {});
    _watch(() => _view?['syncedAt'] != before);
  });

  Future<void> _leave() async {
    final go = await showDialog<bool>(context: context, builder: (d) => AlertDialog(
      title: const Text('Bağlantı kesilsin mi?'),
      content: const Text('Vardiyalarınız burada kalır. Google Takvim’deki “Nohut” takvimi de silinmez, ama artık güncellenmez.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('calendar-leave-yes'), onPressed: () => Navigator.pop(d, true), child: const Text('Bağlantıyı kes')),
      ]));
    if (go == true) await _run(() async { await widget.link.read('nohut_gcal_leave', {}); await _read(); });
  }

  static String why(String code) => switch (code) {
    'days' => 'Birden çok gün süren etkinlik alınamaz. İzin için her güne ayrı etkinlik ekleyin.',
    'length' || 'time' => 'Başlangıç ve bitiş saati olmalı, en çok 24 saat.',
    'refused' => 'Nohut POS bu vardiyayı kabul etmedi.',
    _ => 'Google’daki değişiklikler, uygulamaya giriş yaptığınızda alınır.',
  };

  @override
  Widget build(BuildContext context) {
    if (_view == null) return const SizedBox.shrink();
    final on = _state == 'on', late = on && _view!['late'] == true, broken = _state == 'reconnect' || _state == 'calendar_gone';
    final at = DateTime.tryParse('${_view!['syncedAt']}')?.toUtc().add(const Duration(hours: 3)).toIso8601String();
    final sub = broken ? 'Yeniden bağlayın' : !on ? 'Vardiyalarım takvimimde'
        : at == null ? 'İlk eşitleme yapılıyor…' : 'Son eşitleme ${at.substring(11, 16)}';
    final (chip, tint) = broken || late ? ('Durdu', const Color(0xffffb37a)) : ('Bağlı', weekLive);
    return Padding(padding: const EdgeInsets.only(bottom: 14), child: Material(key: const ValueKey('calendar-strip'),
      color: context.nohut.brandPanel, borderRadius: BorderRadius.circular(18), clipBehavior: Clip.antiAlias,
      child: AnimatedSize(duration: const Duration(milliseconds: 180), alignment: Alignment.topCenter, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(key: const ValueKey('calendar-open'), onTap: _toggle, child: Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 12), child: Row(children: [
          Container(width: 40, height: 40, decoration: BoxDecoration(color: NohutStyle.cream, borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.event_available, color: NohutStyle.green, size: 23)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            fitText('Google Takvim', const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white)),
            fitText(sub, const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: weekSoft)),
          ])),
          const SizedBox(width: 8),
          if (on || broken) ...[
            Container(width: 9, height: 9, decoration: BoxDecoration(shape: BoxShape.circle, color: tint)), const SizedBox(width: 6),
            Text(chip, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: tint)),
          ] else if (!_open) Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7), decoration: BoxDecoration(color: weekGold, borderRadius: BorderRadius.circular(20)),
            child: const Text('Bağla', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: weekDeep))),
          const SizedBox(width: 4),
          Icon(_open ? Icons.expand_less : Icons.expand_more, color: weekSoft),
        ]))),
        if (_open) ...[
          Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: on ? _linked() : _unlinked(broken))),
          if (on) _foot(),
        ],
      ]))));
  }

  Widget _note(IconData icon, String text, {Color color = weekGold}) => Padding(padding: const EdgeInsets.only(top: 9), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Icon(icon, color: color, size: 19), const SizedBox(width: 10),
    Expanded(child: Text(text, style: const TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w600, color: weekSoft)))]));

  List<Widget> _unlinked(bool broken) => [
    if (_state == 'calendar_gone') _note(Icons.event_busy, 'Google’daki “Nohut” takvimi silinmiş. Bağlarsanız yenisi açılır; vardiyalarınız burada duruyor.', color: const Color(0xffffb37a))
    else if (broken) _note(Icons.link_off, 'Google izni sona ermiş. Yeniden bağlayın; vardiyalarınız burada duruyor.', color: const Color(0xffffb37a)),
    _note(Icons.swap_horiz, 'Takvimde ekleyin, değiştirin, silin: burada da değişir.'),
    _note(Icons.lock_outline, 'Diğer takvimlerinizi görmeyiz.'),
    _note(Icons.info_outline, 'Google “doğrulanmamış uygulama” derse: Gelişmiş › Nohut’a git.'),
    if (_error != null) _note(Icons.error_outline, _error!, color: const Color(0xffffb37a)),
    const SizedBox(height: 14),
    FilledButton.icon(key: const ValueKey('calendar-connect'), onPressed: _busy ? null : _connect,
      style: FilledButton.styleFrom(backgroundColor: weekGold, foregroundColor: weekDeep, disabledBackgroundColor: weekGold.withValues(alpha: .5), minimumSize: const Size.fromHeight(48)),
      icon: const Icon(Icons.link, size: 20), label: fitText('Google ile bağla', const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
  ];

  List<Widget> _linked() {
    final next = [for (final x in (_view!['next'] is List ? _view!['next'] as List : const [])) '$x'.split('|')];
    final problems = [for (final x in (_view!['problems'] is List ? _view!['problems'] as List : const [])) if (x is Map) x];
    final count = _view!['count'] is int ? _view!['count'] as int : 0;
    return [
      for (final p in next.where((p) => p.length == 4)) _shift(p),
      if (count > next.length) Padding(padding: const EdgeInsets.only(top: 2), child: Text('Takvimde $count vardiya', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: weekSoft))),
      if (count == 0) _note(Icons.event_available, 'Eklediğiniz vardiyalar bir dakika içinde takvime gider.'),
      _note(Icons.swap_horiz, 'Google’da “Nohut” takvimine ekleyin, değiştirin, silin: burada da değişir. Tüm gün süren etkinlik izin sayılır.'),
      for (final p in problems) _note(Icons.error_outline, '${[
        if (p['date'] != null) tr(WorkFormat.day('${p['date']}')),
        if ('${p['title'] ?? ''}'.isNotEmpty) '${p['title']}',
      ].join(' · ')}${p['date'] == null ? '' : ': '}${tr(why('${p['why']}'))}¦', color: const Color(0xffffb37a)),
      if (_view!['late'] == true) _note(Icons.sync_problem, 'Google bir süredir yanıt vermiyor. Kendiliğinden yeniden denenir.', color: const Color(0xffffb37a)),
      if (_error != null) _note(Icons.error_outline, _error!, color: const Color(0xffffb37a)),
    ];
  }

  Widget _shift(List<String> p) {
    final day = WorkFormat.day(p[0]).split(' '), off = p[3] == '1', color = off ? weekSoft : weekGold;
    return Container(margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .07), borderRadius: BorderRadius.circular(13), border: Border.all(color: Colors.white12)),
      child: Row(children: [
        SizedBox(width: 44, child: Column(children: [
          fitText(day[0], const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: weekSoft)),
          Text(day[1], style: const TextStyle(fontSize: 19, height: 1.2, fontWeight: FontWeight.w800, color: Colors.white))])),
        const SizedBox(width: 10),
        Expanded(child: Container(height: 34, alignment: Alignment.center,
          decoration: BoxDecoration(color: color.withValues(alpha: .2), border: Border.all(color: color, width: 1.5), borderRadius: BorderRadius.circular(10)),
          child: Text(off ? 'İzinli' : ltrText('${p[1]}–${p[2]}'), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: Colors.white)))),
        const SizedBox(width: 10),
        const Icon(Icons.check_circle, color: weekLive, size: 20),
      ]));
  }

  Widget _foot() => ColoredBox(color: weekDeep, child: Row(children: [
    Expanded(child: TextButton.icon(key: const ValueKey('calendar-sync'), onPressed: _busy ? null : _sync,
      style: TextButton.styleFrom(foregroundColor: Colors.white, disabledForegroundColor: weekSoft, padding: const EdgeInsets.all(14)),
      icon: const Icon(Icons.sync, color: weekGold, size: 19), label: fitText('Şimdi eşitle', const TextStyle(fontWeight: FontWeight.w700)))),
    Container(width: 1, height: 26, color: Colors.white12),
    Expanded(child: TextButton.icon(key: const ValueKey('calendar-leave'), onPressed: _busy ? null : _leave,
      style: TextButton.styleFrom(foregroundColor: weekSoft, padding: const EdgeInsets.all(14)),
      icon: const Icon(Icons.link_off, size: 19), label: fitText('Bağlantıyı kes', const TextStyle(fontWeight: FontWeight.w700)))),
  ]));
}
