import 'package:flutter/material.dart';

import 'pos_logic.dart' show formatTry;

/// İndirim % for a bill: quick percentages or any whole number, plus the
/// reason that goes on the receipt and in the order history. Returns
/// `(percent, reason)`; percent 0 removes the discount.
class DiscountDialog extends StatefulWidget {
  const DiscountDialog({super.key, required this.grossCents, this.initialPercent = 0, this.initialReason = ''});

  final int grossCents;
  final int initialPercent;
  final String initialReason;

  @override
  State<DiscountDialog> createState() => _DiscountDialogState();
}

class _DiscountDialogState extends State<DiscountDialog> {
  late final percent = TextEditingController(text: widget.initialPercent == 0 ? '' : '${widget.initialPercent}');
  late final reason = TextEditingController(text: widget.initialReason);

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
    final off = p == null ? 0 : (widget.grossCents * p / 100).round();
    final ready = p != null && reason.text.trim().length >= 2;
    return AlertDialog(
      title: const Text('İndirim %'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
                ? 'Ara toplam ${formatTry(widget.grossCents)}'
                : 'Ara toplam ${formatTry(widget.grossCents)} · İndirim ${formatTry(-off)} · '
                    'Yeni toplam ${formatTry(widget.grossCents - off)}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          const Text('Ödeme alınmadan önce uygulanır. İndirimli hesap kişiye/ürüne göre bölünmez.',
              style: TextStyle(fontSize: 12.5, color: Color(0xff718275))),
        ]),
      ),
      actions: [
        if (widget.initialPercent > 0)
          TextButton(onPressed: () => Navigator.pop(context, (0, '')), child: const Text('İndirimi Kaldır')),
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
        FilledButton(
          key: const ValueKey('discount-apply'),
          onPressed: ready ? () => Navigator.pop(context, (p, reason.text.trim())) : null,
          child: const Text('Uygula'),
        ),
      ],
    );
  }
}
