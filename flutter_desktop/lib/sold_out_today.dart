/// The "Bugün tükenenler" window; the rule itself is in sold_out.dart.
library;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'notice.dart';
import 'pos_logic.dart';

export 'sold_out.dart';

Future<void> showSoldOutToday(BuildContext context, {required List<Json> products, required Set<int> selected,
    required bool Function(int id, bool out) change}) => showDialog<void>(context: context,
  builder: (_) => _SoldOutDialog(products: products, selected: {...selected}, change: change));

class _SoldOutDialog extends StatefulWidget {
  const _SoldOutDialog({required this.products, required this.selected, required this.change});
  final List<Json> products;
  final Set<int> selected;
  final bool Function(int id, bool out) change;
  @override
  State<_SoldOutDialog> createState() => _SoldOutDialogState();
}

class _SoldOutDialogState extends State<_SoldOutDialog> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final rows = [for (final p in widget.products)
      if (p['active'] != false && '${p['name']}'.toLowerCase().contains(query.trim().toLowerCase())) p]
      ..sort((a, b) {
        final x = widget.selected.contains(a['id']), y = widget.selected.contains(b['id']);
        return x == y ? '${a['name']}'.compareTo('${b['name']}') : x ? -1 : 1;
      });
    return AlertDialog(
      title: const NoticeTitle('Bugün tükenenler', kicker: 'YARIN KENDİLİĞİNDEN AÇILIR', icon: Icons.event_busy_outlined),
      content: SizedBox(width: 520, height: MediaQuery.sizeOf(context).height * .6, child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('İşaretlenen ürün bugün sipariş ekranında satılmaz. QR menü ve Trendyol değişmez.', style: Ledger.small),
          const SizedBox(height: 10),
          TextField(key: const ValueKey('sold-out-search'), onChanged: (v) => setState(() => query = v),
            decoration: const InputDecoration(isDense: true, hintText: 'Ürün ara', prefixIcon: Icon(Icons.search, size: 20))),
          const SizedBox(height: 6),
          Expanded(child: Material(type: MaterialType.transparency, child: ListView(children: [
            for (final p in rows) SwitchListTile.adaptive(
              key: ValueKey('sold-out-${p['id']}'), dense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              title: Text('${p['name']}', style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
              subtitle: widget.selected.contains(p['id'])
                ? const Text('Bugün tükendi', style: TextStyle(color: NohutBrand.danger, fontWeight: FontWeight.w700)) : null,
              value: widget.selected.contains(p['id']),
              onChanged: (v) {
                if (widget.change(p['id'] as int, v)) {
                  setState(() => v ? widget.selected.add(p['id'] as int) : widget.selected.remove(p['id']));
                }
              }),
          ]))),
        ])),
      actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Tamam'))],
    );
  }
}
