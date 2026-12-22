/// Many menu prices at once (owner 2026-12-22): choose a category, a percent
/// or an amount, look at every old and new price, then save to the menu
/// draft. The QR menu and the POS change only when the draft is published.
library;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'notice.dart';
import 'nohut_ui.dart';
import 'pos_logic.dart';

/// New price in kuruş, rounded to [step] kuruş; never below zero.
int bulkPriceCents(int old, {num percent = 0, int amount = 0, int step = 0}) {
  var v = (old * (100 + percent) / 100).round() + amount;
  if (step > 0) v = (v / step).round() * step;
  return v < 0 ? 0 : v;
}

typedef BulkPriceRow = ({Object id, String name, String category, num? price});

/// Product id → new price in ₺, or null when nothing should change.
Future<Map<Object, num>?> askBulkPrice(BuildContext context, {required List<BulkPriceRow> products,
    required List<(String, String)> categories}) => showDialog<Map<Object, num>>(context: context,
  builder: (_) => _BulkPriceDialog(products: products, categories: categories));

class _BulkPriceDialog extends StatefulWidget {
  const _BulkPriceDialog({required this.products, required this.categories});
  final List<BulkPriceRow> products;
  final List<(String, String)> categories;
  @override
  State<_BulkPriceDialog> createState() => _BulkPriceDialogState();
}

class _BulkPriceDialogState extends State<_BulkPriceDialog> {
  String category = 'all';
  bool percent = true, up = true;
  int step = 500;
  final value = TextEditingController();
  final skipped = <Object>{};

  @override
  void dispose() { value.dispose(); super.dispose(); }

  num? get _value {
    final v = num.tryParse(value.text.trim().replaceAll(',', '.'));
    return v == null || !v.isFinite || v <= 0 || v > (percent ? 300 : 100000) ? null : v;
  }

  List<({BulkPriceRow row, int old, int next})> get _rows {
    final v = _value, sign = up ? 1 : -1;
    return [
      for (final p in widget.products)
        if (p.price != null && (category == 'all' || p.category == category))
          (row: p, old: cents(p.price), next: v == null ? cents(p.price) : bulkPriceCents(cents(p.price),
            percent: percent ? v * sign : 0, amount: percent ? 0 : (v * 100).round() * sign, step: step)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final chosen = [for (final r in rows) if (r.next != r.old && !skipped.contains(r.row.id)) r];
    final free = chosen.any((r) => r.next == 0);
    return AlertDialog(
      title: const NoticeTitle('Toplu fiyat değişikliği', kicker: 'QR MENÜ TASLAĞI', icon: Icons.price_change_outlined),
      content: SizedBox(width: 640, height: MediaQuery.sizeOf(context).height * .68, child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            DropdownButton<String>(key: const ValueKey('bulk-category'), value: category, underline: const SizedBox.shrink(),
              items: [const DropdownMenuItem(value: 'all', child: Text('Tüm ürünler')),
                for (final (id, name) in widget.categories) DropdownMenuItem(value: id, child: Text(name))],
              onChanged: (v) => setState(() => category = v ?? 'all')),
            NohutChip(label: 'Zam', selected: up, onTap: () => setState(() => up = true)),
            NohutChip(label: 'İndirim', selected: !up, onTap: () => setState(() => up = false)),
            NohutChip(label: 'Yüzde %', selected: percent, onTap: () => setState(() => percent = true)),
            NohutChip(label: 'Tutar ₺', selected: !percent, onTap: () => setState(() => percent = false)),
            SizedBox(width: 120, child: TextField(key: const ValueKey('bulk-value'), controller: value, autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(isDense: true, labelText: percent ? 'Kaç %' : 'Kaç ₺'),
              onChanged: (_) => setState(() {}))),
            DropdownButton<int>(key: const ValueKey('bulk-step'), value: step, underline: const SizedBox.shrink(),
              items: const [DropdownMenuItem(value: 0, child: Text('Yuvarlama yok')), DropdownMenuItem(value: 100, child: Text('1 ₺’ye yuvarla')),
                DropdownMenuItem(value: 500, child: Text('5 ₺’ye yuvarla')), DropdownMenuItem(value: 1000, child: Text('10 ₺’ye yuvarla'))],
              onChanged: (v) => setState(() => step = v ?? 0)),
          ]),
          const SizedBox(height: 10),
          if (free) const Padding(padding: EdgeInsets.only(bottom: 8),
            child: NohutNote('Bazı ürünlerin fiyatı 0 ₺ oluyor. İndirimi küçültün.', tone: NoticeTone.danger)),
          const Divider(height: 1, color: Ledger.rule),
          Expanded(child: rows.isEmpty ? const NohutEmpty('Bu kategoride fiyatlı ürün yok', card: false, icon: Icons.menu_book_outlined)
            : Material(type: MaterialType.transparency, child: ListView(children: [
              for (final r in rows) CheckboxListTile(key: ValueKey('bulk-row-${r.row.id}'), dense: true,
                controlAffinity: ListTileControlAffinity.leading, contentPadding: EdgeInsets.zero,
                value: !skipped.contains(r.row.id),
                onChanged: (v) => setState(() => v == true ? skipped.remove(r.row.id) : skipped.add(r.row.id)),
                title: Text(r.row.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5)),
                secondary: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(formatTry(r.old), style: Ledger.figure(13.5, color: Ledger.muted, weight: FontWeight.w500)),
                  if (r.next != r.old && !skipped.contains(r.row.id)) ...[
                    const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.arrow_forward, size: 14, color: Ledger.muted)),
                    Text(formatTry(r.next), style: Ledger.figure(14.5, color: r.next > r.old ? NohutBrand.danger : NohutBrand.success)),
                  ],
                ])),
            ]))),
          const SizedBox(height: 8),
          const Text('Kampanya fiyatları değişmez. Yeni fiyatlar taslağa kaydedilir, “GitHub’a Yayınla” ile menüye geçer.', style: Ledger.small),
        ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('bulk-save'), onPressed: chosen.isEmpty || free ? null
          : () => Navigator.pop(context, {for (final r in chosen) r.row.id: fromCents(r.next)}),
          child: Text(chosen.isEmpty ? 'Taslağa Kaydet' : '${chosen.length} Fiyatı Taslağa Kaydet')),
      ]);
  }
}
