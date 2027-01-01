/// The salary slip for Personel and Yönetici (owner 2026-12-24): choose the
/// period as on Nohut POS, see the same slip, download it as PDF or share it.
/// The PDF is one page as wide as the paper of the receipt printer (owner
/// 2026-12-24), made of pictures of the slip, so every language prints the way
/// it is shown. The slip has a language of its own.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' as m show Text;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import 'cloud_link.dart' hide Json;
import 'currency.dart';
import 'currency_switch.dart';
import 'pay_slip.dart';
import 'payment_history.dart';
import 'money_page.dart' show loadMoney;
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

const slipMonths = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
const _days = ['Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt', 'Paz'];

/// "07 – 13 Aralık", "30 Kasım – 06 Aralık".
String slipWeekName(String from, String to, [AppLang? lang]) {
  String month(String day) => tr(slipMonths[int.parse(day.substring(5, 7)) - 1], lang);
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

/// A slip, [width] wide, as blocks: one picture of the PDF each.
abstract class SlipPaper extends StatelessWidget {
  const SlipPaper({super.key, required this.printed, this.lang, this.blockKeys = const []});
  /// "24.12.2026 00:40"
  final String printed;
  /// The language of the app when null.
  final AppLang? lang;
  final List<GlobalKey> blockKeys;
  static const width = 420.0;
  AppLang get _lang => lang ?? appLang.value;

  static const _heading = TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], color: _ink, height: 1.25);
  static const _body = TextStyle(fontFamily: 'Barlow', fontFamilyFallback: ['Tajawal'], color: _ink, fontSize: 17, height: 1.3);
  static const _small = TextStyle(fontSize: 14, height: 1.15, color: _soft);
  static const _bold = TextStyle(fontWeight: FontWeight.w700);

  Widget _fit(String text, TextStyle style, {AlignmentDirectional at = AlignmentDirectional.centerStart}) =>
      FittedBox(fit: BoxFit.scaleDown, alignment: at, child: _Text(text, maxLines: 1, style: style));

  Widget _title(String text, [String? right]) => Container(margin: const EdgeInsets.only(top: 14, bottom: 9), padding: const EdgeInsets.only(bottom: 3),
    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _ink, width: 3))),
    child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      Expanded(child: _fit(text, _heading.copyWith(fontSize: 22))),
      if (right != null) ...[const SizedBox(width: 10), _Text(right, style: _bold.copyWith(fontSize: 16.5))],
    ]));

  Widget _row(String a, String sum, {TextStyle? style, double start = 0, String? other}) => Padding(padding: EdgeInsetsDirectional.only(start: start, bottom: 5),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: _Text(a, style: style)), const SizedBox(width: 12),
      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [_Text(sum, style: style), if (other != null) _Text(other, style: _small)]),
    ]));

  Widget _head(String name, String what, String period) => Row(children: [
    ClipOval(child: Image.asset('assets/nohut-logo.webp', width: 96, height: 96)),
    const SizedBox(width: 16),
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Text(_own(name), maxLines: 2, overflow: TextOverflow.ellipsis, style: _heading.copyWith(fontSize: 30, height: 1.15)),
      _Text(what, style: const TextStyle(fontSize: 18)),
      _Text(period, style: _bold.copyWith(fontSize: 18)),
    ])),
  ]);

  Widget _hero(String label, String value, [String? other]) => Container(key: const ValueKey('slip-hero'), padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
    decoration: BoxDecoration(color: _ink, borderRadius: BorderRadius.circular(14)),
    child: Column(children: [
      _Text(upperTr(tr(label, _lang)), style: _bold.copyWith(fontSize: 17, letterSpacing: _lang == AppLang.ar ? 0 : 3, color: const Color(0xffe2c47e))),
      FittedBox(fit: BoxFit.scaleDown, child: _Text(value, maxLines: 1, style: _bold.copyWith(fontSize: 46, height: 1.15, color: Colors.white))),
      if (other != null) _Text(other, style: _bold.copyWith(fontSize: 19, height: 1.2, color: const Color(0xffcfe0d6))),
    ]));

  Widget _foot() => Padding(padding: const EdgeInsets.only(top: 20), child: Column(children: [
    _Text('Emeğinize sağlık!', style: _heading.copyWith(fontSize: 25)),
    const _Text('Nohut Falafel¦'),
    _Text('Hazırlandı: ${_lang == AppLang.ar ? '\u2066$printed\u2069' : printed} · Mali fiş değildir', textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, color: _soft)),
  ]));

  Widget _tiles(List<Widget> of) => IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    for (final (i, t) in of.indexed) ...[if (i > 0) const SizedBox(width: 9), t]]));

  Widget _tile(String label, String value, String note, [String? other]) => Expanded(child: Container(
    padding: const EdgeInsets.fromLTRB(12, 7, 12, 8),
    decoration: BoxDecoration(border: Border.all(color: _ink, width: 2.2), borderRadius: BorderRadius.circular(12)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _fit(label, const TextStyle(fontSize: 15, color: _soft)),
      _fit(value, _bold.copyWith(fontSize: 24)),
      if (other != null) _fit(other, _small),
      _fit(note, const TextStyle(fontSize: 15, color: _soft)),
    ])));

  /// One block for every part that stays together on a page.
  List<Widget> blocks();

  @override
  Widget build(BuildContext context) => _SlipLang(lang: _lang, child: Directionality(
    textDirection: _lang == AppLang.ar ? TextDirection.rtl : TextDirection.ltr,
    child: SizedBox(width: width, child: MediaQuery.withNoTextScaling(child: DefaultTextStyle(style: _body, child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (i, b) in blocks().indexed) RepaintBoundary(key: i < blockKeys.length ? blockKeys[i] : null,
          child: ColoredBox(color: Colors.white, child: Padding(padding: const EdgeInsets.fromLTRB(2, 0, 2, 2), child: b))),
    ]))))));
}

/// The salary slip.
class PaySlipPaper extends SlipPaper {
  const PaySlipPaper(this.slip, {super.key, required super.printed, super.lang, super.blockKeys, this.currency, this.advances = true, this.bought = true});
  final PaySlip slip;
  /// A second currency, small under the lira (owner 2026-12-24: "in 2, try
  /// and another one"). Null, or while no rate is known: lira only.
  final CurrencyChoice? currency;
  /// Written on the slip or not (owner 2026-12-24). Without [bought] the
  /// purchases are not in the balance either; an advance was received, so it
  /// stays in the sums and only its lines go.
  final bool advances, bought;
  String _round(int cents) => money(cents).replaceFirst(',00', '');
  /// The same sum in the second currency.
  String? _other(int? cents) => cents == null || currency == null || currency!.shown == 'TRY' ? null : currency!.text(cents);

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
          if (d.work.isEmpty) _fit('–', SlipPaper._bold, at: AlignmentDirectional.center),
          for (final (k, x) in d.work.indexed) ...[
            if (k > 0) const SizedBox(height: 5),
            _fit(x.from, SlipPaper._bold.copyWith(fontSize: 15), at: AlignmentDirectional.center),
            _fit(x.to ?? '?', const TextStyle(fontSize: 15), at: AlignmentDirectional.center),
          ],
        ])))]),
      if (pay != null) Padding(padding: const EdgeInsets.only(top: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _fit('Maaş ${earned is int ? money(earned) : '–'}', const TextStyle()),
          if (_other(earned is int ? earned : null) case final o?) _Text(o, style: SlipPaper._small),
        ])),
        const SizedBox(width: 10),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          _Text(over > 0 ? 'Fazla ödenen ${money(over)}' : 'Kalan ${left is int ? money(left) : '–'}', style: SlipPaper._bold),
          if (_other(over > 0 ? over : left is int ? left : null) case final o?) _Text(o, style: SlipPaper._small),
        ]),
      ])),
    ]);
  }

  @override
  List<Widget> blocks() {
    final s = slip, balance = s.remaining == null ? null : s.remaining! + (bought ? s.boughtCents : 0), rate = s.rate;
    final rateUsed = s.pays && currency != null ? currency!.rates[currency!.shown] : null;
    final (label, value) = balance != null ? (bought ? 'Alacağı' : 'Kalan maaş', money(balance)) : s.pays && s.earned != null ? ('Maaş', money(s.earned!)) : ('Toplam süre', _hours(s.minutes));
    final hidden = !advances && s.payments.any((p) => p['kind'] == 'Avans');
    final kinds = {for (final p in s.payments) p['kind'] == 'Avans' ? 'avans' : 'ödeme'}.toList()..sort();
    // Long lists continue on the next page.
    Iterable<Widget> list(String title, List<Json> of, Widget Function(Json) row) sync* {
      for (var i = 0; i < of.length; i += 12) {
        yield Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [if (i == 0) _title(title), for (final x in of.skip(i).take(12)) row(x)]);
      }
    }
    return [
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _head(s.name, s.pays ? 'Mesai ve Maaş Fişi' : 'Mesai Fişi', _range(s.from, s.to)),
        const SizedBox(height: 14),
        _hero(label, value, _other(balance ?? (s.pays ? s.earned : null))),
        if (rateUsed != null) Padding(padding: const EdgeInsets.only(top: 8), child: _Text(_own([_lang == AppLang.ar ? '\u2066${rateText(rateUsed, currency!.shown)}\u2069' : rateText(rateUsed, currency!.shown), if (rateUsed.date.isNotEmpty) _dmy(rateUsed.date), tr('yaklaşık', _lang)].join(' · ')),
            style: const TextStyle(fontSize: 15, color: _soft))),
        if (s.pays) ...[
          const SizedBox(height: 10),
          _tiles([
            _tile('Çalışma', _hours(s.minutes), '${s.days} gün'),
            _tile('Maaş', s.earned == null ? '–' : _round(s.earned!), s.rateChanged ? 'ücret değişti' : rate == null ? (s.note == null ? ' ' : 'ücret yok')
                : rate.$1 == 'Saatlik' ? 'saati ${_round(rate.$2)}' : 'haftası ${_round(rate.$2)}', _other(s.earned)),
          ]),
          const SizedBox(height: 9),
          _tiles([
            _tile('Alınan', _round(s.paid), hidden ? 'toplam' : kinds.isEmpty ? 'ödeme yok' : kinds.join(' + '), _other(s.paid)),
            // Purchases are always in lira (owner 2026-12-24).
            if (bought) _tile('Dükkan için', money(s.boughtCents).replaceFirst(',00', ''), s.bought.isEmpty ? 'alışveriş yok' : '${s.bought.length} alışveriş'),
          ]),
        ],
        if (s.note != null) Padding(padding: const EdgeInsets.only(top: 10), child: _Text(s.note!, style: const TextStyle(fontSize: 15))),
        if (s.minutes == 0 && !s.open) const Padding(padding: EdgeInsets.only(top: 10), child: _Text('Bu dönemde mesai kaydı yok', style: TextStyle(fontSize: 15))),
      ]),
      for (final w in s.weeks) _week(w),
      if (s.open) const Padding(padding: EdgeInsets.only(top: 8), child: _Text('Bitişi yazılmayan mesai toplama dahil değildir.', style: TextStyle(fontSize: 15, color: _soft))),
      ...list('Aldıkları', [for (final p in s.payments) if (advances || p['kind'] != 'Avans') p], (p) => _row([_dm('${p['paidOn']}'), tr('${p['kind'] ?? 'Ödeme'}', _lang), p['method'] == 'Havale/EFT' ? 'IBAN' : tr('${p['method'] ?? ''}', _lang),
        if (p['waiting'] == true) tr('POS bekleniyor', _lang)].join(' · '), money(_i(p['amountCents'])), other: _other(_i(p['amountCents'])))),
      if (bought) ...list('Dükkan için aldıkları', s.bought, (c) => _row(_own([_dm('${c['date']}'), '${c['what'] ?? ''}'.trim(), '${c['place'] ?? ''}'.trim()]
        .where((t) => t.isNotEmpty).join(' · ')), money(_i(c['amountCents'])))),
      _foot(),
    ];
  }

}

/// What a person bought for the shop, day by day, always in lira (owner
/// 2026-12-24): each purchase with what came back and what is left.
class ShopSlipPaper extends SlipPaper {
  const ShopSlipPaper(this.slip, {super.key, required super.printed, super.lang, super.blockKeys});
  final ShopSlip slip;

  Widget _buy(ShopBuy b) => Padding(padding: const EdgeInsets.only(bottom: 7), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    // The person's own words are not translated.
    _row(_own([b.what, b.place].where((t) => t.isNotEmpty).join(' · ')), money(b.total), style: SlipPaper._bold),
    for (final g in b.got) _row([tr('Alındı', _lang), if (g.method.isNotEmpty) g.method == 'Havale/EFT' ? 'IBAN' : tr(g.method, _lang), if (g.day.isNotEmpty) _dm(g.day)].join(' · '),
        money(g.cents), style: const TextStyle(fontSize: 15.5, color: _soft), start: 12),
    if (b.left > 0) b.got.isEmpty ? _row('Ödenmedi', '', style: const TextStyle(fontSize: 15.5, color: _soft), start: 12)
        : _row('Kalan', money(b.left), style: SlipPaper._bold.copyWith(fontSize: 15.5), start: 12),
  ]));

  @override
  List<Widget> blocks() {
    final s = slip, open = s.buys.where((b) => b.left > 0).length, back = s.buys.where((b) => b.received > 0).length;
    final days = <String, List<ShopBuy>>{};
    for (final b in s.buys) { days.putIfAbsent(b.day, () => []).add(b); }
    return [
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _head(s.name, 'Dükkan alışverişleri', _range(s.from, s.to)),
        const SizedBox(height: 14),
        _hero('Alacağı', money(s.left)),
        const SizedBox(height: 10),
        _tiles([
          _tile('Toplam alışveriş', money(s.total).replaceFirst(',00', ''), '${s.buys.length} alışveriş'),
          _tile('Alınan', money(s.received).replaceFirst(',00', ''), back == 0 ? 'ödeme yok' : open == 0 ? 'hepsi ödendi' : '$open bekliyor'),
        ]),
      ]),
      for (final MapEntry(key: day, value: buys) in days.entries)
        // A long day continues in the next block.
        for (var i = 0; i < buys.length; i += 8) Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (i == 0) _title(WorkFormat.day(day), money(buys.fold(0, (n, b) => n + b.total))),
          for (final b in buys.skip(i).take(8)) _buy(b),
        ]),
      _foot(),
    ];
  }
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
String slipFileName(PaySlip s) => _fileName('Maas-Fisi', s.name, s.from, s.to);

/// "Dukkan-Alisverisleri_Ayse-Ornek_2026-12-01_2026-12-24.pdf"
String shopSlipFileName(ShopSlip s) => _fileName('Dukkan-Alisverisleri', s.name, s.from, s.to);

String _fileName(String what, String person, String from, String to) {
  const plain = {'ç': 'c', 'ğ': 'g', 'ı': 'i', 'ö': 'o', 'ş': 's', 'ü': 'u', 'Ç': 'C', 'Ğ': 'G', 'İ': 'I', 'Ö': 'O', 'Ş': 'S', 'Ü': 'U'};
  final name = person.split('').map((c) => plain[c] ?? c).join().replaceAll(RegExp('[^A-Za-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  return [what, if (name.isNotEmpty) name, from, if (to != from) to].join('_') + '.pdf';
}

/// A longer language shrinks; it never loses its second line.
Widget _oneLine(String text) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1));

const _periods = ['Geçen hafta', 'Bu hafta', 'Bu ay', 'Geçen ay', 'Tarih seç'];
const _shopPeriods = ['Bu hafta', 'Geçen hafta', 'Bu ay', 'Geçen ay', 'Tümü', 'Tarih seç'];

/// What the person wants on the slips; kept on this phone.
class _SlipShows {
  static const _key = 'slip_shows', _storage = FlutterSecureStorage();
  bool advances = true, bought = true, openOnly = false;
  Future<void> load() async {
    try {
      final j = jsonDecode(await _storage.read(key: _key) ?? '{}') as Map;
      advances = j['advances'] != false;
      bought = j['bought'] != false;
      openOnly = j['openOnly'] == true;
    } catch (_) {/* everything is shown */}
  }

  Future<void> save() async {
    try {
      await _storage.write(key: _key, value: jsonEncode({'advances': advances, 'bought': bought, 'openOnly': openOnly}));
    } catch (_) {}
  }
}

const _always = '2020-01-01';

class PaySlipPage extends StatefulWidget {
  const PaySlipPage({super.key, required this.link, this.team = false, this.shop = false, this.person, this.week, this.now, this.save = saveFile, this.share});
  final CloudLink link;
  /// Yönetici: everybody on the payroll.
  final bool team;
  /// Opened at the purchases for the shop instead of the salary.
  final bool shop;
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
  late bool shop = widget.shop;
  final shows = _SlipShows();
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
    if (shop) {
      period = 'Bu ay';
      from = '${today.substring(0, 7)}-01';
      to = today;
    } else {
      from = widget.week ?? WorkFormat.addDays(monday, -7);
      to = WorkFormat.addDays(from, 6);
      period = from == monday ? 'Bu hafta' : from == WorkFormat.addDays(monday, -7) ? 'Geçen hafta' : 'Tarih seç';
    }
    unawaited(shows.load().then((_) => _rate()));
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
      final r = shop ? await store.loadShop() : await store.load(from, to);
      if (mounted && turn == _turn) setState(() => people = r);
    } catch (e) {
      if (mounted && turn == _turn) setState(() { people = null; error = e is FormatException ? e.message : 'Bağlantı kurulamadı.'; });
    } finally {
      if (mounted && turn == _turn) setState(() => loading = false);
    }
  }

  void _side(bool on) {
    if (on == shop) return;
    shop = on;
    unawaited(_pick(on ? 'Bu ay' : 'Geçen hafta'));
  }

  void _show(void Function() change) {
    setState(change);
    unawaited(shows.save());
  }

  Future<void> _pick(String p) async {
    final monday = WorkFormat.mondayOf(today), first = '${today.substring(0, 7)}-01';
    final before = WorkFormat.addDays(first, -1);
    var (a, b) = switch (p) {
      'Bu hafta' => (monday, WorkFormat.addDays(monday, 6)),
      'Geçen hafta' => (WorkFormat.addDays(monday, -7), WorkFormat.addDays(monday, -1)),
      'Bu ay' => (first, today),
      'Geçen ay' => ('${before.substring(0, 7)}-01', before),
      // The slip starts at the first purchase.
      'Tümü' => (_always, today),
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

  Future<void> _pdf(String name, String title, {required bool share, Future<Uint8List> Function()? makeBytes}) async {
    if (making) return;
    setState(() => making = true);
    final box = context.findRenderObject() as RenderBox?, page = ScaffoldMessenger.of(context);
    void say(String text, [SnackBarAction? action]) => page..clearSnackBars()..showSnackBar(SnackBar(content: Text(text), action: action));
    try {
      final bytes = await (makeBytes?.call() ?? slipPdf(_keys, title: title));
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
    } on FormatException catch (e) {
      if (mounted) say(e.message);
    } catch (_) {
      if (mounted) say('PDF hazırlanamadı. Tekrar deneyin.');
    } finally {
      if (mounted) setState(() => making = false);
    }
  }

  // Only the employee's own report. No identity data saved to cloud or device;
  // header fields are supplied for this single export and labelled as such.
  Future<void> _history(SlipPerson who) async {
    if (widget.team || shop || making || loading) return;
    final a = from, b = to;
    if (b.compareTo(today) > 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bugün veya daha eski bir bitiş tarihi seçin.')));
      return;
    }
    final fields = [
      TextEditingController(text: 'Nohut Falafel'),
      TextEditingController(),
      TextEditingController(text: 'Kemalpaşa Mah. Yeni Cd. No: 4/B, Serdivan/Sakarya'),
      TextEditingController(text: 'Gümrükönü'),
      TextEditingController(),
      TextEditingController(),
    ];
    const labels = ['İşletme / Employeur', 'İşveren adı', 'Adres', 'Vergi dairesi', 'Vergi no (isteğe bağlı)', 'TC/YKN (isteğe bağlı)'];
    final formKey = GlobalKey<FormState>();
    List<String>? values;
    try {
      values = await showDialog<List<String>>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Ödeme Geçmişi · A4'),
        content: SizedBox(width: 440, child: SingleChildScrollView(child: Form(key: formKey, child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Bu bilgiler yalnızca bu PDF için kullanılır. POS kayıt özeti resmi bordro veya banka dekontu değildir.'),
          const SizedBox(height: 12),
          for (var i = 0; i < fields.length; i++)
            TextFormField(controller: fields[i], maxLength: i == 4 || i == 5 ? 11 : 160,
              keyboardType: i >= 4 ? TextInputType.number : TextInputType.text,
              decoration: InputDecoration(labelText: labels[i]),
              validator: (v) {
                final value = (v ?? '').trim();
                if (i == 0 && value.isEmpty) return 'İşletme adı gerekli.';
                if (i == 4 && value.isNotEmpty && !RegExp(r'^\d{10,11} ?? const <SlipPerson>[];
    final who = all.where((p) => p.id == person).firstOrNull ?? (widget.team && person != null && all.isNotEmpty ? all.first : all.firstOrNull);
    final slip = who == null || shop ? null : PaySlip.of(who, from, to);
    final buys = who == null || !shop ? null : ShopSlip.of(who, from == _always ? null : from, to, openOnly: shows.openOnly);
    final empty = slip?.empty ?? buys?.empty ?? true, ready = !empty && !loading;
    final hm = _clock.toIso8601String().substring(11, 16);
    final printed = '${_dmy(today)} $hm';
    final SlipPaper? paper = slip != null ? PaySlipPaper(slip, lang: lang, currency: appCurrency, advances: shows.advances, bought: shows.bought, printed: printed, blockKeys: _keys)
        : buys != null ? ShopSlipPaper(buys, lang: lang, printed: printed, blockKeys: _keys) : null;
    void make({required bool share}) => _pdf(slip != null ? slipFileName(slip) : shopSlipFileName(buys!),
        '${who!.name} ${slip?.from ?? buys!.from} – ${slip?.to ?? buys!.to}', share: share);
    final start = buys?.from ?? (from == _always ? to : from);
    if (paper != null) {
      final n = paper.blocks().length;
      while (_keys.length < n) { _keys.add(GlobalKey()); }
      _keys.length = n;
    }
    final line = Divider(height: 1, color: nc.outline);
    Widget option(IconData icon, String title, Widget control, [String? note]) => ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: Row(children: [
      Icon(icon, size: 20, color: nc.heading), const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        if (note != null) Text(note, key: const ValueKey('slip-rate'), style: TextStyle(fontSize: 12.5, color: nc.muted)),
      ])),
      const SizedBox(width: 8), control,
    ]));
    Widget toggle(String key, IconData icon, String title, bool on, void Function(bool) change) =>
        option(icon, title, Switch(key: ValueKey('slip-show-$key'), value: on, onChanged: making ? null : (v) => _show(() => change(v))));
    Widget chips(List<Widget> of) => Wrap(spacing: 8, runSpacing: 8, children: of);
    return Scaffold(
      appBar: AppBar(title: Text(shop ? 'Dükkan alışverişleri' : 'Maaş Fişi'), actions: [
        IconButton(tooltip: 'Yenile', onPressed: loading ? null : () { store.forget(); _load(); }, icon: const Icon(Icons.sync)),
      ]),
      bottomNavigationBar: DecoratedBox(decoration: BoxDecoration(color: nc.card, border: Border(top: BorderSide(color: nc.outline))),
        child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 10), child: SizedBox(height: 50, child: Row(children: [
          Expanded(child: OutlinedButton.icon(key: const ValueKey('slip-share'), onPressed: !ready || making ? null : () => make(share: true),
              icon: const Icon(Icons.ios_share), label: _oneLine('Paylaş'))),
          const SizedBox(width: 10),
          Expanded(child: FilledButton.icon(key: const ValueKey('slip-pdf'), onPressed: !ready || making ? null : () => make(share: false),
              icon: making ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.download_rounded),
              label: _oneLine('PDF indir'))),
        ]))))),
      body: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SegmentedButton<bool>(key: const ValueKey('slip-side'), showSelectedIcon: false, segments: [
            ButtonSegment(value: false, icon: const Icon(Icons.receipt_long_outlined, size: 19), label: _oneLine('Maaş')),
            ButtonSegment(value: true, icon: const Icon(Icons.shopping_basket_outlined, size: 19), label: _oneLine('Dükkan alışverişleri')),
          ], selected: {shop}, onSelectionChanged: making ? null : (v) => _side(v.first)),
          const SizedBox(height: 10),
          chips([for (final p in shop ? _shopPeriods : _periods) ChoiceChip(key: ValueKey('slip-period-$p'), showCheckmark: false, label: Text(p), selected: period == p,
              onSelected: making ? null : (_) => _pick(p))]),
          Padding(padding: const EdgeInsets.only(top: 10, bottom: 10), child: Row(children: [
            Icon(Icons.date_range_outlined, size: 18, color: nc.muted), const SizedBox(width: 6),
            Expanded(child: Text('${WorkFormat.day(start)}${start == to ? '' : ' – ${WorkFormat.day(to)}'}', key: const ValueKey('slip-range'),
                style: TextStyle(color: nc.muted, fontWeight: FontWeight.w600))),
          ])),
          if (!widget.team && !shop && who != null)
            OutlinedButton.icon(key: const ValueKey('payment-history-a4'),
              onPressed: loading || making ? null : () => _history(who),
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('Ödeme Geçmişi · A4 PDF')),
          // Everything about the look of the slip in one place (owner 2026-12-24).
          Card(key: const ValueKey('slip-options'), margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 10, 4), child: Column(children: [
            option(Icons.translate, 'Fişin dili', PopupMenuButton<AppLang>(key: const ValueKey('slip-lang'), enabled: !making, initialValue: lang, tooltip: tr('Fişin dili'),
              onSelected: (l) => setState(() => lang = l),
              itemBuilder: (_) => [for (final l in AppLang.values) PopupMenuItem(key: ValueKey('slip-lang-${l.name}'), value: l, child: Text(_own(l.label)))],
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(_own(lang.label), style: TextStyle(fontWeight: FontWeight.w700, color: nc.ink)),
                Icon(Icons.arrow_drop_down, color: nc.muted),
              ])))),
            if (!shop && (who?.pays ?? false)) ...[
              line,
              option(Icons.currency_exchange, 'Para birimi', CurrencySwitch(keyPrefix: 'slip-currency-', onDark: false, enabled: !making, second: true),
                  appCurrency.picked == 'TRY' ? null : rateLine()),
              line, toggle('advances', Icons.payments_outlined, 'Avanslar', shows.advances, (v) => shows.advances = v),
              line, toggle('bought', Icons.shopping_basket_outlined, 'Dükkan alışverişleri', shows.bought, (v) => shows.bought = v),
            ],
            if (shop) ...[line, toggle('open', Icons.schedule, 'Yalnız ödenmeyenler', shows.openOnly, (v) => shows.openOnly = v)],
          ]))),
          if (shop && widget.team && start.compareTo(WorkFormat.addDays(today, -45)) < 0) Padding(padding: const EdgeInsets.only(top: 8),
              child: Text('Ödenmiş alışverişler yalnız son 45 gün için görünür.', style: TextStyle(fontSize: 12.5, color: nc.muted))),
          if (widget.team && all.length > 1) Padding(padding: const EdgeInsets.only(top: 4), child: chips([for (final p in all) ChoiceChip(
              key: ValueKey('slip-person-${p.id}'), showCheckmark: false, label: Text(_own(p.name)), selected: p.id == who?.id,
              onSelected: making ? null : (_) => setState(() => person = p.id))])),
          const SizedBox(height: 12),
          if (loading) const LinearProgressIndicator(),
          if (error != null) Card(child: NohutEmpty(icon: Icons.cloud_off_outlined, message: error!, action: 'Tekrar dene', onAction: _load)),
          if (!loading && error == null && empty) Card(child: NohutEmpty(icon: shop ? Icons.shopping_basket_outlined : Icons.receipt_long_outlined,
              message: shop ? 'Bu dönemde dükkan için alışveriş yok.' : 'Bu dönemde mesai veya ödeme kaydı yok.')),
          if (paper != null && !empty) Container(key: const ValueKey('slip-paper'), padding: const EdgeInsets.fromLTRB(14, 18, 14, 18),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: nc.outline)),
            child: FittedBox(fit: BoxFit.fitWidth, child: paper)),
        ])))),
    );
  }
}
).hasMatch(value)) return '10 veya 11 rakam girin.';
                if (i == 5 && value.isNotEmpty && !RegExp(r'^\d{11} ?? const <SlipPerson>[];
    final who = all.where((p) => p.id == person).firstOrNull ?? (widget.team && person != null && all.isNotEmpty ? all.first : all.firstOrNull);
    final slip = who == null || shop ? null : PaySlip.of(who, from, to);
    final buys = who == null || !shop ? null : ShopSlip.of(who, from == _always ? null : from, to, openOnly: shows.openOnly);
    final empty = slip?.empty ?? buys?.empty ?? true, ready = !empty && !loading;
    final hm = _clock.toIso8601String().substring(11, 16);
    final printed = '${_dmy(today)} $hm';
    final SlipPaper? paper = slip != null ? PaySlipPaper(slip, lang: lang, currency: appCurrency, advances: shows.advances, bought: shows.bought, printed: printed, blockKeys: _keys)
        : buys != null ? ShopSlipPaper(buys, lang: lang, printed: printed, blockKeys: _keys) : null;
    void make({required bool share}) => _pdf(slip != null ? slipFileName(slip) : shopSlipFileName(buys!),
        '${who!.name} ${slip?.from ?? buys!.from} – ${slip?.to ?? buys!.to}', share: share);
    final start = buys?.from ?? (from == _always ? to : from);
    if (paper != null) {
      final n = paper.blocks().length;
      while (_keys.length < n) { _keys.add(GlobalKey()); }
      _keys.length = n;
    }
    final line = Divider(height: 1, color: nc.outline);
    Widget option(IconData icon, String title, Widget control, [String? note]) => ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: Row(children: [
      Icon(icon, size: 20, color: nc.heading), const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        if (note != null) Text(note, key: const ValueKey('slip-rate'), style: TextStyle(fontSize: 12.5, color: nc.muted)),
      ])),
      const SizedBox(width: 8), control,
    ]));
    Widget toggle(String key, IconData icon, String title, bool on, void Function(bool) change) =>
        option(icon, title, Switch(key: ValueKey('slip-show-$key'), value: on, onChanged: making ? null : (v) => _show(() => change(v))));
    Widget chips(List<Widget> of) => Wrap(spacing: 8, runSpacing: 8, children: of);
    return Scaffold(
      appBar: AppBar(title: Text(shop ? 'Dükkan alışverişleri' : 'Maaş Fişi'), actions: [
        IconButton(tooltip: 'Yenile', onPressed: loading ? null : () { store.forget(); _load(); }, icon: const Icon(Icons.sync)),
      ]),
      bottomNavigationBar: DecoratedBox(decoration: BoxDecoration(color: nc.card, border: Border(top: BorderSide(color: nc.outline))),
        child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 10), child: SizedBox(height: 50, child: Row(children: [
          Expanded(child: OutlinedButton.icon(key: const ValueKey('slip-share'), onPressed: !ready || making ? null : () => make(share: true),
              icon: const Icon(Icons.ios_share), label: _oneLine('Paylaş'))),
          const SizedBox(width: 10),
          Expanded(child: FilledButton.icon(key: const ValueKey('slip-pdf'), onPressed: !ready || making ? null : () => make(share: false),
              icon: making ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.download_rounded),
              label: _oneLine('PDF indir'))),
        ]))))),
      body: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SegmentedButton<bool>(key: const ValueKey('slip-side'), showSelectedIcon: false, segments: [
            ButtonSegment(value: false, icon: const Icon(Icons.receipt_long_outlined, size: 19), label: _oneLine('Maaş')),
            ButtonSegment(value: true, icon: const Icon(Icons.shopping_basket_outlined, size: 19), label: _oneLine('Dükkan alışverişleri')),
          ], selected: {shop}, onSelectionChanged: making ? null : (v) => _side(v.first)),
          const SizedBox(height: 10),
          chips([for (final p in shop ? _shopPeriods : _periods) ChoiceChip(key: ValueKey('slip-period-$p'), showCheckmark: false, label: Text(p), selected: period == p,
              onSelected: making ? null : (_) => _pick(p))]),
          Padding(padding: const EdgeInsets.only(top: 10, bottom: 10), child: Row(children: [
            Icon(Icons.date_range_outlined, size: 18, color: nc.muted), const SizedBox(width: 6),
            Expanded(child: Text('${WorkFormat.day(start)}${start == to ? '' : ' – ${WorkFormat.day(to)}'}', key: const ValueKey('slip-range'),
                style: TextStyle(color: nc.muted, fontWeight: FontWeight.w600))),
          ])),
          // Everything about the look of the slip in one place (owner 2026-12-24).
          Card(key: const ValueKey('slip-options'), margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 10, 4), child: Column(children: [
            option(Icons.translate, 'Fişin dili', PopupMenuButton<AppLang>(key: const ValueKey('slip-lang'), enabled: !making, initialValue: lang, tooltip: tr('Fişin dili'),
              onSelected: (l) => setState(() => lang = l),
              itemBuilder: (_) => [for (final l in AppLang.values) PopupMenuItem(key: ValueKey('slip-lang-${l.name}'), value: l, child: Text(_own(l.label)))],
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(_own(lang.label), style: TextStyle(fontWeight: FontWeight.w700, color: nc.ink)),
                Icon(Icons.arrow_drop_down, color: nc.muted),
              ])))),
            if (!shop && (who?.pays ?? false)) ...[
              line,
              option(Icons.currency_exchange, 'Para birimi', CurrencySwitch(keyPrefix: 'slip-currency-', onDark: false, enabled: !making, second: true),
                  appCurrency.picked == 'TRY' ? null : rateLine()),
              line, toggle('advances', Icons.payments_outlined, 'Avanslar', shows.advances, (v) => shows.advances = v),
              line, toggle('bought', Icons.shopping_basket_outlined, 'Dükkan alışverişleri', shows.bought, (v) => shows.bought = v),
            ],
            if (shop) ...[line, toggle('open', Icons.schedule, 'Yalnız ödenmeyenler', shows.openOnly, (v) => shows.openOnly = v)],
          ]))),
          if (shop && widget.team && start.compareTo(WorkFormat.addDays(today, -45)) < 0) Padding(padding: const EdgeInsets.only(top: 8),
              child: Text('Ödenmiş alışverişler yalnız son 45 gün için görünür.', style: TextStyle(fontSize: 12.5, color: nc.muted))),
          if (widget.team && all.length > 1) Padding(padding: const EdgeInsets.only(top: 4), child: chips([for (final p in all) ChoiceChip(
              key: ValueKey('slip-person-${p.id}'), showCheckmark: false, label: Text(_own(p.name)), selected: p.id == who?.id,
              onSelected: making ? null : (_) => setState(() => person = p.id))])),
          const SizedBox(height: 12),
          if (loading) const LinearProgressIndicator(),
          if (error != null) Card(child: NohutEmpty(icon: Icons.cloud_off_outlined, message: error!, action: 'Tekrar dene', onAction: _load)),
          if (!loading && error == null && empty) Card(child: NohutEmpty(icon: shop ? Icons.shopping_basket_outlined : Icons.receipt_long_outlined,
              message: shop ? 'Bu dönemde dükkan için alışveriş yok.' : 'Bu dönemde mesai veya ödeme kaydı yok.')),
          if (paper != null && !empty) Container(key: const ValueKey('slip-paper'), padding: const EdgeInsets.fromLTRB(14, 18, 14, 18),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: nc.outline)),
            child: FittedBox(fit: BoxFit.fitWidth, child: paper)),
        ])))),
    );
  }
}
).hasMatch(value)) return '11 rakam girin.';
                return null;
              }),
        ])))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
          FilledButton(onPressed: () {
            if (formKey.currentState?.validate() == true) Navigator.pop(ctx, fields.map((f) => f.text.trim()).toList());
          }, child: const Text('PDF indir')),
        ],
      ));
    } finally {
      for (final field in fields) { field.dispose(); }
    }
    if (!mounted || values == null) return;
    final header = values;
    await _pdf('Odeme-Gecmisi_${a}_${b}.pdf', 'Ödeme Geçmişi', share: false, makeBytes: () async {
      final money = await loadMoney(widget.link);
      final report = PaymentHistory.fromMoney(money, team: false, employeeId: who.id, from: a, to: b, today: today);
      if (report.records.isEmpty) throw const FormatException('Bu dönemde kayıtlı ödeme bulunamadı.');
      return paymentHistoryPdf(report, employee: who.name, from: a, to: b, prepared: today,
        business: header[0], issuer: header[1], address: header[2],
        taxOffice: header[3], taxId: header[4], employeeIdentity: header[5]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, all = people ?? const <SlipPerson>[];
    final who = all.where((p) => p.id == person).firstOrNull ?? (widget.team && person != null && all.isNotEmpty ? all.first : all.firstOrNull);
    final slip = who == null || shop ? null : PaySlip.of(who, from, to);
    final buys = who == null || !shop ? null : ShopSlip.of(who, from == _always ? null : from, to, openOnly: shows.openOnly);
    final empty = slip?.empty ?? buys?.empty ?? true, ready = !empty && !loading;
    final hm = _clock.toIso8601String().substring(11, 16);
    final printed = '${_dmy(today)} $hm';
    final SlipPaper? paper = slip != null ? PaySlipPaper(slip, lang: lang, currency: appCurrency, advances: shows.advances, bought: shows.bought, printed: printed, blockKeys: _keys)
        : buys != null ? ShopSlipPaper(buys, lang: lang, printed: printed, blockKeys: _keys) : null;
    void make({required bool share}) => _pdf(slip != null ? slipFileName(slip) : shopSlipFileName(buys!),
        '${who!.name} ${slip?.from ?? buys!.from} – ${slip?.to ?? buys!.to}', share: share);
    final start = buys?.from ?? (from == _always ? to : from);
    if (paper != null) {
      final n = paper.blocks().length;
      while (_keys.length < n) { _keys.add(GlobalKey()); }
      _keys.length = n;
    }
    final line = Divider(height: 1, color: nc.outline);
    Widget option(IconData icon, String title, Widget control, [String? note]) => ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: Row(children: [
      Icon(icon, size: 20, color: nc.heading), const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        if (note != null) Text(note, key: const ValueKey('slip-rate'), style: TextStyle(fontSize: 12.5, color: nc.muted)),
      ])),
      const SizedBox(width: 8), control,
    ]));
    Widget toggle(String key, IconData icon, String title, bool on, void Function(bool) change) =>
        option(icon, title, Switch(key: ValueKey('slip-show-$key'), value: on, onChanged: making ? null : (v) => _show(() => change(v))));
    Widget chips(List<Widget> of) => Wrap(spacing: 8, runSpacing: 8, children: of);
    return Scaffold(
      appBar: AppBar(title: Text(shop ? 'Dükkan alışverişleri' : 'Maaş Fişi'), actions: [
        IconButton(tooltip: 'Yenile', onPressed: loading ? null : () { store.forget(); _load(); }, icon: const Icon(Icons.sync)),
      ]),
      bottomNavigationBar: DecoratedBox(decoration: BoxDecoration(color: nc.card, border: Border(top: BorderSide(color: nc.outline))),
        child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 10), child: SizedBox(height: 50, child: Row(children: [
          Expanded(child: OutlinedButton.icon(key: const ValueKey('slip-share'), onPressed: !ready || making ? null : () => make(share: true),
              icon: const Icon(Icons.ios_share), label: _oneLine('Paylaş'))),
          const SizedBox(width: 10),
          Expanded(child: FilledButton.icon(key: const ValueKey('slip-pdf'), onPressed: !ready || making ? null : () => make(share: false),
              icon: making ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.download_rounded),
              label: _oneLine('PDF indir'))),
        ]))))),
      body: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SegmentedButton<bool>(key: const ValueKey('slip-side'), showSelectedIcon: false, segments: [
            ButtonSegment(value: false, icon: const Icon(Icons.receipt_long_outlined, size: 19), label: _oneLine('Maaş')),
            ButtonSegment(value: true, icon: const Icon(Icons.shopping_basket_outlined, size: 19), label: _oneLine('Dükkan alışverişleri')),
          ], selected: {shop}, onSelectionChanged: making ? null : (v) => _side(v.first)),
          const SizedBox(height: 10),
          chips([for (final p in shop ? _shopPeriods : _periods) ChoiceChip(key: ValueKey('slip-period-$p'), showCheckmark: false, label: Text(p), selected: period == p,
              onSelected: making ? null : (_) => _pick(p))]),
          Padding(padding: const EdgeInsets.only(top: 10, bottom: 10), child: Row(children: [
            Icon(Icons.date_range_outlined, size: 18, color: nc.muted), const SizedBox(width: 6),
            Expanded(child: Text('${WorkFormat.day(start)}${start == to ? '' : ' – ${WorkFormat.day(to)}'}', key: const ValueKey('slip-range'),
                style: TextStyle(color: nc.muted, fontWeight: FontWeight.w600))),
          ])),
          // Everything about the look of the slip in one place (owner 2026-12-24).
          Card(key: const ValueKey('slip-options'), margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 10, 4), child: Column(children: [
            option(Icons.translate, 'Fişin dili', PopupMenuButton<AppLang>(key: const ValueKey('slip-lang'), enabled: !making, initialValue: lang, tooltip: tr('Fişin dili'),
              onSelected: (l) => setState(() => lang = l),
              itemBuilder: (_) => [for (final l in AppLang.values) PopupMenuItem(key: ValueKey('slip-lang-${l.name}'), value: l, child: Text(_own(l.label)))],
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(_own(lang.label), style: TextStyle(fontWeight: FontWeight.w700, color: nc.ink)),
                Icon(Icons.arrow_drop_down, color: nc.muted),
              ])))),
            if (!shop && (who?.pays ?? false)) ...[
              line,
              option(Icons.currency_exchange, 'Para birimi', CurrencySwitch(keyPrefix: 'slip-currency-', onDark: false, enabled: !making, second: true),
                  appCurrency.picked == 'TRY' ? null : rateLine()),
              line, toggle('advances', Icons.payments_outlined, 'Avanslar', shows.advances, (v) => shows.advances = v),
              line, toggle('bought', Icons.shopping_basket_outlined, 'Dükkan alışverişleri', shows.bought, (v) => shows.bought = v),
            ],
            if (shop) ...[line, toggle('open', Icons.schedule, 'Yalnız ödenmeyenler', shows.openOnly, (v) => shows.openOnly = v)],
          ]))),
          if (shop && widget.team && start.compareTo(WorkFormat.addDays(today, -45)) < 0) Padding(padding: const EdgeInsets.only(top: 8),
              child: Text('Ödenmiş alışverişler yalnız son 45 gün için görünür.', style: TextStyle(fontSize: 12.5, color: nc.muted))),
          if (widget.team && all.length > 1) Padding(padding: const EdgeInsets.only(top: 4), child: chips([for (final p in all) ChoiceChip(
              key: ValueKey('slip-person-${p.id}'), showCheckmark: false, label: Text(_own(p.name)), selected: p.id == who?.id,
              onSelected: making ? null : (_) => setState(() => person = p.id))])),
          const SizedBox(height: 12),
          if (loading) const LinearProgressIndicator(),
          if (error != null) Card(child: NohutEmpty(icon: Icons.cloud_off_outlined, message: error!, action: 'Tekrar dene', onAction: _load)),
          if (!loading && error == null && empty) Card(child: NohutEmpty(icon: shop ? Icons.shopping_basket_outlined : Icons.receipt_long_outlined,
              message: shop ? 'Bu dönemde dükkan için alışveriş yok.' : 'Bu dönemde mesai veya ödeme kaydı yok.')),
          if (paper != null && !empty) Container(key: const ValueKey('slip-paper'), padding: const EdgeInsets.fromLTRB(14, 18, 14, 18),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: nc.outline)),
            child: FittedBox(fit: BoxFit.fitWidth, child: paper)),
        ])))),
    );
  }
}
