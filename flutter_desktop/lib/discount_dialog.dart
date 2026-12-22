import 'package:flutter/material.dart';

import 'package:nohut_core/dish_options.dart';

import 'operations.dart' show CheckLine;
import 'brand.dart';
import 'pos_logic.dart' show cents, formatTry;

/// İndirim % for a bill: quick percentages or any whole number, plus the
/// reason that goes on the receipt and in the order history. Returns
/// `(percent, reason, products)`; percent 0 removes the discount and an empty
/// product set means the whole bill (owner 2026-12-22: all or chosen products).
class DiscountDialog extends StatefulWidget {
  const DiscountDialog({super.key, required this.grossCents, this.lines = const [], this.initialPercent = 0, this.initialReason = ''});

  final int grossCents;
  final List<CheckLine> lines;
  final int initialPercent;
  final String initialReason;

  @override
  State<DiscountDialog> createState() => _DiscountDialogState();
}

class _DiscountDialogState extends State<DiscountDialog> {
  late final percent = TextEditingController(text: widget.initialPercent == 0 ? '' : '${widget.initialPercent}');
  late final reason = TextEditingController(text: widget.initialReason);

  final chosen = <String>{};
  bool byProduct = false;

  static int _full(CheckLine l) => cents(l.line['basePrice'] ?? l.line['price']) * (l.line['qty'] as int);
  static PriceNote _price(CheckLine l) => priceOfNote('${l.line['note'] ?? ''}');

  int? get _value {
    final v = int.tryParse(percent.text.trim());
    return v != null && v >= 1 && v <= 100 ? v : null;
  }

  @override
  void dispose() {
    percent.dispose();
    reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = _value;
    final picked = [for (final l in widget.lines) if (chosen.contains(l.key)) l];
    final gross = byProduct ? picked.fold(0, (n, l) => n + _full(l)) : widget.grossCents;
    final off = p == null ? 0 : (gross * p / 100).round();
    final ready = p != null && reason.text.trim().length >= 2 && (!byProduct || chosen.isNotEmpty);
    return AlertDialog(
      title: const Text('İndirim %'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (widget.lines.isNotEmpty) ...[
            SegmentedButton<bool>(showSelectedIcon: false, segments: const [
              ButtonSegment(value: false, label: Text('Tüm hesap')),
              ButtonSegment(value: true, label: Text('Yalnız ürün')),
            ], selected: {byProduct}, onSelectionChanged: (v) => setState(() => byProduct = v.first)),
            const SizedBox(height: 10),
          ],
          if (byProduct) ...[
            for (final l in widget.lines) CheckboxListTile(
              key: ValueKey('discount-line-${l.key}'), dense: true, contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: chosen.contains(l.key),
              onChanged: (on) => setState(() => on! ? chosen.add(l.key) : chosen.remove(l.key)),
              title: Text('${l.line['qty']} × ${l.line['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: _price(l).changesPrice ? Text(_price(l).full) : null,
              secondary: Text(formatTry(l.total), style: const TextStyle(fontWeight: FontWeight.w700))),
            const SizedBox(height: 8),
          ],
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final q in const [5, 10, 15, 20, 25, 50, 100])
              ChoiceChip(
                key: ValueKey('discount-$q'),
                label: Text('%$q'),
                selected: p == q,
                onSelected: (_) => setState(() => percent.text = '$q'),
              ),
          ]),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('discount-percent'),
            controller: percent,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Yüzde (1–100)', suffixText: '%'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('discount-reason'),
            controller: reason,
            maxLength: 120,
            decoration: const InputDecoration(labelText: 'Neden *', hintText: 'Örn. Personel, ikram, sürekli müşteri'),
            onChanged: (_) => setState(() {}),
          ),
          Text(
            p == null
                ? 'Ara toplam ${formatTry(gross)}'
                : 'Ara toplam ${formatTry(gross)} · İndirim ${formatTry(-off)} · '
                    'Yeni toplam ${formatTry(gross - off)}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(byProduct ? 'Ödeme alınmadan önce uygulanır. Fişte ürünün altında yazar.'
              : 'Ödeme alınmadan önce uygulanır. İndirimli hesap kişiye/ürüne göre bölünmez.',
              style: const TextStyle(fontSize: 12.5, color: NohutBrand.muted)),
        ])),
      ),
      actions: [
        if (byProduct ? picked.any((l) => _price(l).cut > 0) : widget.initialPercent > 0)
          TextButton(key: const ValueKey('discount-remove'),
              onPressed: () => Navigator.pop(context, (0, '', byProduct ? {for (final l in picked) if (_price(l).cut > 0) l.key} : <String>{})), child: const Text('İndirimi Kaldır')),
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
        FilledButton(
          key: const ValueKey('discount-apply'),
          onPressed: ready ? () => Navigator.pop(context, (p, reason.text.trim(), byProduct ? {...chosen} : <String>{})) : null,
          child: const Text('Uygula'),
        ),
      ],
    );
  }
}
