import 'package:flutter/material.dart';

import 'brand.dart';
import 'customer_accounts.dart';
import 'pos_logic.dart';
import 'order_reporting.dart';

class OpenAccountsPanel extends StatefulWidget {
  const OpenAccountsPanel({
    super.key,
    required this.state,
    required this.onOpenOrder,
    required this.onPayOrder,
    required this.onPayAccount,
    required this.onLinkCustomer,
    this.onPrintAccount,
    this.onCorrectDate,
  });
  final Json state;
  final ValueChanged<Json> onOpenOrder;
  final ValueChanged<Json> onPayOrder;
  final ValueChanged<List<Json>> onPayAccount;
  /// Toplu Hesap Fişi: one non-fiscal slip for all unpaid orders.
  final ValueChanged<PickupAccount>? onPrintAccount;
  final void Function(int orderId, String expectedDate, String date, String reason)?
      onCorrectDate;
  final void Function(int orderId, int? customerId, String? newName, String phone)
      onLinkCustomer;

  @override
  State<OpenAccountsPanel> createState() => _OpenAccountsPanelState();
}

class _OpenAccountsPanelState extends State<OpenAccountsPanel> {
  String query = '';

  List<PickupAccount> get accounts {
    final customers = pickupOpenAccounts(widget.state);
    final q = query.trim().toLowerCase();
    return customers.where((account) => q.isEmpty ||
        account.name.toLowerCase().contains(q) ||
        account.phone.contains(q) ||
        account.orders.any((o) =>
            displayOrderNumber(o).toString().contains(q))).toList();
  }

  Future<void> _editDate(Json order) async {
    final before = pickupAccountDate(order);
    final today = DateTime.parse(istanbulDay(DateTime.now()));
    final first = DateTime(2000);
    final original = DateTime.tryParse(before) ?? today;
    final date = await showDatePicker(
      context: context,
      initialDate: original.isBefore(first) || original.isAfter(today)
          ? today : original,
      firstDate: first,
      lastDate: today,
      helpText: 'Hesap Tarihini Düzenle',
    );
    if (!mounted || date == null) return;
    final selected = date.toIso8601String().substring(0, 10);
    if (selected == before) return;
    String reason = '';
    final confirmed = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, update) => AlertDialog(
        title: const Text('Hesap Tarihini Düzenle'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('$before → $selected'),
          const Text('Sipariş ve ödeme kayıtları değişmez.'),
          TextField(
            decoration: const InputDecoration(labelText: 'Düzeltme nedeni'),
            maxLength: 250,
            onChanged: (value) => update(() => reason = value),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx),
              child: const Text('Vazgeç')),
          FilledButton(
            onPressed: reason.trim().isEmpty ? null
                : () => Navigator.pop(ctx, reason.trim()),
            child: const Text('Kaydet'),
          ),
        ],
      )),
    );
    if (!mounted || confirmed == null) return;
    widget.onCorrectDate?.call(order['id'] as int, before, selected, confirmed);
  }

  Future<void> _linkLegacyOrder(Json order) async {
    final directory = savedCustomers(widget.state);
    final name = TextEditingController(
      text: (order['customer'] is Map
          ? (order['customer'] as Map)['name'] : '').toString(),
    );
    final phone = TextEditingController(
      text: (order['customer'] is Map
          ? (order['customer'] as Map)['phone'] : '').toString(),
    );
    final search = TextEditingController();
    bool createNew = directory.isEmpty;
    int? chosenId;
    final result = await showDialog<(int?, String?, String)>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, update) {
          final needle = search.text.trim().toLowerCase();
          final matching = directory.where((c) => needle.isEmpty ||
            (c['name'] ?? '').toString().toLowerCase().contains(needle) ||
            customerPhoneKey((c['phone'] ?? '').toString())
              .contains(customerPhoneKey(needle)) &&
            customerPhoneKey(needle).isNotEmpty,
          ).take(8).toList();
          return AlertDialog(
            title: const Text('Eski Gel-Al Siparişini Müşteriye Bağla'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Sipariş #' + displayOrderNumber(order).toString() +
                      ' · Kalan ' + formatTry(orderDueCents(order))),
                    const SizedBox(height: 7),
                    const Text('Ürünler ve önceki ödemeler değişmez. '
                      'Yalnızca müşteri bağlantısı eklenir.'),
                    const SizedBox(height: 12),
                    Wrap(spacing: 8, children: [
                      ChoiceChip(
                        label: const Text('Kayıtlı Müşteri'),
                        selected: !createNew,
                        onSelected: directory.isEmpty ? null
                          : (_) => update(() => createNew = false),
                      ),
                      ChoiceChip(
                        label: const Text('Yeni Müşteri'),
                        selected: createNew,
                        onSelected: (_) => update(() => createNew = true),
                      ),
                    ]),
                    const SizedBox(height: 12),
                    if (createNew) ...[
                      TextField(
                        controller: name,
                        maxLength: 120,
                        onChanged: (_) => update(() {}),
                        decoration: const InputDecoration(labelText: 'Müşteri Adı *'),
                      ),
                      TextField(
                        controller: phone,
                        maxLength: 40,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(labelText: 'Telefon (isteğe bağlı)'),
                      ),
                    ] else ...[
                      TextField(
                        controller: search,
                        decoration: const InputDecoration(
                          labelText: 'Kayıtlı müşteri ara',
                          prefixIcon: Icon(Icons.search),
                        ),
                        onChanged: (_) => update(() {}),
                      ),
                      for (final customer in matching)
                        ListTile(
                          dense: true,
                          leading: Icon(chosenId == customer['id']
                              ? Icons.check_circle : Icons.person_outline),
                          title: Text((customer['name'] ?? '').toString()),
                          subtitle: Text((customer['phone'] ?? '').toString()),
                          selected: chosenId == customer['id'],
                          onTap: () => update(
                            () => chosenId = customer['id'] as int),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Vazgeç'),
              ),
              FilledButton(
                onPressed: (createNew ? name.text.trim().isNotEmpty
                    : chosenId != null)
                    ? () => Navigator.pop(
                      dialogContext,
                      createNew
                          ? (null, name.text.trim(), phone.text.trim())
                          : (chosenId, null, ''),
                    )
                    : null,
                child: const Text('Müşteriye Bağla'),
              ),
            ],
          );
        },
      ),
    );
    name.dispose();
    phone.dispose();
    search.dispose();
    if (result == null || !mounted) return;
    widget.onLinkCustomer(order['id'] as int, result.$1, result.$2, result.$3);
  }

  String sort = 'due';
  final Set<String> _open = {};

  String _oldest(PickupAccount a) =>
      a.orders.map(pickupAccountDate).reduce((x, y) => x.compareTo(y) <= 0 ? x : y);

  String _dateTr(String iso) {
    final p = iso.split('-');
    return p.length == 3 ? '${p[2]}.${p[1]}.${p[0]}' : iso;
  }

  Widget _kpi(String label, String value, IconData icon, {String? hint, bool strong = false, Key? key}) {
    const green = NohutBrand.green;
    return Container(
      key: key,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: strong ? green : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: strong ? green : const Color(0xffE4E7E1)),
      ),
      child: Row(children: [
        Container(width: 38, height: 38, decoration: BoxDecoration(
            color: strong ? Colors.white.withValues(alpha: 0.12) : green.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, size: 20, color: strong ? NohutBrand.gold : green)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label.toUpperCase(), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.6,
              color: strong ? Colors.white.withValues(alpha: 0.7) : NohutBrand.muted)),
          const SizedBox(height: 2),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value,
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: strong ? Colors.white : NohutBrand.ink))),
          if (hint != null) Text(hint, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: strong ? Colors.white.withValues(alpha: 0.7) : NohutBrand.muted)),
        ])),
      ]),
    );
  }

  Widget _money(String label, int cents, {Color? color, bool bold = false}) => SizedBox(width: 104,
    child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
      Text(label, style: const TextStyle(fontSize: 10.5, color: NohutBrand.muted, fontWeight: FontWeight.w700)),
      Text(formatTry(cents), style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w700, color: color)),
    ]));

  Widget _orderRow(Json order) {
    final lines = activeLines(order);
    final items = lines.map((l) => '${l['qty'] ?? 0}× ${l['name'] ?? l['productKey'] ?? 'Ürün'}').join(', ');
    final linked = savedCustomers(widget.state).any((c) =>
        order['customer'] is Map && c['id'] == (order['customer'] as Map)['id']);
    return Container(
      key: ValueKey('account-order-${order['id']}'),
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xffEEF0EC)))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Sipariş #${displayOrderNumber(order)} · Hesap Tarihi: ${_dateTr(pickupAccountDate(order))}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
            if (order['accountDate'] != null)
              Text('İlk kayıt: ' + istanbulStamp(order['createdAt']),
                  style: const TextStyle(fontSize: 11.5, color: NohutBrand.muted)),
            const SizedBox(height: 2),
            Text(items, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: NohutBrand.muted, fontSize: 12.5)),
          ])),
          _money('Toplam', orderTotalCents(order)),
          _money('Ödenen', orderPaidCents(order), color: const Color(0xff2E7D4F)),
          _money('Kalan', orderDueCents(order), color: const Color(0xffB3261E), bold: true),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, alignment: WrapAlignment.end, children: [
          TextButton.icon(
            onPressed: () => widget.onOpenOrder(order),
            icon: const Icon(Icons.receipt_long_outlined, size: 18),
            label: const Text('Sipariş Detayı')),
          if (widget.onCorrectDate != null)
            TextButton.icon(
              key: ValueKey('edit-account-date-${order['id']}'),
              onPressed: () => _editDate(order),
              icon: const Icon(Icons.edit_calendar_outlined, size: 18),
              label: const Text('Tarihi Düzenle')),
          if (!linked)
            TextButton.icon(
              key: ValueKey('link-legacy-' + order['id'].toString()),
              onPressed: () => _linkLegacyOrder(order),
              icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
              label: const Text('Müşteriye Bağla')),
          FilledButton.icon(
            onPressed: () => widget.onPayOrder(order),
            icon: const Icon(Icons.payments_outlined, size: 18),
            label: const Text('Ödeme Al')),
        ]),
      ]),
    );
  }

  Widget _account(PickupAccount account) {
    final open = _open.contains(account.key);
    final partial = account.orders.any((o) => orderPaidCents(o) > 0);
    final initials = account.name.trim().isEmpty ? '?' : account.name.trim().characters.first.toUpperCase();
    return Card(
      key: ValueKey(account.key),
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          onTap: () => setState(() => open ? _open.remove(account.key) : _open.add(account.key)),
          child: Padding(padding: const EdgeInsets.fromLTRB(16, 12, 12, 12), child: Row(children: [
            CircleAvatar(radius: 21, backgroundColor: NohutBrand.gold.withValues(alpha: 0.2),
                child: Text(initials, style: const TextStyle(fontWeight: FontWeight.w900, color: NohutBrand.ink))),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text(account.name, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
                if (partial) ...[
                  const SizedBox(width: 8),
                  Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: const Color(0xffA66A00).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(99)),
                      child: const Text('Kısmi ödeme', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
                          color: Color(0xffA66A00)))),
                ],
              ]),
              Text(
                (account.phone.isEmpty ? '' : account.phone + ' · ') +
                account.orders.length.toString() + ' ödenmemiş sipariş · en eski ' + _dateTr(_oldest(account)),
                style: const TextStyle(color: NohutBrand.muted, fontSize: 12.5)),
            ])),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              const Text('KALAN', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: NohutBrand.muted)),
              Text(formatTry(account.dueCents),
                  style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: NohutBrand.ink)),
            ]),
            const SizedBox(width: 6),
            Icon(open ? Icons.expand_less : Icons.expand_more, color: NohutBrand.muted),
          ])),
        ),
        if (open) ...[
          Container(
            color: NohutBrand.cream,
            padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
            child: Row(children: [
              if (account.key.startsWith('order:'))
                const Expanded(child: Text('Telefon veya kayıtlı müşteri kimliği yok: aynı isimli farklı müşteriler yanlışlıkla birleştirilmez.',
                    style: TextStyle(fontSize: 12, color: NohutBrand.muted)))
              else const Spacer(),
              if (widget.onPrintAccount != null)
                OutlinedButton.icon(
                  key: ValueKey('account-print-' + account.key),
                  onPressed: () => widget.onPrintAccount!(account),
                  icon: const Icon(Icons.print_outlined, size: 18),
                  label: Text(account.orders.length > 1 ? 'Tümünün Fişini Yazdır' : 'Hesap Fişi Yazdır')),
              if (account.key.startsWith('id:') || account.key.startsWith('phone:')) ...[
                const SizedBox(width: 8),
                FilledButton.icon(
                  key: ValueKey('combined-pay-' + account.key),
                  onPressed: account.orders.length > 1 ? () => widget.onPayAccount(account.orders) : null,
                  icon: const Icon(Icons.library_add_check, size: 18),
                  label: const Text('Tüm Siparişleri Birlikte Öde')),
              ],
            ]),
          ),
          for (final order in account.orders) _orderRow(order),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = accounts;
    if (sort == 'old') {
      rows.sort((a, b) => _oldest(a).compareTo(_oldest(b)));
    } else {
      rows.sort((a, b) => b.dueCents.compareTo(a.dueCents));
    }
    final all = pickupOpenAccounts(widget.state);
    final total = rows.fold<int>(0, (sum, a) => sum + a.dueCents);
    final orders = all.fold<int>(0, (n, a) => n + a.orders.length);
    final partial = all.expand((a) => a.orders).where((o) => orderPaidCents(o) > 0).length;
    final oldest = all.isEmpty ? null : all.map(_oldest).reduce((x, y) => x.compareTo(y) <= 0 ? x : y);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The window header already names this page.
        const Text('Gel-Al · Ödenmemiş ve kısmen ödenmiş hesaplar. Bakiye gerçek ödeme kayıtlarından hesaplanır.',
            style: TextStyle(color: NohutBrand.muted)),
        const SizedBox(height: 14),
        LayoutBuilder(builder: (context, box) {
          final cols = box.maxWidth >= 1000 ? 4 : 2;
          final w = (box.maxWidth - 12 * (cols - 1)) / cols;
          return Wrap(spacing: 12, runSpacing: 12, children: [
            SizedBox(width: w, child: _kpi('Kalan Toplam', formatTry(total), Icons.account_balance_wallet_outlined,
                hint: '${rows.length} açık hesap', strong: true, key: const ValueKey('accounts-total'))),
            SizedBox(width: w, child: _kpi('Ödenmemiş sipariş', '$orders', Icons.receipt_long_outlined,
                hint: 'Gel-Al, tüm günler')),
            SizedBox(width: w, child: _kpi('Kısmi ödenen', '$partial', Icons.pie_chart_outline,
                hint: 'Bir kısmı tahsil edilmiş')),
            SizedBox(width: w, child: _kpi('En eski hesap', oldest == null ? '—' : _dateTr(oldest), Icons.history,
                hint: 'Hesap tarihine göre')),
          ]);
        }),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: TextField(
            decoration: const InputDecoration(
              isDense: true,
              hintText: 'Müşteri adı, telefon veya sipariş numarası ara',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (s) => setState(() => query = s),
          )),
          const SizedBox(width: 12),
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'due', label: Text('En yüksek tutar')),
              ButtonSegment(value: 'old', label: Text('En eski')),
            ],
            selected: {sort},
            onSelectionChanged: (v) => setState(() => sort = v.first)),
        ]),
        const SizedBox(height: 12),
        if (rows.isEmpty)
          Card(child: Padding(padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20), child: Column(children: [
            const Icon(Icons.task_alt, size: 36, color: Color(0xff2E7D4F)),
            const SizedBox(height: 8),
            Text(query.trim().isEmpty ? 'Açık Gel-Al hesabı bulunamadı.' : 'Aramayla eşleşen açık hesap yok.',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            const SizedBox(height: 4),
            const Text('Ödenmemiş bir Gel-Al siparişi olduğunda müşteri adıyla burada toplanır.',
                style: TextStyle(color: NohutBrand.muted)),
          ])))
        else
          for (final account in rows) _account(account),
      ],
    );
  }
}
