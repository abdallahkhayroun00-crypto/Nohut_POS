/// The salary slip for Personel and Yönetici (owner 2026-12-24): choose the
/// period as on Nohut POS, see the same slip, download it as PDF or share it.
/// The PDF is one page as wide as the paper of the receipt printer (owner
/// 2026-12-24), made of pictures of the slip, so every language prints the way
/// it is shown. The slip has a language of its own.
library;

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' as m show Text;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import 'cloud_link.dart' hide Json;
import 'currency.dart';
import 'currency_switch.dart';
import 'pay_slip.dart';
import 'pos_api.dart' show Json, money;
import 'save_file.dart';
import 'style.dart';
import 'tr.dart';
import 'work_page.dart' show WorkFormat;

const _ink = Color(0xff123c2e), _soft = Color(0xff52645a);
String _own(String s) => '${s.replaceAll('¦', '|')}¦';
String _dm(String day) => '${day.substring(8, 10)}.${day.substring(5, 7)}';
String _dmy(String day) => '${_dm(day)}.${day.substring(0, 4)}';
String _range(String a, String b) => a == b ? _dmy(a) : a.substring(0, 4) == b.substring(0, 4) ? '${_dm(a)} – ${_dmy(b)}' : '${_dmy(a)} – ${_dmy(b)}';
int _i(Object? v) => v is num ? v.toInt() : 0;
String _hours(int m) => m > 0 && m < 60 ? '$m dk' : WorkFormat.hours(m);

const _months = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
const _days = ['Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt', 'Paz'];

/// "07 – 13 Aralık", "30 Kasım – 06 Aralık".
String slipWeekName(String from, String to, [AppLang? lang]) {
  String month(String day) => tr(_months[int.parse(day.substring(5, 7)) - 1], lang);
  final a = from.substring(8, 10), b = '${to.substring(8, 10)} ${month(to)}';
  return from == to ? b : from.substring(0, 7) == to.substring(0, 7) ? '$a – $b' : '$a ${month(from)} – $b';
}

/// The language of the slip, which may differ from the one of the app.
class _SlipLang extends InheritedWidget {
  const _SlipLang({required this.lang, required super.child});
  final AppLang lang;
  static AppLang of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_SlipLang>()?.lang ?? appLang.value;
  @override
  bool updateShouldNotify(_SlipLang old) => old.lang != lang;
}

final _arabicLetter = RegExp('[\u0600-\u06ff]');

/// A text of the slip, in the language of the slip.
class _Text extends StatelessWidget {
  const _Text(this.data, {this.style, this.maxLines, this.overflow, this.textAlign});
  final String data;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  @override
  Widget build(BuildContext context) {
    final lang = _SlipLang.of(context), text = tr(data, lang), arabic = lang == AppLang.ar;
    return m.Text(text, style: style, maxLines: maxLines, overflow: overflow,
        // Dates and names keep their own order on an Arabic slip.
        textDirection: arabic && text.contains(_arabicLetter) ? TextDirection.rtl : TextDirection.ltr,
        textAlign: textAlign ?? (arabic ? TextAlign.right : TextAlign.left));
  }
}

/// The slip, [width] wide, as blocks: one picture of the PDF each.
class PaySlipPaper extends StatelessWidget {
  const PaySlipPaper(this.slip, {super.key, required this.printed, this.lang, this.currency, this.blockKeys = const []});
  final PaySlip slip;
  /// "24.12.2026 00:40"
  final String printed;
  /// The language of the app when null.
  final AppLang? lang;
  /// Null, or while no rate is known: Turkish lira.
  final CurrencyChoice? currency;
  final List<GlobalKey> blockKeys;
  String _money(int cents) => currency?.text(cents) ?? money(cents);
  String _round(int cents) => _money(cents).replaceFirst(',00', '');
  static const width = 420.0;
  AppLang get _lang => lang ?? appLang.value;

  static const _heading = TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], color: _ink, height: 1.25);
  static const _body = TextStyle(fontFamily: 'Barlow', fontFamilyFallback: ['Tajawal'], color: _ink, fontSize: 17, height: 1.3);
  static const _bold = TextStyle(fontWeight: FontWeight.w700);

  Widget _fit(String text, TextStyle style, {AlignmentDirectional at = AlignmentDirectional.centerStart}) =>
      FittedBox(fit: BoxFit.scaleDown, alignment: at, child: _Text(text, maxLines: 1, style: style));

  Widget _title(String text, [String? right]) => Container(margin: const EdgeInsets.only(top: 14, bottom: 9), padding: const EdgeInsets.only(bottom: 3),
    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _ink, width: 3))),
    child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      Expanded(child: _fit(text, _heading.copyWith(fontSize: 22))),
      if (right != null) ...[const SizedBox(width: 10), _Text(right, style: _bold.copyWith(fontSize: 16.5))],
    ]));

  Widget _row(String a, int cents) => Padding(padding: const EdgeInsets.only(bottom: 5), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Expanded(child: _Text(a)), const SizedBox(width: 12), _Text(_money(cents)),
  ]));

  Widget _tile(String label, String value, String note) => Expanded(child: Container(
    padding: const EdgeInsets.fromLTRB(12, 7, 12, 8),
    decoration: BoxDecoration(border: Border.all(color: _ink, width: 2.2), borderRadius: BorderRadius.circular(12)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _fit(label, const TextStyle(fontSize: 15, color: _soft)),
      _fit(value, _bold.copyWith(fontSize: 24)),
      _fit(note, const TextStyle(fontSize: 15, color: _soft)),
    ])));

  Widget _week(SlipWeek w) {
    final pay = w.pay, status = pay?['financialStatus'];
    final most = [720, for (final d in w.days) d.minutes].reduce((a, b) => a > b ? a : b);
    final over = _i(pay?['overpaidCents']), earned = pay?['earnedCents'], left = pay?['remainingCents'];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _title(_own(slipWeekName(w.from, w.to, _lang)), [if (status != null) tr('$status', _lang), tr(_hours(w.minutes), _lang)].join(' · ')),
      if (w.worked) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final (i, d) in w.days.indexed) Expanded(child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2.5), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(height: 62, child: Align(alignment: Alignment.bottomCenter, child: Container(height: 62 * d.minutes / most,
              decoration: const BoxDecoration(color: _ink, borderRadius: BorderRadius.vertical(top: Radius.circular(6)))))),
          Container(height: 2, color: _ink),
          const SizedBox(height: 3),
          _fit(_days[i], const TextStyle(fontSize: 14.5, color: _soft), at: AlignmentDirectional.center),
          if (d.work.isEmpty) _fit('–', _bold, at: AlignmentDirectional.center),
          for (final (k, x) in d.work.indexed) ...[
            if (k > 0) const SizedBox(height: 5),
            _fit(x.from, _bold.copyWith(fontSize: 15), at: AlignmentDirectional.center),
            _fit(x.to ?? '?', const TextStyle(fontSize: 15), at: AlignmentDirectional.center),
          ],
        ])))]),
      if (pay != null) Padding(padding: const EdgeInsets.only(top: 6), child: Row(children: [
        Expanded(child: _fit('Maaş ${earned is int ? _money(earned) : '–'}', const TextStyle())),
        const SizedBox(width: 10),
        _Text(over > 0 ? 'Fazla ödenen ${_money(over)}' : 'Kalan ${left is int ? _money(left) : '–'}', style: _bold),
      ])),
    ]);
  }

  /// One block for every part that stays together on a page.
  List<Widget> blocks() {
    final s = slip, balance = s.balance, rate = s.rate;
    final rateUsed = s.pays && currency != null ? currency!.rates[currency!.shown] : null;
    final (label, value) = balance != null ? ('Alacağı', _money(balance)) : s.pays && s.earned != null ? ('Maaş', _money(s.earned!)) : ('Toplam süre', _hours(s.minutes));
    final kinds = {for (final p in s.payments) p['kind'] == 'Avans' ? 'avans' : 'ödeme'}.toList()..sort();
    // Long lists continue on the next page.
    Iterable<Widget> list(String title, List<Json> of, Widget Function(Json) row) sync* {
      for (var i = 0; i < of.length; i += 12) {
        yield Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [if (i == 0) _title(title), for (final x in of.skip(i).take(12)) row(x)]);
      }
    }
    return [
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          ClipOval(child: Image.asset('assets/nohut-logo.webp', width: 96, height: 96)),
          const SizedBox(width: 16),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Text(_own(s.name), maxLines: 2, overflow: TextOverflow.ellipsis, style: _heading.copyWith(fontSize: 30, height: 1.15)),
            _Text(s.pays ? 'Mesai ve Maaş Fişi' : 'Mesai Fişi', style: const TextStyle(fontSize: 18)),
            _Text(_range(s.from, s.to), style: _bold.copyWith(fontSize: 18)),
          ])),
        ]),
        const SizedBox(height: 14),
        Container(key: const ValueKey('slip-hero'), padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(color: _ink, borderRadius: BorderRadius.circular(14)),
          child: Column(children: [
            _Text(upperTr(tr(label, _lang)), style: _bold.copyWith(fontSize: 17, letterSpacing: _lang == AppLang.ar ? 0 : 3, color: const Color(0xffe2c47e))),
            FittedBox(fit: BoxFit.scaleDown, child: _Text(value, maxLines: 1, style: _bold.copyWith(fontSize: 46, height: 1.15, color: Colors.white))),
            // The records are in lira, so the lira sum stays on the slip.
            if (rateUsed != null && (balance ?? (s.pays ? s.earned : null)) is int) _Text(money((balance ?? s.earned)!), style: _bold.copyWith(fontSize: 18, color: Colors.white)),
          ])),
        if (rateUsed != null) Padding(padding: const EdgeInsets.only(top: 8), child: _Text(_own([_lang == AppLang.ar ? '\u2066${rateText(rateUsed, currency!.shown)}\u2069' : rateText(rateUsed, currency!.shown), if (rateUsed.date.isNotEmpty) _dmy(rateUsed.date), tr('yaklaşık', _lang)].join(' · ')),
            style: const TextStyle(fontSize: 15, color: _soft))),
        if (s.pays) ...[
          const SizedBox(height: 10),
          IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _tile('Çalışma', _hours(s.minutes), '${s.days} gün'), const SizedBox(width: 9),
            _tile('Maaş', s.earned == null ? '–' : _round(s.earned!), s.rateChanged ? 'ücret değişti' : rate == null ? (s.note == null ? ' ' : 'ücret yok')
                : rate.$1 == 'Saatlik' ? 'saati ${_round(rate.$2)}' : 'haftası ${_round(rate.$2)}'),
          ])),
          const SizedBox(height: 9),
          IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _tile('Alınan', _round(s.paid), kinds.isEmpty ? 'ödeme yok' : kinds.join(' + ')), const SizedBox(width: 9),
            _tile('Dükkan için', _round(s.boughtCents), s.bought.isEmpty ? 'alışveriş yok' : '${s.bought.length} alışveriş'),
          ])),
        ],
        if (s.note != null) Padding(padding: const EdgeInsets.only(top: 10), child: _Text(s.note!, style: const TextStyle(fontSize: 15))),
        if (s.minutes == 0 && !s.open) const Padding(padding: EdgeInsets.only(top: 10), child: _Text('Bu dönemde mesai kaydı yok', style: TextStyle(fontSize: 15))),
      ]),
      for (final w in s.weeks) _week(w),
      if (s.open) const Padding(padding: EdgeInsets.only(top: 8), child: _Text('Bitişi yazılmayan mesai toplama dahil değildir.', style: TextStyle(fontSize: 15, color: _soft))),
      ...list('Aldıkları', s.payments, (p) => _row([_dm('${p['paidOn']}'), tr('${p['kind'] ?? 'Ödeme'}', _lang), p['method'] == 'Havale/EFT' ? 'IBAN' : tr('${p['method'] ?? ''}', _lang),
        if (p['waiting'] == true) tr('POS bekleniyor', _lang)].join(' · '), _i(p['amountCents']))),
      ...list('Dükkan için aldıkları', s.bought, (c) => _row(_own([_dm('${c['date']}'), '${c['what'] ?? ''}'.trim(), '${c['place'] ?? ''}'.trim()]
        .where((t) => t.isNotEmpty).join(' · ')), _i(c['amountCents']))),
      Padding(padding: const EdgeInsets.only(top: 20), child: Column(children: [
        _Text('Emeğinize sağlık!', style: _heading.copyWith(fontSize: 25)),
        const _Text('Nohut Falafel¦'),
        _Text('Hazırlandı: ${_lang == AppLang.ar ? '\u2066$printed\u2069' : printed} · Mali fiş değildir', textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, color: _soft)),
      ])),
    ];
  }

  @override
  Widget build(BuildContext context) => _SlipLang(lang: _lang, child: Directionality(
    textDirection: _lang == AppLang.ar ? TextDirection.rtl : TextDirection.ltr,
    child: SizedBox(width: width, child: MediaQuery.withNoTextScaling(child: DefaultTextStyle(style: _body, child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (i, b) in blocks().indexed) RepaintBoundary(key: i < blockKeys.length ? blockKeys[i] : null,
          child: ColoredBox(color: Colors.white, child: Padding(padding: const EdgeInsets.fromLTRB(2, 0, 2, 2), child: b))),
    ]))))));
}

/// The 80 mm roll of the receipt printer.
const slipPaper = 80 * PdfPageFormat.mm;

/// The slip on ONE page, as wide as the printer's paper and as long as needed.
Future<Uint8List> slipPdf(List<GlobalKey> blocks, {required String title}) async {
  final pictures = <pw.Widget>[];
  const margin = 4 * PdfPageFormat.mm, wide = slipPaper - 2 * margin;
  var length = 0.0;
  for (final key in blocks) {
    final box = key.currentContext?.findRenderObject();
    if (box is! RenderRepaintBoundary) continue;
    final image = await box.toImage(pixelRatio: 2.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) throw const FormatException('PDF hazırlanamadı.');
    final high = wide * image.height / image.width, dots = data.buffer.asUint8List();
    // On white: the last row of a picture is half transparent, which would
    // print as a grey line. The colours are already multiplied by the alpha.
    for (var i = 3; i < dots.length; i += 4) {
      final rest = 255 - dots[i];
      if (rest == 0) continue;
      for (var c = i - 3; c < i; c++) { dots[c] = (dots[c] + rest).clamp(0, 255); }
      dots[i] = 255;
    }
    length += high;
    pictures.add(pw.Image(pw.RawImage(bytes: dots, width: image.width, height: image.height), width: wide, height: high));
    image.dispose();
    // The page stays alive between two pictures.
    await Future<void>.delayed(Duration.zero);
  }
  final doc = pw.Document(title: title, author: 'Nohut Falafel');
  // A little longer than the pictures: rounding must not push the last one out.
  doc.addPage(pw.Page(pageFormat: PdfPageFormat(slipPaper, length + 2 * margin + 1, marginAll: margin),
      build: (_) => pw.Column(mainAxisSize: pw.MainAxisSize.min, children: pictures)));
  return doc.save();
}

/// "Maas-Fisi_Ayse-Ornek_2026-12-07_2026-12-20.pdf"
String slipFileName(PaySlip s) {
  const plain = {'ç': 'c', 'ğ': 'g', 'ı': 'i', 'ö': 'o', 'ş': 's', 'ü': 'u', 'Ç': 'C', 'Ğ': 'G', 'İ': 'I', 'Ö': 'O', 'Ş': 'S', 'Ü': 'U'};
  final name = s.name.split('').map((c) => plain[c] ?? c).join().replaceAll(RegExp('[^A-Za-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  return ['Maas-Fisi', if (name.isNotEmpty) name, s.from, if (s.to != s.from) s.to].join('_') + '.pdf';
}

/// A longer language shrinks; it never loses its second line.
Widget _oneLine(String text) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1));

const _periods = ['Geçen hafta', 'Bu hafta', 'Bu ay', 'Geçen ay', 'Tarih seç'];

class PaySlipPage extends StatefulWidget {
  const PaySlipPage({super.key, required this.link, this.team = false, this.person, this.week, this.now, this.save = saveFile, this.share});
  final CloudLink link;
  /// Yönetici: everybody on the payroll.
  final bool team;
  /// Opened from this person's card.
  final String? person;
  /// Opened at this Monday; last week otherwise.
  final String? week;
  final DateTime? now;
  final Future<String?> Function(String name, Uint8List bytes, String mime) save;
  final Future<void> Function(String name, Uint8List bytes)? share;
  @override
  State<PaySlipPage> createState() => _PaySlipPageState();
}

class _PaySlipPageState extends State<PaySlipPage> {
  late final SlipStore store = SlipStore(widget.link, team: widget.team);
  late final DateTime _clock = (widget.now ?? DateTime.now()).toUtc().add(const Duration(hours: 3));
  late final String today = WorkFormat.iso(_clock);
  late String period, from, to;
  late String? person = widget.person;
  List<SlipPerson>? people;
  String? error;
  bool loading = false, making = false;
  int _turn = 0;
  /// Of the slip only; the app keeps its own.
  late AppLang lang = appLang.value;
  final _keys = <GlobalKey>[];

  @override
  void initState() {
    super.initState();
    final monday = WorkFormat.mondayOf(today);
    from = widget.week ?? WorkFormat.addDays(monday, -7);
    to = WorkFormat.addDays(from, 6);
    period = from == monday ? 'Bu hafta' : from == WorkFormat.addDays(monday, -7) ? 'Geçen hafta' : 'Tarih seç';
    unawaited(appCurrency.load().then((_) => appCurrency.refresh()));
    appCurrency.addListener(_rate);
    unawaited(_load());
  }

  void _rate() { if (mounted) setState(() {}); }

  @override
  void dispose() { appCurrency.removeListener(_rate); super.dispose(); }

  Future<void> _load() async {
    final turn = ++_turn;
    setState(() { loading = true; error = null; });
    try {
      final r = await store.load(from, to);
      if (mounted && turn == _turn) setState(() => people = r);
    } catch (e) {
      if (mounted && turn == _turn) setState(() { people = null; error = e is FormatException ? e.message : 'Bağlantı kurulamadı.'; });
    } finally {
      if (mounted && turn == _turn) setState(() => loading = false);
    }
  }

  Future<void> _pick(String p) async {
    final monday = WorkFormat.mondayOf(today), first = '${today.substring(0, 7)}-01';
    final before = WorkFormat.addDays(first, -1);
    var (a, b) = switch (p) {
      'Bu hafta' => (monday, WorkFormat.addDays(monday, 6)),
      'Geçen hafta' => (WorkFormat.addDays(monday, -7), WorkFormat.addDays(monday, -1)),
      'Bu ay' => (first, today),
      'Geçen ay' => ('${before.substring(0, 7)}-01', before),
      _ => (from, to),
    };
    if (p == 'Tarih seç') {
      DateTime day(String d) => DateTime(int.parse(d.substring(0, 4)), int.parse(d.substring(5, 7)), int.parse(d.substring(8, 10)));
      final last = day(today), oldest = day(WorkFormat.addDays(today, -slipDaysBack));
      DateTime within(DateTime d) => d.isAfter(last) ? last : d.isBefore(oldest) ? oldest : d;
      final r = await showDateRangePicker(context: context, firstDate: oldest, lastDate: last,
          initialDateRange: DateTimeRange(start: within(day(from)), end: within(day(to))));
      if (r == null || !mounted) return;
      a = WorkFormat.iso(r.start);
      b = WorkFormat.iso(r.end);
    }
    setState(() { period = p; from = a; to = b; people = null; });
    await _load();
  }

  Future<void> _pdf(PaySlip slip, {required bool share}) async {
    if (making) return;
    setState(() => making = true);
    final box = context.findRenderObject() as RenderBox?, page = ScaffoldMessenger.of(context);
    void say(String text, [SnackBarAction? action]) => page..clearSnackBars()..showSnackBar(SnackBar(content: Text(text), action: action));
    try {
      final name = slipFileName(slip), bytes = await slipPdf(_keys, title: '${slip.name} ${slip.from} – ${slip.to}');
      final saved = share ? null : await widget.save(name, bytes, 'application/pdf');
      if (saved == null) {
        await (widget.share ?? (String name, Uint8List bytes) => SharePlus.instance.share(ShareParams(
          files: [XFile.fromData(bytes, mimeType: 'application/pdf', name: name)], fileNameOverrides: [name],
          sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size)))(name, bytes);
      } else if (mounted) {
        say(saved.isEmpty ? 'PDF indirildi ✓' : 'PDF İndirilenler klasörüne kaydedildi ✓', saved.isEmpty ? null : SnackBarAction(label: tr('Aç'), onPressed: () async {
          if (!await openSaved(saved, 'application/pdf')) say('Bu telefonda PDF açan bir uygulama yok. “Paylaş” ile gönderebilirsiniz.');
        }));
      }
    } catch (_) {
      if (mounted) say('PDF hazırlanamadı. Tekrar deneyin.');
    } finally {
      if (mounted) setState(() => making = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, all = people ?? const <SlipPerson>[];
    final who = all.where((p) => p.id == person).firstOrNull ?? (widget.team && person != null && all.isNotEmpty ? all.first : all.firstOrNull);
    final slip = who == null ? null : PaySlip.of(who, from, to);
    final ready = slip != null && !slip.empty && !loading;
    final hm = _clock.toIso8601String().substring(11, 16);
    final paper = slip == null ? null : PaySlipPaper(slip, lang: lang, currency: appCurrency, printed: '${_dmy(today)} $hm', blockKeys: _keys);
    if (paper != null) {
      final n = paper.blocks().length;
      while (_keys.length < n) { _keys.add(GlobalKey()); }
      _keys.length = n;
    }
    Widget chips(List<Widget> of) => Wrap(spacing: 8, runSpacing: 8, children: of);
    return Scaffold(
      appBar: AppBar(title: const Text('Maaş Fişi'), actions: [
        IconButton(tooltip: 'Yenile', onPressed: loading ? null : () { store.forget(); _load(); }, icon: const Icon(Icons.sync)),
      ]),
      bottomNavigationBar: DecoratedBox(decoration: BoxDecoration(color: nc.card, border: Border(top: BorderSide(color: nc.outline))),
        child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 10), child: SizedBox(height: 50, child: Row(children: [
          Expanded(child: OutlinedButton.icon(key: const ValueKey('slip-share'), onPressed: !ready || making ? null : () => _pdf(slip, share: true),
              icon: const Icon(Icons.ios_share), label: _oneLine('Paylaş'))),
          const SizedBox(width: 10),
          Expanded(child: FilledButton.icon(key: const ValueKey('slip-pdf'), onPressed: !ready || making ? null : () => _pdf(slip, share: false),
              icon: making ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.download_rounded),
              label: _oneLine('PDF indir'))),
        ]))))),
      body: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          chips([for (final p in _periods) ChoiceChip(key: ValueKey('slip-period-$p'), showCheckmark: false, label: Text(p), selected: period == p,
              onSelected: making ? null : (_) => _pick(p))]),
          Padding(padding: const EdgeInsets.only(top: 8, bottom: 4), child: Row(children: [
            Icon(Icons.date_range_outlined, size: 18, color: nc.muted), const SizedBox(width: 6),
            Expanded(child: Text('${WorkFormat.day(from)}${from == to ? '' : ' – ${WorkFormat.day(to)}'}', key: const ValueKey('slip-range'),
                style: TextStyle(color: nc.muted, fontWeight: FontWeight.w600))),
            const SizedBox(width: 8),
            PopupMenuButton<AppLang>(key: const ValueKey('slip-lang'), enabled: !making, initialValue: lang, tooltip: tr('Fişin dili'),
              onSelected: (l) => setState(() => lang = l),
              itemBuilder: (_) => [for (final l in AppLang.values) PopupMenuItem(key: ValueKey('slip-lang-${l.name}'), value: l, child: Text(_own(l.label)))],
              child: Container(padding: const EdgeInsetsDirectional.fromSTEB(12, 9, 6, 9),
                decoration: BoxDecoration(color: nc.card, borderRadius: BorderRadius.circular(12), border: Border.all(color: nc.outline)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.translate, size: 18, color: nc.heading), const SizedBox(width: 7),
                  Text(_own(lang.label), style: TextStyle(fontWeight: FontWeight.w700, color: nc.ink)),
                  Icon(Icons.arrow_drop_down, color: nc.muted),
                ]))),
          ])),
          if (who?.pays ?? false) Padding(padding: const EdgeInsets.only(top: 4), child: Row(children: [
            CurrencySwitch(keyPrefix: 'slip-currency-', onDark: false, enabled: !making), const SizedBox(width: 10),
            if (appCurrency.picked != 'TRY') Expanded(child: Text(rateLine(), key: const ValueKey('slip-rate'), style: TextStyle(fontSize: 12.5, color: nc.muted))),
          ])),
          if (widget.team && all.length > 1) Padding(padding: const EdgeInsets.only(top: 4), child: chips([for (final p in all) ChoiceChip(
              key: ValueKey('slip-person-${p.id}'), showCheckmark: false, label: Text(_own(p.name)), selected: p.id == who?.id,
              onSelected: making ? null : (_) => setState(() => person = p.id))])),
          const SizedBox(height: 12),
          if (loading) const LinearProgressIndicator(),
          if (error != null) Card(child: NohutEmpty(icon: Icons.cloud_off_outlined, message: error!, action: 'Tekrar dene', onAction: _load)),
          if (!loading && error == null && (slip == null || slip.empty)) const Card(child: NohutEmpty(icon: Icons.receipt_long_outlined,
              message: 'Bu dönemde mesai veya ödeme kaydı yok.')),
          if (paper != null && !slip!.empty) Container(key: const ValueKey('slip-paper'), padding: const EdgeInsets.fromLTRB(14, 18, 14, 18),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: nc.outline)),
            child: FittedBox(fit: BoxFit.fitWidth, child: paper)),
        ])))),
    );
  }
}
