/// Avans ve alacak (owner 2026-12-22): what the shop owes a person (date, how
/// much, what, where), an advance request, and "Parayı aldım". The person's
/// "aldım" and the Yönetici's "Ödendi" are two ways to the same record, so
/// one payment is never counted twice.
library;

import 'package:flutter/material.dart';

import 'cloud_link.dart';
import 'owner_payroll.dart' show parseTl;
import 'pos_api.dart' show money, rows;
import 'style.dart';
import 'work_page.dart' show WorkFormat;

int _i(Object? v) => v is num ? v.toInt() : 0;

String methodText(Object? m) => m == 'Havale/EFT' ? 'IBAN / Havale' : '${m ?? ''}';

String _plain(int cents) {
  final k = cents % 100;
  return '${cents ~/ 100}${k == 0 ? '' : ',${k.toString().padLeft(2, '0')}'}';
}

Future<Json> loadMoney(CloudLink link) async {
  final r = await link.read('nohut_staff_money_view', const {});
  if (r['status'] != 'ok') throw const FormatException('Avans ve alacak bilgisi alınamadı.');
  return r;
}

/// The dashboard card of Personel and Yönetici.
class MoneyCard extends StatefulWidget {
  const MoneyCard({super.key, required this.link, this.team = false});
  final CloudLink link;
  /// True on the Yönetici dashboard: what waits for a decision.
  final bool team;
  @override
  State<MoneyCard> createState() => _MoneyCardState();
}

class _MoneyCardState extends State<MoneyCard> {
  Json? data;
  bool failed = false;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final r = await loadMoney(widget.link);
      if (mounted) setState(() { data = r; failed = false; });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> _open() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => MoneyPage(link: widget.link, team: widget.team)));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final open = rows(data?[widget.team ? 'team' : 'claims']).where((c) => c['state'] == 'open').toList();
    int sum(String kind) => open.where((c) => c['kind'] == kind).fold(0, (n, c) => n + _i(c['amountCents']));
    final owed = sum('masraf'), advance = sum('avans');
    Widget cell(String label, int cents, String key) => Expanded(child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: nc.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
            child: Text(data == null ? '—' : money(cents), key: ValueKey(key),
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: cents > 0 ? nc.heading : nc.ink))),
      ]));
    return Card(
      key: const ValueKey('home-money'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: _open, child: Padding(padding: const EdgeInsets.fromLTRB(16, 12, 12, 14), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.swap_horiz_rounded, color: nc.heading),
            const SizedBox(width: 8),
            const Expanded(child: Text('Avans ve alacak', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5))),
            if (open.isNotEmpty) NohutPill('${open.length} bekliyor', tone: NohutTone.warning),
            Icon(Icons.chevron_right, color: nc.muted),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            cell(widget.team ? 'Personele borç' : 'Dükkandan alacağım', owed, 'money-owed'),
            const SizedBox(width: 12),
            cell(widget.team ? 'İstenen avans' : 'İstediğim avans', advance, 'money-advance'),
          ]),
          if (failed && data == null) Padding(padding: const EdgeInsets.only(top: 6),
              child: Text('Şu an alınamadı. Dokunup tekrar deneyin.', style: TextStyle(color: nc.muted, fontSize: 12.5))),
        ]))),
    );
  }
}

class MoneyPage extends StatefulWidget {
  const MoneyPage({super.key, required this.link, this.team = false});
  final CloudLink link;
  final bool team;
  @override
  State<MoneyPage> createState() => _MoneyPageState();
}

class _MoneyPageState extends State<MoneyPage> {
  Json? data;
  String? error;
  bool busy = false;
  late bool team = widget.team;
  /// A refused command keeps its answer; the next try needs a new id.
  final _retry = <String, String>{};

  @override
  void initState() { super.initState(); _load(); }

  String get today => '${data?['today'] ?? ''}';

  Future<void> _load() async {
    setState(() { busy = true; error = null; });
    try {
      final r = await loadMoney(widget.link);
      if (mounted) setState(() => data = r);
    } catch (e) {
      if (mounted) setState(() => error = e is FormatException ? e.message : 'Bağlantı kurulamadı.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _run(Future<String?> Function() work) async {
    if (busy) return;
    setState(() => busy = true);
    String? text;
    try {
      text = await work();
    } catch (e) {
      text = e is FormatException ? e.message : 'Bağlantı koptu. Listeyi kontrol edip tekrar deneyin.';
    }
    if (!mounted) return;
    setState(() => busy = false);
    if (text != null) _say(text);
    await _load();
  }

  Future<void> _claim(String kind) async {
    final v = await showModalBottomSheet<Json>(context: context, isScrollControlled: true, showDragHandle: true,
        builder: (_) => _ClaimSheet(kind: kind, today: today));
    if (v == null || !mounted) return;
    final id = widget.link.requestIdFor('claim:${DateTime.now().microsecondsSinceEpoch}');
    await _run(() async {
      final r = await widget.link.read('nohut_staff_claim_save', {'p_id': id, 'p_kind': kind, 'p_day': v['day'],
        'p_amount': v['amount'], 'p_what': v['what'], 'p_place': v['place']});
      return switch (r['status']) {
        'ok' => kind == 'avans' ? 'Avans isteğiniz Yönetici’ye gönderildi ✓' : 'Kaydedildi; Yönetici’ye gönderildi ✓',
        'not_linked' => 'Hesabınız bir personel kaydına bağlı değil. Yönetici’ye söyleyin.',
        'too_many' => 'Çok fazla bekleyen kayıt var. Önce eskiler sonuçlansın.',
        _ => 'Kaydedilemedi. Bilgileri kontrol edin.',
      };
    });
  }

  Future<String?> _decide(String id, String state, String? method) async {
    final r = await widget.link.read('nohut_staff_claim_decide', {'p_id': id, 'p_state': state, 'p_method': method});
    return switch (r['status']) {
      'ok' => switch (state) { 'paid' => 'Ödendi olarak kaydedildi ✓', 'cancelled' => 'İstek geri alındı.', _ => 'Reddedildi.' },
      'already_decided' => 'Bu kayıt zaten sonuçlanmış.',
      _ => 'Kayıt bulunamadı.',
    };
  }

  /// Sends one money command at most once for [claim], whoever presses.
  Future<(String, String?)> _once(String claim, String action, Json payload) async {
    var id = _retry[claim] ?? claim;
    var (state, why) = await widget.link.waitCommand(id, attempts: 1);
    if (state == 'rejected') {
      id = _retry[claim] = widget.link.requestIdFor('retry:$claim:${DateTime.now().microsecondsSinceEpoch}');
      state = 'pending';
    }
    if (state != 'confirmed') {
      await widget.link.enqueue(action, {...payload, 'requestId': id});
      (state, why) = await widget.link.waitCommand(id, attempts: 5);
    }
    return (state, why);
  }

  /// "Aldım" by the person: an advance also goes to Maaş, an expense does not.
  Future<void> _received(Json c) async {
    final method = await _askMethod('Parayı nasıl aldınız?', money(_i(c['amountCents'])));
    if (method == null || !mounted) return;
    await _run(() async {
      if (c['kind'] == 'avans') {
        final (state, why) = await _once('${c['id']}', 'pay_received', {
          'weekStart': WorkFormat.mondayOf(today), 'paidOn': today, 'method': method, 'kind': 'Avans', 'amountCents': c['amountCents']});
        if (state == 'rejected') return 'Kaydedilmedi: ${why ?? 'işlem reddedildi.'}';
      }
      return _decide('${c['id']}', 'paid', method);
    });
  }

  /// "Ödendi" by the Yönetici.
  Future<void> _pay(Json c) async {
    final method = await _askMethod('${c['name']} · nasıl ödediniz?', money(_i(c['amountCents'])));
    if (method == null || !mounted) return;
    await _run(() async {
      if (c['kind'] == 'avans') {
        final week = WorkFormat.mondayOf(today), cents = _i(c['amountCents']);
        final r = await widget.link.read('nohut_payroll_week', {'p_week_start': week});
        final row = rows(r['rows'])
            .where((x) => x['employeeId'] == c['employeeId']).firstOrNull;
        final (state, why) = await _once('${c['id']}', 'payroll_payment', {
          'employeeId': c['employeeId'], 'weekStart': week, 'paidOn': today, 'method': method, 'kind': 'Avans',
          'cashCents': method == 'Nakit' ? cents : 0, 'bankCents': method == 'Nakit' ? 0 : cents,
          'expectedPaidCents': _i(row?['paidCents'])});
        if (state == 'rejected') return 'Kaydedilmedi: ${why ?? 'işlem reddedildi.'}';
        if (state != 'confirmed') return 'Nohut POS’a gönderildi. POS açılınca yazılır; sonra burada tekrar “Ödendi”ye dokunun.';
      }
      return _decide('${c['id']}', 'paid', method);
    });
  }

  Future<void> _gotPaid() async {
    final v = await showModalBottomSheet<Json>(context: context, isScrollControlled: true, showDragHandle: true,
        builder: (_) => _ReceivedSheet(link: widget.link, today: today));
    if (v == null || !mounted) return;
    final id = widget.link.requestIdFor('received:${DateTime.now().microsecondsSinceEpoch}');
    await _run(() async {
      await widget.link.enqueue('pay_received', {...v, 'requestId': id});
      final (state, why) = await widget.link.waitCommand(id, attempts: 5);
      return switch (state) {
        'confirmed' => 'Kaydedildi ✓ Maaşınıza işlendi.',
        'rejected' => 'Kaydedilmedi: ${why ?? 'işlem reddedildi.'}',
        _ => 'Kaydınız alındı. Nohut POS açılınca maaşınıza işlenir.',
      };
    });
  }

  Future<String?> _askMethod(String title, String amount) => showModalBottomSheet<String>(
    context: context, showDragHandle: true,
    builder: (ctx) => SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), child: Column(
      mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: Theme.of(ctx).textTheme.titleLarge),
        Text(amount, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: ctx.nohut.heading)),
        const SizedBox(height: 14),
        FilledButton.icon(key: const ValueKey('method-cash'), onPressed: () => Navigator.pop(ctx, 'Nakit'),
            icon: const Icon(Icons.payments_outlined), label: const Text('Nakit')),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(key: const ValueKey('method-iban'), onPressed: () => Navigator.pop(ctx, 'Havale/EFT'),
            icon: const Icon(Icons.account_balance_outlined), label: const Text('IBAN / Havale')),
      ]))));

  Widget _claimCard(Json c, {required bool boss}) {
    final nc = context.nohut;
    final open = c['state'] == 'open', id = '${c['id']}';
    final advance = c['kind'] == 'avans';
    final (label, tone) = switch (c['state']) {
      'open' => ('Bekliyor', NohutTone.warning),
      'paid' => ('Ödendi · ${methodText(c['method'])}', NohutTone.success),
      'rejected' => ('Reddedildi', NohutTone.danger),
      _ => ('Geri alındı', NohutTone.neutral),
    };
    return Card(key: ValueKey('claim-$id'), child: Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(boss ? '${c['name']}' : advance ? 'Avans' : 'Dükkan için ödedim',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
            Text([WorkFormat.day('${c['date']}'), if (boss) advance ? 'Avans istiyor' : 'Dükkan için ödedi'].join(' · '),
                style: TextStyle(color: nc.muted, fontSize: 12.5)),
          ])),
          Text(money(_i(c['amountCents'])), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
        ]),
        if ('${c['what'] ?? ''}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('${c['what']}')),
        if ('${c['place'] ?? ''}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Row(children: [
          Icon(Icons.place_outlined, size: 16, color: nc.muted), const SizedBox(width: 4),
          Expanded(child: Text('${c['place']}', style: TextStyle(color: nc.muted, fontSize: 13))),
        ])),
        const SizedBox(height: 10),
        if (!open) Align(alignment: Alignment.centerLeft, child: NohutPill(label, tone: tone))
        else Row(children: [
          Expanded(child: OutlinedButton(
            key: ValueKey(boss ? 'claim-reject-$id' : 'claim-cancel-$id'),
            onPressed: busy ? null : () => _run(() => _decide(id, boss ? 'rejected' : 'cancelled', null)),
            child: Text(boss ? 'Reddet' : 'Geri Al'))),
          const SizedBox(width: 10),
          Expanded(child: FilledButton(
            key: ValueKey(boss ? 'claim-pay-$id' : 'claim-got-$id'),
            onPressed: busy ? null : () => boss ? _pay(c) : _received(c),
            child: Text(boss ? 'Ödendi' : 'Aldım'))),
        ]),
      ])));
  }

  Widget _moneyRow(Json p, {String? state, String? message}) {
    final nc = context.nohut;
    return Card(child: ListTile(
      leading: Icon(p['method'] == 'Nakit' ? Icons.payments_outlined : Icons.account_balance_outlined, color: nc.heading),
      title: Text('${p['kind'] == 'Ödeme' ? 'Maaş' : p['kind'] ?? 'Maaş'} · ${methodText(p['method'])}',
          style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text([WorkFormat.day('${p['paidOn']}'), 'hafta ${WorkFormat.day('${p['weekStart']}')}',
        if (state != null) state, if ((message ?? '').isNotEmpty) message!].join(' · ')),
      trailing: Text(money(_i(p['amountCents'])), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final d = data, nc = context.nohut;
    final claims = rows(d?['claims']), all = rows(d?['team']);
    final received = rows(d?['received']), payments = rows(d?['payments']);
    final linked = d?['linked'] == true;
    Widget empty(String text) => Card(child: NohutEmpty(icon: Icons.swap_horiz_rounded, message: text));
    Widget action(String key, IconData icon, String title, String text, VoidCallback onTap) => Card(child: ListTile(
      key: ValueKey(key), leading: Icon(icon, color: nc.heading),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(text), trailing: const Icon(Icons.chevron_right), onTap: busy ? null : onTap));
    return Scaffold(
      appBar: AppBar(title: const Text('Avans ve alacak')),
      body: RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
        if (busy) const LinearProgressIndicator(),
        if (d?['manage'] == true && linked) Padding(padding: const EdgeInsets.only(bottom: 10), child: SegmentedButton<bool>(
          key: const ValueKey('money-side'), showSelectedIcon: false,
          segments: const [ButtonSegment(value: true, label: Text('Ekip')), ButtonSegment(value: false, label: Text('Benim'))],
          selected: {team}, onSelectionChanged: (s) => setState(() => team = s.first))),
        if (error != null && d == null)
          Card(child: NohutEmpty(icon: Icons.cloud_off_outlined, message: error!, action: 'Tekrar dene', onAction: _load))
        else if (d != null && team) ...[
          if (all.isEmpty) empty('Bekleyen avans veya alacak yok.'),
          for (final c in all) _claimCard(c, boss: true),
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(
            '“Ödendi” para göndermez, yalnız kaydeder. Avans maaştan düşülür. Dükkan için yapılan harcama Finans’a '
            'kendiliğinden eklenmez; gerekirse Finans › Gider’den girin.',
            style: TextStyle(color: nc.muted, fontSize: 12.5, height: 1.35))),
        ] else if (d != null && !linked) empty('Hesabınız bir personel kaydına bağlı değil. Yönetici’ye söyleyin.')
        else if (d != null) ...[
          action('money-expense', Icons.shopping_basket_outlined, 'Dükkan için ödedim', 'Tarih, tutar, ne ve nerede', () => _claim('masraf')),
          action('money-ask', Icons.front_hand_outlined, 'Avans iste', 'Yönetici’ye bildirim gider', () => _claim('avans')),
          action('money-got', Icons.check_circle_outline, 'Maaşımı / avansımı aldım', 'Tutar ve nasıl aldığınız · hemen kaydedilir', _gotPaid),
          const NohutSection('İsteklerim'),
          if (claims.isEmpty) empty('Henüz kayıt yok.'),
          for (final c in claims) _claimCard(c, boss: false),
          if (received.isNotEmpty) const NohutSection('Aldım dediklerim'),
          for (final p in received) _moneyRow(p, message: p['state'] == 'rejected' ? '${p['message'] ?? ''}' : null,
            state: switch (p['state']) { 'rejected' => 'Kaydedilmedi', 'expired' => 'Süresi doldu, tekrar girin',
              'confirmed' => 'Kaydedildi', _ => 'Nohut POS bekleniyor' }),
          const NohutSection('Aldığım ödemeler'),
          if (payments.isEmpty) empty('Kayıtlı ödeme yok.'),
          for (final p in payments) _moneyRow(p),
        ],
      ])),
    );
  }
}

class _ClaimSheet extends StatefulWidget {
  const _ClaimSheet({required this.kind, required this.today});
  final String kind, today;
  @override
  State<_ClaimSheet> createState() => _ClaimSheetState();
}

class _ClaimSheetState extends State<_ClaimSheet> {
  final amount = TextEditingController(), what = TextEditingController(), place = TextEditingController();
  late String day = widget.today;
  String? error;

  @override
  void dispose() { amount.dispose(); what.dispose(); place.dispose(); super.dispose(); }

  void _save() {
    final cents = parseTl(amount.text);
    if (cents == null || cents <= 0 || cents > 10000000) return setState(() => error = 'Tutarı girin (ör. 250,50).');
    var text = what.text.trim();
    if (text.isEmpty) {
      if (widget.kind == 'masraf') return setState(() => error = 'Ne aldığınızı yazın.');
      text = 'Avans';
    }
    Navigator.pop(context, <String, dynamic>{'day': day, 'amount': cents, 'what': text,
      'place': place.text.trim().isEmpty ? null : place.text.trim()});
  }

  @override
  Widget build(BuildContext context) {
    final expense = widget.kind == 'masraf';
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(expense ? 'Dükkan için ödedim' : 'Avans iste', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        TextField(key: const ValueKey('claim-amount'), controller: amount, autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Tutar', suffixText: '₺')),
        const SizedBox(height: 10),
        if (expense) ...[
          _DayButton(day: day, today: widget.today, onPick: (d) => setState(() => day = d)),
          const SizedBox(height: 10),
        ],
        TextField(key: const ValueKey('claim-what'), controller: what, maxLength: 200,
            decoration: InputDecoration(labelText: expense ? 'Ne aldınız?' : 'Not (isteğe bağlı)')),
        if (expense) TextField(key: const ValueKey('claim-place'), controller: place, maxLength: 120,
            decoration: const InputDecoration(labelText: 'Nereden? (isteğe bağlı)')),
        if (error != null) Padding(padding: const EdgeInsets.only(bottom: 8),
            child: Text(error!, style: TextStyle(color: context.nohut.danger, fontWeight: FontWeight.w600))),
        const SizedBox(height: 6),
        FilledButton(key: const ValueKey('claim-save'), onPressed: _save, child: const Text('Gönder')),
      ])));
  }
}

class _DayButton extends StatelessWidget {
  const _DayButton({required this.day, required this.today, required this.onPick});
  final String day, today;
  final ValueChanged<String> onPick;
  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    icon: const Icon(Icons.event, size: 18),
    label: Text(day == today ? 'Bugün · ${WorkFormat.day(day)}' : WorkFormat.day(day)),
    onPressed: () async {
      final last = WorkFormat.parse(today);
      final d = await showDatePicker(context: context, initialDate: WorkFormat.parse(day),
          firstDate: last.subtract(const Duration(days: 119)), lastDate: last);
      if (d != null) onPick(WorkFormat.iso(d));
    });
}

class _ReceivedSheet extends StatefulWidget {
  const _ReceivedSheet({required this.link, required this.today});
  final CloudLink link;
  final String today;
  @override
  State<_ReceivedSheet> createState() => _ReceivedSheetState();
}

class _ReceivedSheetState extends State<_ReceivedSheet> {
  late String week = WorkFormat.addDays(WorkFormat.mondayOf(widget.today), -7);
  late String day = widget.today;
  final amount = TextEditingController();
  String kind = 'Ödeme';
  String? method, error;
  int? remaining, paid;
  bool loading = false;

  @override
  void initState() { super.initState(); _week(week); }
  @override
  void dispose() { amount.dispose(); super.dispose(); }

  /// What this week still owes, so the amount is ready to accept.
  Future<void> _week(String w) async {
    setState(() { week = w; remaining = paid = null; loading = true; });
    try {
      final r = await widget.link.read('nohut_workforce_own_week', {'p_week_start': w});
      final pay = r['week'] is Map ? (r['week'] as Map)['pay'] : null;
      if (!mounted || week != w) return;
      setState(() {
        remaining = pay is Map && pay['remainingCents'] is int ? pay['remainingCents'] as int : null;
        paid = pay is Map && pay['paidCents'] is int ? pay['paidCents'] as int : null;
        if (kind == 'Ödeme') amount.text = (remaining ?? 0) > 0 ? _plain(remaining!) : '';
      });
    } catch (_) {/* the amount can still be typed */} finally {
      if (mounted && week == w) setState(() => loading = false);
    }
  }

  void _save() {
    final cents = parseTl(amount.text);
    if (cents == null || cents <= 0 || cents > 10000000) return setState(() => error = 'Tutarı girin (ör. 1.250,00).');
    if (method == null) return setState(() => error = 'Nakit mi, IBAN mı seçin.');
    Navigator.pop(context, <String, dynamic>{'weekStart': week, 'paidOn': day, 'method': method, 'kind': kind,
      'amountCents': cents, if (paid != null) 'expectedPaidCents': paid});
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final thisWeek = WorkFormat.mondayOf(widget.today);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Parayı aldım', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        SegmentedButton<String>(showSelectedIcon: false, segments: const [
          ButtonSegment(value: 'Ödeme', label: Text('Maaş')), ButtonSegment(value: 'Avans', label: Text('Avans')),
        ], selected: {kind}, onSelectionChanged: (s) => setState(() => kind = s.first)),
        const SizedBox(height: 8),
        Row(children: [
          IconButton(tooltip: 'Önceki hafta', onPressed: () => _week(WorkFormat.addDays(week, -7)), icon: const Icon(Icons.chevron_left)),
          Expanded(child: Column(children: [
            Text('${WorkFormat.day(week)} – ${WorkFormat.day(WorkFormat.addDays(week, 6))}', textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(loading ? 'Kalan hesaplanıyor…' : remaining == null ? 'Kalan bilinmiyor' : 'Kalan ${money(remaining!)}',
                key: const ValueKey('received-left'), style: TextStyle(color: nc.muted, fontSize: 13)),
          ])),
          IconButton(tooltip: 'Sonraki hafta', onPressed: week.compareTo(thisWeek) >= 0 ? null : () => _week(WorkFormat.addDays(week, 7)),
              icon: const Icon(Icons.chevron_right)),
        ]),
        const SizedBox(height: 8),
        TextField(key: const ValueKey('received-amount'), controller: amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Aldığım tutar', suffixText: '₺')),
        const SizedBox(height: 10),
        SegmentedButton<String>(key: const ValueKey('received-method'), emptySelectionAllowed: true, showSelectedIcon: false, segments: const [
          ButtonSegment(value: 'Nakit', icon: Icon(Icons.payments_outlined), label: Text('Nakit')),
          ButtonSegment(value: 'Havale/EFT', icon: Icon(Icons.account_balance_outlined), label: Text('IBAN / Havale')),
        ], selected: {?method}, onSelectionChanged: (s) => setState(() => method = s.firstOrNull)),
        const SizedBox(height: 10),
        _DayButton(day: day, today: widget.today, onPick: (d) => setState(() => day = d)),
        const SizedBox(height: 10),
        if (error != null) Padding(padding: const EdgeInsets.only(bottom: 8),
            child: Text(error!, style: TextStyle(color: nc.danger, fontWeight: FontWeight.w600))),
        FilledButton(key: const ValueKey('received-save'), onPressed: _save, child: const Text('Aldım')),
        Padding(padding: const EdgeInsets.only(top: 8), child: Text('Kendiliğinden onaylanır. Yönetici de bildirim alır.',
            textAlign: TextAlign.center, style: TextStyle(color: nc.muted, fontSize: 12.5))),
      ])));
  }
}
