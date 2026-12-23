import 'package:nohut_core/dish_options.dart';

import 'tr.dart';
import 'dish_options_view.dart';
import 'models.dart';
import 'pos_api.dart' show Json, asCents, money, rows;
import 'style.dart';
import 'tables_board.dart' show boardDue, boardPaid;

/// The cashier work of Nohut POS on a phone (owner 2026-12-22): pay chosen
/// products, share the bill between people, move a table, correct a line.
/// Nohut POS does the money rules again; these screens only prepare the ask.
class BillLine {
  const BillLine({required this.key, required this.name, required this.qty, required this.unit,
    required this.allocated, required this.editable, this.note = '', this.removed = const [], this.parts = const []});
  /// The products of a campaign, to check the order again.
  final List<Json> parts;
  final String key, name, note;
  final List<String> removed;
  final int qty, unit, allocated;
  /// The snapshot carries the note and removed list, so saving keeps them.
  final bool editable;
  int get total => unit * qty;
  int get left => total - allocated;
}

int sharesOf(Json guest, String key) => rows(guest['allocations'])
    .where((a) => a['key'] == key).fold(0, (n, a) => n + (a['cents'] as int? ?? 0));

/// Same stable `batch:index` keys as Nohut POS. The cloud sends them; on the
/// restaurant Wi-Fi they are counted here, voided lines included.
List<BillLine> billLines(Json order) {
  final guests = rows(order['guestChecks']);
  final out = <BillLine>[];
  for (final batch in rows(order['batches'])) {
    final lines = rows(batch['lines']);
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      if (l['voided'] == true || l['correction'] == true) continue;
      final cloud = l['key'] is String, key = cloud ? l['key'] as String : '${batch['id']}:$i';
      out.add(BillLine(key: key, name: '${l['name'] ?? 'Ürün'}', qty: (l['qty'] as num?)?.toInt() ?? 1,
        unit: asCents(l['price']), allocated: guests.fold(0, (n, g) => n + sharesOf(g, key)),
        editable: !cloud || l['note'] is String && l['removed'] is List,
        note: '${l['note'] ?? ''}', parts: rows(l['components']), removed: [if (l['removed'] is List) for (final r in l['removed'] as List) '$r']));
    }
  }
  return out;
}

/// Total of the bill once [changes] (line key: new amount) are saved, counted
/// like Nohut POS: the discount follows the products.
int totalAfter(Json order, Map<String, int> changes) {
  final lines = billLines(order);
  int gross(Map<String, int> by) => lines.fold(0, (n, l) => n + l.unit * (by[l.key] ?? l.qty));
  final percent = order['discount'] is Map ? ((order['discount'] as Map)['percent'] as num? ?? 0) : 0;
  final next = gross(changes);
  if (percent > 0) return next - (next * percent / 100).round();
  return orderTotal(order) + next - gross(const {});
}

/// The order as [_cloudActionRevision] on Nohut POS compares it: it runs the
/// change only when the bill still has these amounts.
Json billSeen(Json order, int total) {
  final paid = boardPaid(order);
  return {'totalCents': total, 'paidCents': paid, 'dueCents': total > paid ? total - paid : 0,
    if (order['source'] == 'Masa' && order['table'] is int) 'table': order['table']};
}

/// − 2 + next to a product. At 1 the minus is a bin; + brings it back.
class QtyStepper extends StatelessWidget {
  const QtyStepper({super.key, required this.id, required this.qty, required this.onStep});
  final String id;
  final int qty;
  /// +1 or −1: two quick taps before the next frame both count.
  final ValueChanged<int> onStep;
  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    Widget button(String key, IconData icon, String tip, int? by) => SizedBox(width: 44, height: 44, child: IconButton.outlined(
      key: ValueKey('$key-$id'), tooltip: tip, padding: EdgeInsets.zero, iconSize: 20,
      style: ButtonStyle(side: WidgetStatePropertyAll(BorderSide(color: nc.outline)), foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? nc.muted : nc.heading)),
      onPressed: by == null ? null : () => onStep(by), icon: Icon(icon)));
    return Row(mainAxisSize: MainAxisSize.min, children: [
      button('qty-less', qty <= 1 ? Icons.delete_outline : Icons.remove, 'Azalt', qty > 0 ? -1 : null),
      SizedBox(width: 32, child: Text('$qty', key: ValueKey('qty-$id'), textAlign: TextAlign.center,
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: qty == 0 ? nc.danger : nc.heading))),
      button('qty-more', Icons.add, 'Artır', qty < 1000 ? 1 : null),
    ]);
  }
}

/// A discounted bill is paid by amount only (the POS rule).
bool billDiscounted(Json order) => order['discount'] is Map ||
    billLines(order).fold<int>(0, (n, l) => n + l.total) > orderTotal(order);

int guestDue(Json guest) => guest['balanceCents'] is int ? guest['balanceCents'] as int : 0;

String _units(int cents, int unit) {
  if (unit <= 0) return '0';
  final q = cents / unit;
  return q == q.truncateToDouble() ? '${q.toInt()}' : q.toStringAsFixed(2).replaceAll('.', ',');
}

Widget _sheet(BuildContext context, String title, String subtitle, List<Widget> children, {Widget? bottom}) => SafeArea(
  child: ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(18, 0, 18, 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 22)),
        Text(subtitle, style: TextStyle(color: context.nohut.muted)),
      ])),
      Flexible(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children))),
      if (bottom != null) Padding(padding: const EdgeInsets.fromLTRB(18, 0, 18, 16), child: bottom),
    ])));

BoxDecoration _box(BuildContext context, {bool on = false}) => BoxDecoration(color: context.nohut.card,
  borderRadius: BorderRadius.circular(14),
  border: Border.all(color: on ? NohutStyle.gold : context.nohut.outline, width: on ? 1.6 : 1));

/// Ürün Seçerek Öde: every + takes one piece that nobody has paid yet.
Future<Map<String, int>?> pickProductsToPay(BuildContext context, Json order) {
  final lines = billLines(order).where((l) => l.left > 0 && l.unit > 0 && !l.key.startsWith('w_')).toList(), shares = <String, int>{};
  final due = boardDue(order);
  return showModalBottomSheet<Map<String, int>>(context: context, isScrollControlled: true, showDragHandle: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      final total = shares.values.fold<int>(0, (a, b) => a + b);
      return _sheet(ctx, 'Ürün Seçerek Öde', 'Ödenmemiş: ${money(due)}', [
        for (final l in lines) Container(
          margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 4, 6),
          decoration: _box(ctx, on: shares.containsKey(l.key)),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('Kalan ${_units(l.left, l.unit)} adet · ${money(l.left)}',
                style: TextStyle(color: ctx.nohut.muted, fontSize: 12.5)),
            ])),
            IconButton(key: ValueKey('share-less-${l.key}'), tooltip: '1 adet azalt',
              onPressed: shares.containsKey(l.key) ? () => set(() {
                final next = shares[l.key]! - l.unit;
                if (next <= 0) { shares.remove(l.key); } else { shares[l.key] = next; }
              }) : null,
              icon: const Icon(Icons.remove_circle_outline)),
            SizedBox(width: 30, child: Text(_units(shares[l.key] ?? 0, l.unit), textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            IconButton(key: ValueKey('share-more-${l.key}'), tooltip: '1 adet ekle',
              onPressed: (shares[l.key] ?? 0) >= l.left ? null : () => set(() {
                final next = (shares[l.key] ?? 0) + l.unit;
                shares[l.key] = next > l.left ? l.left : next;
              }),
              icon: const Icon(Icons.add_circle_outline)),
          ])),
        if (lines.isEmpty) const Text('Ödenmemiş ürün yok.'),
      ], bottom: SizedBox(height: 54, child: FilledButton(key: const ValueKey('shares-pay'),
        onPressed: total == 0 || total > due ? null : () => Navigator.pop(ctx, Map.of(shares)),
        child: Text('Seçilenleri Öde · ${money(total)}',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))));
    }));
}

/// What the person chose in Hesabı Böl: an order action, or a guest to pay.
class SplitChoice {
  const SplitChoice.action(this.payload, this.done) : guest = null;
  const SplitChoice.pay(Json this.guest) : payload = null, done = '';
  final Json? payload, guest;
  final String done;
}

Future<SplitChoice?> showSplitBill(BuildContext context, Json order) {
  var count = 2;
  final name = TextEditingController();
  final guests = rows(order['guestChecks']), lines = billLines(order), paid = boardPaid(order);
  return showModalBottomSheet<SplitChoice>(context: context, isScrollControlled: true, showDragHandle: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      void act(Json payload, String done) => Navigator.pop(ctx, SplitChoice.action(payload, done));
      Widget title(String t) => Padding(padding: const EdgeInsetsDirectional.fromSTEB(2, 12, 0, 8),
        child: Text(t, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)));
      return Padding(padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: _sheet(ctx, 'Hesabı Böl', 'Kalan: ${money(boardDue(order))}', [
        if (guests.isEmpty && paid == 0) ...[
          title('Eşit böl'),
          Container(padding: const EdgeInsets.all(10), decoration: _box(ctx), child: Row(children: [
            IconButton(key: const ValueKey('split-less'), tooltip: 'Azalt', onPressed: count > 2 ? () => set(() => count--) : null,
              icon: const Icon(Icons.remove_circle_outline)),
            Text('$count kişi', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
            IconButton(key: const ValueKey('split-more'), tooltip: 'Artır', onPressed: count < 10 ? () => set(() => count++) : null,
              icon: const Icon(Icons.add_circle_outline)),
            const Spacer(),
            FilledButton(key: const ValueKey('split-equal'),
              onPressed: () => act({'action': 'splitEqual', 'count': count}, 'Hesap $count kişiye bölündü ✓'),
              child: Text('Böl · ${money(boardDue(order) ~/ count)}')),
          ])),
        ],
        if (guests.isNotEmpty) title('Kişiler'),
        for (final g in guests) Container(
          margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8), decoration: _box(ctx),
          child: Row(children: [
            const Icon(Icons.person_outline, color: NohutStyle.gold), const SizedBox(width: 10),
            Expanded(child: Text('${g['name'] ?? 'Kişi'}', style: const TextStyle(fontWeight: FontWeight.w700))),
            if (guestDue(g) > 0) FilledButton(key: ValueKey('guest-pay-${g['id']}'),
              onPressed: () => Navigator.pop(ctx, SplitChoice.pay(g)), child: Text('Öde · ${money(guestDue(g))}'))
            else Text(rows(g['allocations']).isEmpty ? 'Ürün yok' : 'Ödendi ✓', style: TextStyle(color: ctx.nohut.muted)),
          ])),
        title('Kişi ekle'),
        Row(children: [
          Expanded(child: TextField(key: const ValueKey('guest-name'), controller: name, maxLength: 40,
            onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Ad', counterText: ''))),
          const SizedBox(width: 8),
          FilledButton.tonal(key: const ValueKey('guest-add'), onPressed: name.text.trim().isEmpty ? null
            : () => act({'action': 'addGuest', 'name': name.text.trim()}, '${name.text.trim()} eklendi ✓'), child: const Text('Ekle')),
        ]),
        if (guests.isNotEmpty && lines.any((l) => l.left > 0)) ...[
          title('Dağıtılmamış ürünler'),
          for (final l in lines.where((l) => l.left > 0)) Container(
            margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 6, 4), decoration: _box(ctx),
            child: Row(children: [
              Expanded(child: Text('${_units(l.left, l.unit)}× ${l.name}', style: const TextStyle(fontWeight: FontWeight.w600))),
              PopupMenuButton<Json>(key: ValueKey('assign-${l.key}'), tooltip: tr('1 adedi kişiye ver'),
                onSelected: (g) => act({'action': 'allocate', 'guestId': g['id'], 'key': l.key,
                  'cents': sharesOf(g, l.key) + (l.unit < l.left ? l.unit : l.left)}, '${l.name} · ${g['name']} ✓'),
                itemBuilder: (_) => [for (final g in guests) PopupMenuItem(value: g, child: Text('${g['name']}'))],
                child: const Padding(padding: EdgeInsets.all(10), child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('Kişiye ver', style: TextStyle(fontWeight: FontWeight.w700, color: NohutStyle.gold)),
                  Icon(Icons.arrow_drop_down, color: NohutStyle.gold)]))),
            ])),
        ],
        if (guests.isNotEmpty && paid == 0) Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton.icon(
          key: const ValueKey('split-reset'), onPressed: () => act({'action': 'resetGuests'}, 'Bölme sıfırlandı ✓'),
          icon: const Icon(Icons.restart_alt), label: const Text('Bölmeyi Sıfırla'))),
      ]));
    }));
}

/// Masa Değiştir: only free tables can be chosen.
Future<int?> pickFreeTable(BuildContext context, List<Json> orders, int current, {int tables = 5}) {
  final busy = {for (final o in orders) if (o['source'] == 'Masa') o['table']};
  return showModalBottomSheet<int>(context: context, showDragHandle: true,
    builder: (ctx) => _sheet(ctx, 'Masa Değiştir', 'Masa $current hesabı nereye taşınsın?', [
      Wrap(spacing: 10, runSpacing: 10, children: [
        for (var n = 1; n <= tables; n++) if (n != current) SizedBox(width: 104, height: 64, child: FilledButton.tonal(
          key: ValueKey('move-to-$n'), onPressed: busy.contains(n) ? null : () => Navigator.pop(ctx, n),
          child: Text(busy.contains(n) ? 'Masa $n\ndolu' : 'Masa $n', textAlign: TextAlign.center))),
      ]),
    ]));
}

/// Adet / not düzelt. Quantity 0 cancels the line; the POS keeps the history.
Future<Json?> editBillLine(BuildContext context, BillLine line, {bool allowPrice = true}) {
  var qty = line.qty;
  final wrap = isWrap(line.name), removed = {...line.removed};
  var spice = wrap ? spiceOf(line.note) : null;
  final price = priceOfNote(line.note);
  var half = price.half, cut = price.cut;
  final note = TextEditingController(text: wrap ? price.text : PriceNote.of(line.note).text);
  // Nohut POS works the price out from "Yarım porsiyon" / "İndirim %".
  String written() {
    final full = PriceNote(half: half, cut: cut, text: note.text).full;
    return wrap ? noteWithSpice(full, spice) : full;
  }
  return showDialog<Json>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
    Json payload(int q) => {'action': 'editLine', 'key': line.key, 'qty': q, 'note': written(), 'removed': [...removed]};
    return AlertDialog(
      title: Text(line.name),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(key: const ValueKey('line-less'), tooltip: 'Azalt', onPressed: qty > 1 ? () => set(() => qty--) : null,
            icon: const Icon(Icons.remove_circle_outline, size: 30)),
          SizedBox(width: 60, child: Text('$qty', textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 24))),
          IconButton(key: const ValueKey('line-more'), tooltip: 'Artır', onPressed: qty < 1000 ? () => set(() => qty++) : null,
            icon: const Icon(Icons.add_circle_outline, size: 30)),
        ]),
        if (half == price.half && cut == price.cut)
          Text(money(line.unit * qty), style: const TextStyle(fontWeight: FontWeight.w700))
        else const Text('Yeni fiyatı Nohut POS hesaplar', style: TextStyle(fontWeight: FontWeight.w700)),
        if (wrap) WrapOptions(removed: removed, spice: spice, onSpice: (s) => set(() => spice = s), onRemoved: (r, on) => set(() => on ? removed.add(r) : removed.remove(r))),
        const SizedBox(height: 8),
        PriceOptions(half: half, cut: cut, allowHalf: line.parts.isEmpty, allowCut: allowPrice,
          onHalf: (v) => set(() => half = v), onCut: (v) => set(() => cut = v)),
        const SizedBox(height: 8),
        TextField(key: const ValueKey('line-note'), controller: note, maxLength: 200,
          onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Not')),
        TextButton.icon(key: const ValueKey('line-void'), onPressed: () => Navigator.pop(ctx, payload(0)),
          style: TextButton.styleFrom(foregroundColor: ctx.nohut.danger),
          icon: const Icon(Icons.delete_outline), label: const Text('Ürünü İptal Et')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('line-save'),
          onPressed: qty == line.qty && written() == line.note.trim() &&
              removed.length == line.removed.length && removed.containsAll(line.removed) ? null : () => Navigator.pop(ctx, payload(qty)),
          child: const Text('Kaydet')),
      ]);
  }));
}
