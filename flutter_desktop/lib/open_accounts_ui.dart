import 'package:flutter/material.dart';

import 'brand.dart';
import 'nohut_ui.dart';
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
    this.onRename,
  });
  /// Adı Düzenle: account key, new name, new phone.
  final void Function(String key, String name, String phone)? onRename;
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

  Future<void> _rename(PickupAccount account) async {
    final name = TextEditingController(text: account.name == 'İsimsiz Gel-Al' ? '' : account.name);
    final phone = TextEditingController(text: account.phone);
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, update) => AlertDialog(
      title: const Text('Müşteri Adını Düzenle'),
      content: SizedBox(width: 380, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Yeni ad bu müşterinin bütün açık siparişlerinde görünür. Tutarlar ve ödemeler değişmez.'),
        const SizedBox(height: 12),
        TextField(key: const ValueKey('account-name'), controller: name, autofocus: true, maxLength: 120,
          onChanged: (_) => update(() {}), decoration: const InputDecoration(labelText: 'Müşteri adı')),
        TextField(key: const ValueKey('account-phone'), controller: phone, maxLength: 40, keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'Telefon (isteğe bağlı)')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('account-name-save'), onPressed: name.text.trim().isEmpty ? null : () => Navigator.pop(ctx, true),
          child: const Text('Kaydet')),
      ])));
    final result = (name.text.trim(), phone.text.trim());
    // The dialog is still closing and draws its fields once more.
    WidgetsBinding.instance.addPostFrameCallback((_) => Future<void>.delayed(const Duration(milliseconds: 400), () {
      name.dispose();
      phone.dispose();
    }));
    if (ok == true && mounted) widget.onRename?.call(account.key, result.$1, result.$2);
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
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: NohutBrand.lineSoft))),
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
          _money('Ödenen', orderPaidCents(order), color: NohutBrand.success),
          _money('Kalan', orderDueCents(order), color: NohutBrand.danger, bold: true),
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
                      decoration: BoxDecoration(color: NohutBrand.warning.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(99)),
                      child: const Text('Kısmi ödeme', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
                          color: NohutBrand.warning))),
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
              if (widget.onRename != null) ...[
                OutlinedButton.icon(
                  key: ValueKey('account-rename-' + account.key),
                  onPressed: () => _rename(account),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Adı Düzenle')),
                const SizedBox(width: 8),
              ],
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
        const NohutBar(kicker: 'Gel-Al · veresiye defteri', title: 'Ödenmemiş hesaplar',
          subtitle: 'Ödenmemiş ve kısmen ödenmiş siparişler. Bakiye gerçek ödeme kayıtlarından hesaplanır.'),
        const SizedBox(height: 14),
        NohutFigures([
          NohutFigure(key: const ValueKey('accounts-total'), label: 'Kalan Toplam', value: formatTry(total),
            icon: Icons.account_balance_wallet_outlined, foot: '${rows.length} açık hesap',
            color: total > 0 ? NohutBrand.danger : null),
          NohutFigure(label: 'Ödenmemiş sipariş', value: '$orders', icon: Icons.receipt_long_outlined, foot: 'Gel-Al, tüm günler'),
          NohutFigure(label: 'Kısmi ödenen', value: '$partial', icon: Icons.pie_chart_outline, foot: 'Bir kısmı tahsil edilmiş'),
          NohutFigure(label: 'En eski hesap', value: oldest == null ? '—' : _dateTr(oldest), icon: Icons.history,
            foot: 'Hesap tarihine göre'),
        ]),
        const SizedBox(height: 14),
        NohutFilters(rows: [('', [
          SizedBox(width: 380, child: TextField(
            decoration: const InputDecoration(
              isDense: true,
              hintText: 'Müşteri adı, telefon veya sipariş numarası ara',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (s) => setState(() => query = s),
          )),
          for (final (value, label) in const [('due', 'En yüksek tutar'), ('old', 'En eski')])
            NohutChip(label: label, selected: sort == value, onTap: () => setState(() => sort = value)),
        ])]),
        const SizedBox(height: 12),
        if (rows.isEmpty)
          NohutEmpty(query.trim().isEmpty ? 'Açık Gel-Al hesabı bulunamadı.' : 'Aramayla eşleşen açık hesap yok.',
            icon: Icons.task_alt,
            text: 'Ödenmemiş bir Gel-Al siparişi olduğunda müşteri adıyla burada toplanır.')
        else
          for (final account in rows) _account(account),
      ],
    );
  }
}
