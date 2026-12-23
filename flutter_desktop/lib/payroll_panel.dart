/// Personel › Maaşlar: the week's wage ledger of the whole team (moved from
/// Finans, owner 2026-12-22). Same rules as the phones: [payrollWeek].
library;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'finance_logic.dart';
import 'ledger_ui.dart';
import 'operations_ui.dart' show EditState;
import 'payroll.dart' show payrollWeek;
import 'pos_logic.dart';
import 'staff_stats.dart';
import 'workforce.dart' show istanbulDayOfInstant;

Color payStatusColor(String status) => switch (status) {
  'Ödendi' => Ledger.credit,
  'Kısmen Ödendi' => Ledger.amber,
  'Ödenmedi' => Ledger.debit,
  _ => Ledger.muted,
};

class PayrollPanel extends StatefulWidget {
  const PayrollPanel({super.key, required this.state, required this.edit,
      required this.week, required this.onPay});
  final Json state;
  final EditState edit;
  /// Monday of the week shown.
  final String week;
  final ValueChanged<int> onPay;

  @override
  State<PayrollPanel> createState() => _PayrollPanelState();
}

class _PayrollPanelState extends State<PayrollPanel> {
  static String _try(double value) => value.toStringAsFixed(2);
  static String _tl(int cents) => (cents / 100).toStringAsFixed(2);
  static String _quantity(int milli) => (milli / 1000).toStringAsFixed(2)
      .replaceFirst(RegExp(r'\.?0+$'), '');
  static double _decimal(String value) {
    final n = double.tryParse(value.trim().replaceAll(',', '.'));
    if (n == null || !n.isFinite || n < 0 || n > 100000000) {
      throw const FormatException('Miktar veya fiyat geçersiz.');
    }
    return n;
  }
  static int _price(String text) => (_decimal(text) * 100).round();

  Future<void> _payrollForm([Json? current]) async {
    final people = asMaps(widget.state['employees']);
    if (people.isEmpty) {
      return;
    }
    int selected = current?['employeeId'] is int ?
      current!['employeeId'] as int : people.first['id'] as int;
    final hours = TextEditingController(text: current == null ?
      '0' : _try((current['workedMinutes'] as int) / 60));
    final bonus = TextEditingController(text: current == null ?
      '0' : _tl(current['bonusCents'] as int));
    final advance = TextEditingController(text: current == null ?
      '0' : _tl(current['advanceCents'] as int));
    bool paid = current?['paid'] == true;
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, changeDialog) {
          final employee = people.where((p) => p['id'] == selected).first;
          final payType = (employee['payType'] ?? '').toString();
          final rate = employee['payRateCents'];
          final configured = rate is int && rate > 0 &&
            ['Saatlik', 'Haftalık Sabit'].contains(payType);
          final hourly = payType == 'Saatlik';
          return AlertDialog(
            title: Text('Haftalık Maaş · ' + widget.week),
            content: SizedBox(
              width: 470,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DropdownButtonFormField<int>(
                      initialValue: selected,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Personel'),
                      items: [
                        for (final p in people)
                          DropdownMenuItem(
                            value: p['id'] as int,
                            child: Text((p['name'] ?? '').toString())),
                      ],
                      onChanged: current != null ? null : (v) =>
                        changeDialog(() => selected = v ?? selected),
                    ),
                    const SizedBox(height: 12),
                    Text(configured ?
                      payType + ' · ' + formatTry(rate) :
                      'Önce kişinin Hesap & Ayarlar sekmesinde ücret girin.',
                      style: TextStyle(
                        color: configured ? NohutBrand.green : NohutBrand.danger,
                        fontWeight: FontWeight.w700)),
                    const SizedBox(height: 12),
                    if (hourly) ...[
                      TextField(controller: hours,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Haftalık çalışma saati')),
                      const SizedBox(height: 10),
                    ],
                    TextField(controller: bonus,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Prim / Ek ödeme (₺)')),
                    const SizedBox(height: 10),
                    TextField(controller: advance,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Önceden verilen avans (₺)',
                        helperText: 'Avans giderden tekrar düşülmez; '
                          'yalnızca kalan ödeme tutarını azaltır.')),
                    const SizedBox(height: 10),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: paid,
                      title: const Text('Maaş ödendi'),
                      subtitle: const Text(
                        'Yalnızca kayıt; banka/kasadan para çekmez.'),
                      onChanged: current?['paid'] == true ? null : (v) =>
                        changeDialog(() => paid = v ?? false),
                    ),
                    if (error != null)
                      Text(error!, style: const TextStyle(color: NohutBrand.danger)),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Vazgeç')),
              FilledButton(
                key: const ValueKey('finance-payroll-save'),
                onPressed: !configured ? null : () {
                  try {
                    final minutes = hourly ?
                      (_decimal(hours.text) * 60).round() : 0;
                    final ok = widget.edit((state) => saveWeeklyPayroll(state,
                      employeeId: selected,
                      weekStart: widget.week,
                      workedMinutes: minutes,
                      bonusCents: _price(bonus.text),
                      advanceCents: _price(advance.text),
                      paid: paid));
                    if (ok) Navigator.pop(dialogContext);
                  } on FormatException catch (e) {
                    changeDialog(() => error = e.message);
                  }
                },
                child: const Text('Kaydet'),
              ),
            ],
          );
        },
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));
    hours.dispose(); bonus.dispose(); advance.dispose();
  }

  /// Payroll ledger (same math as the phones: payrollWeek): earned, paid,
  /// remaining and status per person for the selected widget.week.
  Widget _ledger(List<Json> rows) {
    if (rows.isEmpty) return const SizedBox.shrink();
    String money(Object? c) => c is int ? formatTry(c) : '—';
    return LedgerTable(
      key: const ValueKey('payroll-ledger'),
      columns: const [
        LedgerColumn('Maaş Defteri · Personel', flex: 3),
        LedgerColumn('Saat', flex: 1, end: true),
        LedgerColumn('Kazanılan', flex: 2, end: true),
        LedgerColumn('Ödenen', flex: 2, end: true),
        LedgerColumn('Kalan', flex: 2, end: true),
        LedgerColumn('Durum', flex: 2),
        LedgerColumn('', width: 96, end: true),
      ],
      rows: [
        for (final r in rows) [
          Row(children: [StaffFace('${r['name']}', size: 26), Expanded(child: ledgerCell('${r['name']}', strong: true))]),
          ledgerCell(r['minutes'] is int && (r['minutes'] as int) > 0
            ? _quantity((r['minutes'] as int) * 1000 ~/ 60) + ' sa' : '—',
            figure: true),
          ledgerCell(money(r['earnedCents']), figure: true),
          ledgerCell(money(r['paidCents']), figure: true),
          ledgerCell(money(r['remainingCents']), figure: true,
            color: (r['remainingCents'] is int && (r['remainingCents'] as int) > 0)
              ? Ledger.debit : null),
          LedgerStatus('${r['financialStatus']}',
            payStatusColor('${r['financialStatus']}')),
          if (r['legacy'] == true) const SizedBox.shrink()
          else TextButton(
            key: ValueKey('payroll-pay-${r['employeeId']}'),
            onPressed: () => widget.onPay(r['employeeId'] as int),
            child: Text((r['paidCents'] as int? ?? 0) > 0 ? 'Ödemeler' : 'Ödeme yaz')),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = financeRows(widget.state, 'weeklyPayroll')
      .where((p) => p['weekStart'] == widget.week)
      .toList();
    final rows = payrollWeek(widget.state, widget.week, today: istanbulDayOfInstant(DateTime.now()));
    final ledgerEarned = rows
      .where((r) => r['legacy'] != true && r['earnedCents'] is int)
      .fold<int>(0, (v, r) => v + (r['earnedCents'] as int));
    final total = list.fold<int>(0, (v, p) => v + (p['grossCents'] as int)) + ledgerEarned;
    final paid = rows.fold<int>(0, (v, r) =>
      v + (r['paidCents'] is int ? r['paidCents'] as int : 0));
    final remaining = rows.fold<int>(0, (v, r) =>
      v + (r['remainingCents'] is int ? r['remainingCents'] as int : 0));
    final unknown = rows.where((r) => r['financialStatus'] == 'Ücret belirlenmedi').length;
    return LedgerSheet(child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LedgerHead(kicker: 'Haftalık defter', title: 'Haftalık Maaşlar', size: 21,
          trailing: OutlinedButton.icon(
            key: const ValueKey('finance-new-payroll'),
            onPressed: () => _payrollForm(),
            icon: const Icon(Icons.add),
            label: const Text('Elle Haftalık Kayıt'))),
        const SizedBox(height: 14),
        LedgerFigures([
          LedgerFigure('Haftalık hak ediş', formatTry(total),
            foot: unknown > 0 ? '$unknown kişide ücret belirlenmedi' : null),
          LedgerFigure('Ödenen', formatTry(paid), color: Ledger.credit),
          LedgerFigure('Kalan', formatTry(remaining),
            color: remaining > 0 ? Ledger.debit : Ledger.ink),
        ]),
        const SizedBox(height: 22),
        _ledger(rows),
        if (list.isEmpty && rows.isEmpty)
          LedgerTable(columns: const [LedgerColumn('Maaş Defteri')], rows: const [],
            empty: 'Bu hafta için maaş kaydı yok.'),
        if (list.isNotEmpty) ...[
          const SizedBox(height: 22),
          const Text('ELLE GİRİLEN HAFTALIK KAYITLAR', style: Ledger.caps),
          const SizedBox(height: 4),
        ],
        for (final p in list)
          LedgerLine(
            leading: StaffFace('${p['employeeName'] ?? ''}', size: 30, gap: 0),
            label: (p['employeeName'] ?? '').toString(),
            note: (p['payType'] ?? '').toString() +
              ' · ' + formatTry(p['rateCents'] as int) +
              (p['payType'] == 'Saatlik' ?
                ' × ' + _quantity((p['workedMinutes'] as int) * 1000 ~/ 60) +
                  ' saat' : '') +
              ' · Prim: ' + formatTry(p['bonusCents'] as int) +
              ' · Avans: ' + formatTry(p['advanceCents'] as int) +
              ' · Kalan ödeme: ' + formatTry(p['payableCents'] as int) +
              (p['paid'] == true ? ' · Ödendi' : ' · Ödenmedi'),
            amount: formatTry(p['grossCents'] as int),
            trailing: p['paid'] == true ? const SizedBox(width: 40) :
              PopupMenuButton<String>(
                tooltip: 'Maaş işlemleri',
                onSelected: (action) {
                  if (action == 'edit') {
                    _payrollForm(p);
                  } else {
                    widget.edit((s) => markWeeklyPayrollPaid(
                      s, p['employeeId'] as int, widget.week));
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'edit', child: Text('Düzenle')),
                  PopupMenuItem(value: 'paid',
                    child: Text('Ödendi Olarak İşaretle')),
                ],
              ),
          ),
        const SizedBox(height: 18),
        const LedgerNote('Kazanılan, kaydedilen Mesai saatlerinden ve o günkü ücretten hesaplanır. '
          'Haftalık gider, haftanın bittiği ayda Finans’a bir kez yazılır. '
          'Ödeme kaydı para göndermez; yalnız ödendiğini yazar. SGK ayrı aylık giderdir.'),
      ],
    ));
  }
}
