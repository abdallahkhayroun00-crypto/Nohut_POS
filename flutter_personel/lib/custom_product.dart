/// "Özel Ürün" on the phone (owner 2026-12-22), like on Nohut POS: a product
/// that is not on the menu, with its own name and price, for this order only.
library;

import 'package:flutter/material.dart';

import 'models.dart';
import 'owner_payroll.dart' show parseTl;
import 'pos_api.dart' show money;
import 'style.dart';

class CustomProductSheet extends StatefulWidget {
  const CustomProductSheet({super.key, required this.id});
  final int id;
  @override
  State<CustomProductSheet> createState() => _CustomProductSheetState();
}

class _CustomProductSheetState extends State<CustomProductSheet> {
  final name = TextEditingController(), price = TextEditingController(), note = TextEditingController();
  int qty = 1;
  String? error;

  @override
  void dispose() { name.dispose(); price.dispose(); note.dispose(); super.dispose(); }

  int? get _cents => parseTl(price.text);

  void _save() {
    final cents = _cents, label = name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (label.isEmpty) return setState(() => error = 'Ürünün adını yazın.');
    if (cents == null || cents < 1 || cents > 9999999) return setState(() => error = 'Birim fiyatı girin (ör. 120 veya 120,50).');
    Navigator.pop(context, CartEntry.custom(widget.id, label, cents, qty: qty, note: note.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final cents = _cents ?? 0;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Özel Ürün', style: Theme.of(context).textTheme.headlineSmall),
        Text('Menüde olmayan bir ürün. Yalnız bu siparişe yazılır.', style: TextStyle(color: context.nohut.muted)),
        const SizedBox(height: 14),
        TextField(key: const ValueKey('custom-name'), controller: name, autofocus: true, onChanged: (_) { if (error != null) setState(() => error = null); }, maxLength: 100,
            textCapitalization: TextCapitalization.sentences, textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Ürün adı', counterText: '')),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: TextField(key: const ValueKey('custom-price'), controller: price, onChanged: (_) => setState(() => error = null),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Birim fiyat', suffixText: '₺'))),
          const SizedBox(width: 12),
          IconButton.outlined(tooltip: 'Bir azalt', onPressed: qty > 1 ? () => setState(() => qty--) : null, icon: const Icon(Icons.remove)),
          SizedBox(width: 34, child: Text('$qty', key: const ValueKey('custom-qty'), textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
          IconButton.outlined(key: const ValueKey('custom-plus'), tooltip: 'Bir artır', onPressed: qty < 99 ? () => setState(() => qty++) : null,
              icon: const Icon(Icons.add)),
        ]),
        const SizedBox(height: 12),
        TextField(key: const ValueKey('custom-note'), controller: note, maxLength: 200,
            decoration: const InputDecoration(labelText: 'Not (isteğe bağlı)', counterText: '')),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 10),
            child: Text(error!, style: TextStyle(color: context.nohut.danger, fontWeight: FontWeight.w600))),
        const SizedBox(height: 14),
        FilledButton.icon(key: const ValueKey('custom-save'), onPressed: _save, icon: const Icon(Icons.add),
            label: Text(cents > 0 ? 'Sepete Ekle · ${money(cents * qty)}' : 'Sepete Ekle')),
      ])));
  }
}
