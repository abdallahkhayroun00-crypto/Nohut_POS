/// Ayarlar › Yazıcı & Fiş (owner 2026-12-22): one printer, one test slip, the
/// paper measures and the slip itself, live. The old second test and the status text
/// that repeated the printer name are gone.
library;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'nohut_ui.dart' show NohutChip;
import 'operations.dart' show billText;
import 'operations_ui.dart';
import 'pos_logic.dart';
import 'printer_management.dart';
import 'receipt_layout.dart';
import 'receipt_preview.dart';

/// Payment slips the POS sent but could not confirm.
List<Json> unclearPrintJobs(Json state) => [
  for (final j in asMaps(state['printJobs']))
    if (j['kind'] == 'paymentReceipt' && j['state'] == 'Kontrol gerekli') j,
];

/// One measure: setting key, name, default, smallest, largest, one press.
typedef _Measure = ({String key, String label, double base, double min, double max, double step});

const _Measure _paper = (key: 'paperWidthMm', label: 'Kağıt genişliği', base: 57, min: 40, max: 80, step: 1),
    _print = (key: 'printableWidthMm', label: 'Baskı genişliği', base: 48, min: 30, max: 48, step: 1),
    _logo = (key: 'receiptLogoMm', label: 'Logo', base: 18, min: 10, max: 25, step: 1),
    _side = (key: 'receiptSidePaddingMm', label: 'Yan boşluk', base: 3, min: 0, max: 8, step: .5),
    _shift = (key: 'receiptOffsetMm', label: 'Yatay konum', base: 0, min: -10, max: 10, step: .5),
    _edge = (key: 'receiptMarginMm', label: 'Üst ve alt boşluk', base: 4, min: 2, max: 10, step: .5),
    _part = (key: 'receiptMaxPartMm', label: 'Parça uzunluğu', base: ReceiptSplit.defaultMaxPartMm,
        min: ReceiptSplit.minMm, max: ReceiptSplit.maxMm, step: 10),
    _lead = (key: 'receiptTopLeadMm', label: 'Boş başlangıç', base: ReceiptSplit.defaultTopLeadMm,
        min: 0, max: ReceiptSplit.maxTopLeadMm, step: 1);

String _mmText(double v) => v == v.roundToDouble() ? '${v.round()}' : '$v'.replaceAll('.', ',');

enum _Sample { short, long, last }

/// Every measure has − and + and the slip beside it changes at once; arrows
/// move the slip on the paper (owner 2026-12-23).
class ReceiptSettings extends StatefulWidget {
  const ReceiptSettings({super.key, required this.state, required this.edit});
  final Json state;
  final EditState edit;
  @override
  State<ReceiptSettings> createState() => _ReceiptSettingsState();
}

class _ReceiptSettingsState extends State<ReceiptSettings> {
  final _scroll = ScrollController();
  _Sample sample = _Sample.short;
  Json get state => widget.state;
  EditState get edit => widget.edit;
  Map get settings => state['settings'] as Map? ?? const {};
  bool get escpos => settings['receiptTransport'] == 'escpos';

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _set(void Function(Map cfg) change) => edit((s) =>
      change(s.putIfAbsent('settings', () => <String, dynamic>{}) as Map));

  double _value(_Measure m) => (settings[m.key] as num? ?? m.base).toDouble();

  /// Why [v] does not fit, or null. The printer's own rules decide.
  String? _refused(_Measure m, double v) {
    if (v < m.min || v > m.max) return '${m.label} ${_mmText(m.min)}–${_mmText(m.max)} mm olmalı';
    if (escpos && m.key == _shift.key && v != 0) return 'ESC/POS yazdırmada fiş sağa sola kaydırılamaz';
    try {
      final next = {...settings, m.key: v};
      ReceiptDimensions(next);
      ReceiptSplit(next);
      return null;
    } on FormatException {
      return 'Bu ölçü kağıda sığmıyor. Önce diğer ölçüleri değiştirin.';
    }
  }

  void _put(_Measure m, double v) {
    _set((cfg) {
      cfg[m.key] = v == v.roundToDouble() ? v.round() : v;
      cfg['receiptScale'] = 'actual';
    });
    // These two only show on a long slip.
    if (m.key == _part.key || m.key == _lead.key) setState(() => sample = _Sample.long);
  }

  /// null: the button is off, nothing further fits.
  VoidCallback? _move(_Measure m, int direction) {
    final v = _value(m) + direction * m.step;
    return _refused(m, v) != null ? null : () => _put(m, v);
  }

  Future<void> _type(_Measure m) async {
    final v = await askFields(context, m.label, [('${m.label} (mm)', _mmText(_value(m)))], validate: (v) {
      final mm = double.tryParse(v.first.trim().replaceAll(',', '.'));
      return mm == null || !mm.isFinite ? 'Bir sayı yazın' : _refused(m, mm);
    });
    if (v != null && mounted) _put(m, double.parse(v.first.trim().replaceAll(',', '.')));
  }

  Future<void> _defaults() async {
    if (!await confirmAction(context, 'Varsayılan ölçülere dön?',
        'Kağıt 57, baskı 48, logo 18, yan boşluk 3, üst ve alt boşluk 4 mm olur; fiş ortalanır.')) return;
    _set((cfg) {
      for (final m in [_paper, _print, _logo, _side, _shift, _edge, _part, _lead]) {
        cfg[m.key] = m.base.round();
      }
    });
  }

  Future<void> _retry(BuildContext context, Json j) async {
    if (!await confirmAction(context, 'Tekrar yazdır?',
        'Aynı çıktı iki kez basılabilir. Önce yazıcıyı kontrol edin.')) return;
    edit((s) {
      final job = (s['printJobs'] as List).cast<Map>()
          .firstWhere((x) => x['receiptRequestId'] == j['receiptRequestId']);
      if (job['state'] != 'Kontrol gerekli') throw const FormatException('Durum değişti');
      job['state'] = 'Bekliyor';
    });
  }

  Future<void> _reviewLink(BuildContext context, Map settings) async {
    final v = await askFields(context, 'Kodun bağlantısı', [
      ('Bağlantı (boş bırakırsanız Google Haritalar sayfanız)', '${settings['receiptReviewUrl'] ?? ''}'),
    ], validate: (v) => v.first.trim().isEmpty || isReviewLink(v.first.trim()) ? null : 'Bağlantı https:// ile başlamalı');
    if (v != null) _set((cfg) => cfg['receiptReviewUrl'] = v.first.trim());
  }

  Widget _button(String key, IconData icon, String tip, VoidCallback? onTap) => IconButton.outlined(
    key: ValueKey(key), tooltip: tip, onPressed: onTap, iconSize: 21,
    style: IconButton.styleFrom(fixedSize: const Size(44, 44), minimumSize: const Size(44, 44), padding: EdgeInsets.zero,
      foregroundColor: NohutBrand.green, side: const BorderSide(color: Ledger.rule)),
    icon: Icon(icon));

  Widget _stepper(_Measure m, {String? note, double indent = 0, bool rule = true}) => LedgerLine(
    label: m.label, note: note, indent: indent, rule: rule,
    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
      _button('${m.key}-minus', Icons.remove, '${m.label}: azalt', _move(m, -1)),
      Tooltip(message: 'Sayıyı yaz', child: InkWell(key: ValueKey('${m.key}-value'), onTap: () => _type(m),
        borderRadius: BorderRadius.circular(NohutBrand.controlRadius),
        child: SizedBox(width: 82, height: 44, child: Center(child: Text('${_mmText(_value(m))} mm', style: Ledger.figure(16)))))),
      _button('${m.key}-plus', Icons.add, '${m.label}: artır', _move(m, 1)),
    ]));

  /// The arrows move the slip the way they point.
  Widget _position() {
    final shift = _value(_shift), centred = shift == 0 && _value(_edge) == _edge.base;
    return Row(children: [
      Column(mainAxisSize: MainAxisSize.min, children: [
        _button('receipt-up', Icons.arrow_upward, 'Yukarı', _move(_edge, -1)),
        const SizedBox(height: 4),
        Row(mainAxisSize: MainAxisSize.min, children: [
          _button('receipt-left', Icons.arrow_back, 'Sola', _move(_shift, -1)),
          const SizedBox(width: 4),
          _button('receipt-centre', Icons.filter_center_focus, 'Ortala', centred ? null : () => _set((cfg) {
            cfg[_shift.key] = 0;
            cfg[_edge.key] = _edge.base.round();
          })),
          const SizedBox(width: 4),
          _button('receipt-right', Icons.arrow_forward, 'Sağa', _move(_shift, 1)),
        ]),
        const SizedBox(height: 4),
        _button('receipt-down', Icons.arrow_downward, 'Aşağı', _move(_edge, 1)),
      ]),
      const SizedBox(width: 18),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Fişin yeri', style: Ledger.title(16)),
        const SizedBox(height: 6),
        Text(shift == 0 ? 'Yatayda ortada' : '${_mmText(shift.abs())} mm ${shift > 0 ? 'sağda' : 'solda'}',
          key: const ValueKey('receipt-shift-text'), style: Ledger.body),
        Text('Üst ve alt boşluk ${_mmText(_value(_edge))} mm', key: const ValueKey('receipt-edge-text'), style: Ledger.body),
        if (escpos) ...[const SizedBox(height: 4), const Text('ESC/POS yazdırmada fiş sağa sola kaydırılamaz.', style: Ledger.small)],
      ])),
    ]);
  }

  static Json _example(List<(String, int, int)> lines) => {
    'id': 1, 'dailyNumber': 1, 'source': 'Masa', 'table': 3, 'createdAt': '2026-11-18T09:00:00Z',
    'batches': [{'id': 1, 'lines': [for (final (name, qty, price) in lines) {'name': name, 'qty': qty, 'price': price}]}],
    'payments': [{'method': 'Nakit', 'amount': lines.fold<int>(0, (sum, l) => sum + l.$2 * l.$3)}],
  };
  static final _short = _example(const [('Falafel Dürüm', 1, 140), ('Ek Lavaş', 1, 10)]);
  static final _long = _example(const [('Falafel Dürüm', 4, 140), ('Vegan Falafel Dürüm', 2, 150), ('Nohut Özel Dürüm', 3, 170),
    ('Patatesli Falafel Dürüm', 2, 150), ('Falafel Porsiyon', 2, 220), ('Humus', 3, 120), ('Mutabbel', 2, 120), ('Ek Lavaş', 6, 10),
    ('Patates Kızartması', 3, 90), ('Mercimek Çorbası', 4, 80), ('Ayran', 6, 30), ('Kola', 4, 50), ('Şalgam', 2, 40), ('Su', 5, 15),
    ('Çay', 8, 15), ('Büyük Çay', 2, 20), ('Künefe', 2, 150), ('Türk Kahvesi', 3, 60)]);

  /// The newest order of the restaurant itself.
  Json? get _last => asMaps(state['orders']).where((o) => (o['source'] == 'Masa' || o['source'] == 'Gel-Al') &&
      asMaps(o['batches']).any((b) => asMaps(b['lines']).isNotEmpty)).lastOrNull;

  @override
  Widget build(BuildContext context) {
    final split = settings['receiptSplitLong'] != false, last = _last;
    final shown = sample == _Sample.last && last == null ? _Sample.short : sample;
    final unclear = unclearPrintJobs(state);
    Widget sheet(List<Widget> children) => LedgerSheet(child: Material(type: MaterialType.transparency,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)));
    final controls = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      sheet([
        LedgerHead(title: 'Ölçüler', size: 19, trailing: TextButton(key: const ValueKey('receipt-defaults'),
          style: TextButton.styleFrom(minimumSize: const Size(0, 26), padding: const EdgeInsets.symmetric(horizontal: 8),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap),
          onPressed: _defaults, child: const Text('Varsayılana dön'))),
        _stepper(_paper),
        _stepper(_print, note: 'Önizlemede kesikli çizgilerin arası.'),
        _stepper(_logo),
        _stepper(_side, note: 'Yazıların sağında ve solunda kalan boşluk.', rule: false),
      ]),
      const SizedBox(height: 14),
      sheet([
        const LedgerHead(title: 'Uzun fiş', size: 19),
        LedgerLine(label: 'Uzun fişi böl', rule: split,
          note: split ? 'Uzun fiş arka arkaya parçalar halinde çıkar; satır kesilmez.'
              : 'Uzun fiş tek parça gider; yazıcı reddederse çıkmayabilir.',
          trailing: Switch.adaptive(key: const ValueKey('receipt-split-long'), value: split,
            onChanged: (v) => _set((cfg) => cfg['receiptSplitLong'] = v))),
        if (split) KeyedSubtree(key: const ValueKey('receipt-part-length'),
          child: _stepper(_part, note: 'Bir parça en fazla bu kadar uzun olur.', rule: !escpos)),
        if (split && !escpos) _stepper(_lead, note: 'Her parçanın başında. Logo ya da bir satır kesilirse artırın, fazla boşluk çıkarsa azaltın.', rule: false),
      ]),
      const SizedBox(height: 14),
      sheet([
        const LedgerHead(title: 'Yazdırma ve yorum kodu', size: 19),
        LedgerLine(label: 'Yazdırma yöntemi',
          note: escpos ? 'Sayfa uzunluğu sınırı yok. Yazıcı fiş modunda olmalı, etiket modunda değil.'
              : 'Fiş, resim olarak Windows sürücüsüne gider.',
          trailing: SizedBox(width: 130, child: DropdownButton<String>(isExpanded: true,
            key: ValueKey('receipt-transport-${escpos ? 'escpos' : 'windows'}'),
            value: escpos ? 'escpos' : 'windows',
            underline: const SizedBox.shrink(),
            items: const [
              DropdownMenuItem(value: 'windows', child: Text('Windows', overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: 'escpos', child: Text('ESC/POS', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) {
              if (v != null) {
                _set((cfg) {
                  cfg['receiptTransport'] = v;
                  if (v == 'escpos') cfg['receiptOffsetMm'] = 0;
                });
              }
            }))),
        LedgerLine(label: 'Google yorum kodu', rule: false,
          note: settings['receiptReviewQr'] == false ? 'Kapalı. Fişin altında kod çıkmaz.'
              : 'Masa, Gel-Al ve online fişlerin altında çıkar. Müşteri okutunca Google’daki sayfanız açılır.',
          trailing: Switch.adaptive(key: const ValueKey('receipt-review-qr'), value: settings['receiptReviewQr'] != false,
            onChanged: (v) => _set((cfg) => cfg['receiptReviewQr'] = v))),
        if (settings['receiptReviewQr'] != false) LedgerLine(label: 'Kodun bağlantısı', rule: false, indent: 16,
          note: isReviewLink('${settings['receiptReviewUrl'] ?? ''}') ? '${settings['receiptReviewUrl']}' : 'Nohut Falafel · Google Haritalar',
          trailing: TextButton(key: const ValueKey('receipt-review-link'),
            onPressed: () => _reviewLink(context, settings), child: const Text('Değiştir'))),
      ]),
    ]);
    Widget chip(_Sample s, String label) => NohutChip(key: ValueKey('receipt-sample-${s.name}'), label: label,
      selected: shown == s, onTap: () => setState(() => sample = s));
    final preview = sheet([
      const LedgerHead(title: 'Canlı önizleme', size: 19, subtitle: 'Yazıcıdan çıkacak fişin aynısı. Değişiklik hemen kaydedilir.'),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 6, children: [
        chip(_Sample.short, 'Kısa fiş'),
        chip(_Sample.long, 'Uzun fiş'),
        if (last != null) chip(_Sample.last, 'Son sipariş'),
      ]),
      const SizedBox(height: 12),
      _position(),
      const SizedBox(height: 14),
      Container(height: 560, decoration: BoxDecoration(color: Ledger.wash, borderRadius: BorderRadius.circular(NohutBrand.controlRadius)),
        clipBehavior: Clip.antiAlias,
        child: Scrollbar(controller: _scroll, thumbVisibility: true, child: SingleChildScrollView(controller: _scroll,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 4), child: Center(child: ReceiptPaper(settings: settings,
            text: billText(switch (shown) { _Sample.short => _short, _Sample.long => _long, _Sample.last => last! })))))),
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (unclear.isNotEmpty) ...[
        LedgerSheet(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          LedgerHead(title: 'Çıkıp çıkmadığı belli olmayan fişler', size: 19, kicker: '${unclear.length} fiş'),
          for (final j in unclear)
            LedgerLine(label: 'Fiş çıktısını kontrol edin', note: '${j['error'] ?? ''}',
              trailing: TextButton(onPressed: () => _retry(context, j),
                child: const Text('Kontrol Ettim · Yeniden Dene'))),
        ])),
        const SizedBox(height: 14),
      ],
      PrinterManagementPanel(state: state, edit: edit),
      const SizedBox(height: 14),
      LayoutBuilder(builder: (context, box) => box.maxWidth < 690
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [preview, const SizedBox(height: 14), controls])
        : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: controls), const SizedBox(width: 16), SizedBox(width: box.maxWidth < 900 ? 330 : 400, child: preview)])),
      const SizedBox(height: 14),
      const LedgerNote('Masa ve Gel-Al fişi siz isteyince basılır. Trendyol Go fişi, sipariş kabul edilince '
        'bir kez kendiliğinden basılır. Bu fişler mali fiş değildir.', title: 'Fiş ne zaman çıkar?'),
    ]);
  }
}
