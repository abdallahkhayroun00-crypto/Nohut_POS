/// Avans ve alacak (owner 2026-12-22): what the shop owes a person (date, how
/// much, what, where) and "Parayı aldım" for salary and advances. The
/// person's "aldım" and the Yönetici's "Ödendi" are two ways to the same
/// record, so one payment is never counted twice. Every row can be corrected,
/// also after "Geri Al" by mistake; the day of the row decides the order.
library;

import 'dart:async';


import 'tr.dart';
import 'cloud_link.dart';
import 'owner_payroll.dart' show parseTl;
import 'pay_slip_page.dart' show PaySlipPage, slipMonths;
import 'offline.dart' show OutItem, heldText;
import 'pos_api.dart' show money, rows;
import 'style.dart';
import 'week_look.dart';
import 'work_page.dart' show WorkFormat;

int _i(Object? v) => v is num ? v.toInt() : 0;

String methodText(Object? m) => m == 'Havale/EFT' ? 'IBAN / Havale' : '${m ?? ''}';

String _plain(int cents) {
  final k = cents % 100;
  return '${cents ~/ 100}${k == 0 ? '' : ',${k.toString().padLeft(2, '0')}'}';
}

String kindText(Object? kind) => kind == 'Ödeme' || kind == null ? 'Maaş' : '$kind';

/// "Aldım" rows that count although Nohut POS has not saved them yet.
bool _waits(Json p) => p['void'] != true && const {'pending', 'processing', 'confirmed'}.contains(p['state']);

/// Payments with the waiting corrections already applied, newest day first.
List<Json> receivedNow(Object? payments, Object? received) {
  final replaced = {for (final p in rows(received)) if (const {'pending', 'processing', 'confirmed'}.contains(p['state'])) p['replaces']};
  return [
    for (final p in rows(received)) if (_waits(p)) {...p, 'waiting': true},
    for (final p in rows(payments)) if (p['requestId'] == null || !replaced.contains(p['requestId'])) p,
  ]..sort((a, b) => '${b['paidOn']}'.compareTo('${a['paidOn']}'));
}

/// Already written: the same kind, day and amount.
Json? sameReceived(List<Json> got, Json v) => got.where((p) => p['kind'] == v['kind'] && p['paidOn'] == v['paidOn'] &&
    _i(p['amountCents']) == _i(v['amountCents'])).firstOrNull;

/// "Aldım" of [week] that the cloud copy of Nohut POS does not hold yet, so
/// its balance does not count it. A correction is already counted there.
int waitingFor(Json? data, String week) => rows(data?['received']).fold(0, (n, p) =>
    p['weekStart'] == week && p['void'] != true && p['replaces'] == null && const {'pending', 'processing', 'confirmed'}.contains(p['state'])
        ? n + _i(p['amountCents']) : n);

/// The part of an advance that still comes off a wage (owner 2026-12-24:
/// "he gave me the whole wage, so why does the advance still show?"). [pay] is
/// the summary of the advance's own week: once that week is over and paid in
/// full the advance is closed. An unknown week keeps it open.
bool advanceClosed(Json p, Map? pay, String today, {int waiting = 0}) {
  final week = '${p['weekStart'] ?? ''}';
  if (p['waiting'] == true || pay == null || week.length != 10 || WorkFormat.addDays(week, 6).compareTo(today) >= 0) return false;
  return _i(pay['earnedCents']) > 0 && pay['remainingCents'] is int && _i(pay['remainingCents']) - waiting <= 0 && _i(pay['overpaidCents']) == 0;
}

/// The summaries that tell which advances are closed, by "person|Monday".
/// A week that cannot be read is left out.
Future<Map<String, Json>> loadAdvanceWeeks(CloudLink link, List<Json> payments, {required bool team}) async {
  final weeks = {for (final p in payments) if (p['kind'] == 'Avans' && '${p['weekStart'] ?? ''}'.length == 10) '${p['weekStart']}'}.toList()
    ..sort((a, b) => b.compareTo(a));
  final out = <String, Json>{};
  await Future.wait([for (final w in weeks.take(8)) () async {
    try {
      if (team) {
        for (final x in rows((await link.read('nohut_payroll_week', {'p_week_start': w}))['rows'])) { out['${x['employeeId']}|$w'] = x; }
      } else {
        final r = await link.read('nohut_workforce_own_week', {'p_week_start': w});
        final pay = r['week'] is Map ? (r['week'] as Map)['pay'] : null;
        if (pay is Map) out['|$w'] = Json.from(pay);
      }
    } catch (_) {/* stays open */}
  }()]);
  return out;
}

String advanceKey(Json p, {required bool team}) => '${team ? p['employeeId'] : ''}|${p['weekStart']}';

/// First day of each page of the card: today, this week, two weeks, a month.
List<(String, String)> moneyPeriods(String today) {
  final monday = WorkFormat.mondayOf(today);
  return [('Bugün', today), ('Bu hafta', monday), ('2 hafta', WorkFormat.addDays(monday, -7)), ('1 ay', WorkFormat.addDays(today, -30))];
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
  Map<String, Json> weeks = const {};
  bool failed = false;
  /// Bugün, Bu hafta, 2 hafta, 1 ay.
  int period = 1;
  late final pages = PageController(initialPage: period);

  @override
  void initState() { super.initState(); _load(); }

  @override
  void dispose() { pages.dispose(); super.dispose(); }

  Future<void> _load() async {
    try {
      final r = await loadMoney(widget.link), team = widget.team;
      final w = await loadAdvanceWeeks(widget.link, receivedNow(r[team ? 'teamPayments' : 'payments'], r[team ? 'teamReceived' : 'received']), team: team);
      if (mounted) setState(() { data = r; weeks = w; failed = false; });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> _open() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => MoneyPage(link: widget.link, team: widget.team)));
    if (mounted) await _load();
  }

  void _go(int i) {
    if (pages.hasClients) pages.animateToPage(i, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, d = data, team = widget.team, today = '${d?['today'] ?? ''}';
    final claims = rows(d?[team ? 'team' : 'claims']), open = [for (final c in claims) if (c['state'] == 'open') c];
    final owed = open.fold<int>(0, (n, c) => n + _i(c['amountCents']));
    final got = receivedNow(d?[team ? 'teamPayments' : 'payments'], d?[team ? 'teamReceived' : 'received']);
    bool closed(Json p) => advanceClosed(p, weeks[advanceKey(p, team: team)], today,
        waiting: [for (final w in got) if (w['waiting'] == true && w['replaces'] == null && w['weekStart'] == p['weekStart'] &&
          (!team || w['employeeId'] == p['employeeId'])) _i(w['amountCents'])].fold(0, (a, b) => a + b));
    final openAdvances = [for (final p in got) if (p['kind'] == 'Avans' && !closed(p)) p];
    final advance = openAdvances.fold<int>(0, (n, p) => n + _i(p['amountCents']));
    Widget cell(String label, int cents, String note, String key) => Expanded(child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: weekSoft, fontSize: 12.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart,
            child: Text(d == null ? '—' : money(cents), key: ValueKey(key),
                style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: cents > 0 ? Colors.white : weekSoft))),
        Text(note, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: weekSoft, fontSize: 12)),
      ]));
    // Owner 2026-12-22: Yönetici reads who, what, where, when and how much here.
    Widget detail(String title, String text, int cents, Key key) => Padding(key: key, padding: const EdgeInsets.only(top: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: nc.muted, fontSize: 12.5)),
        ])),
        const SizedBox(width: 10),
        Text(money(cents), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
      ]));
    final periods = today.length == 10 ? moneyPeriods(today) : const <(String, String)>[];
    return Card(
      key: const ValueKey('home-money'),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Material(color: nc.brandPanel, child: InkWell(onTap: _open, child: Padding(padding: const EdgeInsetsDirectional.fromSTEB(16, 13, 12, 14), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.swap_horiz_rounded, color: weekGold),
              const SizedBox(width: 8),
              const Expanded(child: Text('Avans ve alacak', style: TextStyle(color: weekGold, fontWeight: FontWeight.w800, fontSize: 15.5))),
              const Icon(Icons.chevron_right, color: weekSoft),
            ]),
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              cell(team ? 'Personele borç' : 'Dükkandan alacağım', owed, open.isEmpty ? 'bekleyen yok' : '${open.length} bekliyor', 'money-owed'),
              const SizedBox(width: 12),
              cell('Açık avans', advance, advance == 0 ? 'hepsi kapandı ✓' : 'maaştan düşülecek', 'money-advance'),
            ]),
            if (failed && d == null) const Padding(padding: EdgeInsets.only(top: 6),
                child: Text('Şu an alınamadı. Dokunup tekrar deneyin.', style: TextStyle(color: weekSoft, fontSize: 12.5))),
          ])))),
        if (team && open.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final c in open.take(3)) detail('${c['name']} · ${c['what']}',
              [WorkFormat.day('${c['date']}'), if ('${c['place'] ?? ''}'.isNotEmpty) '${c['place']}',
                c['kind'] == 'avans' ? 'avans istiyor' : 'ödenmedi'].join(' · '),
              _i(c['amountCents']), ValueKey('money-open-${c['id']}')),
          if (open.length > 3) Padding(padding: const EdgeInsets.only(top: 8),
              child: Text('+${open.length - 3} kayıt daha', style: TextStyle(color: nc.muted, fontSize: 12.5))),
        ])),
        if (periods.isNotEmpty) ...[
          if (team && open.isNotEmpty) Divider(height: 1, color: nc.outline),
          // One calm strip and three numbers (owner 2026-12-24: "trop chargé"); the rows are one tap away.
          Container(margin: const EdgeInsets.fromLTRB(14, 12, 14, 0), padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: nc.outline.withValues(alpha: .45), borderRadius: BorderRadius.circular(12)),
            child: Row(children: [for (final (i, p) in periods.indexed) Expanded(child: Material(
              color: i == period ? nc.card : Colors.transparent, borderRadius: BorderRadius.circular(9), clipBehavior: Clip.antiAlias,
              child: InkWell(key: ValueKey('money-period-$i'), onTap: () => _go(i), child: Semantics(selected: i == period, button: true,
                child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
                  child: fitText(p.$1, TextStyle(fontSize: 13, fontWeight: i == period ? FontWeight.w800 : FontWeight.w600,
                      color: i == period ? nc.ink : nc.muted)))))))])),
          SizedBox(height: 74, child: PageView(key: const ValueKey('money-pages'), controller: pages,
            onPageChanged: (i) => setState(() => period = i),
            children: [for (final p in periods) _page(p.$2, today, got, claims)])),
        ],
      ]),
    );
  }

  /// What was received and spent from [from] until today.
  Widget _page(String from, String today, List<Json> got, List<Json> claims) {
    final nc = context.nohut;
    bool inside(Object? day) => '$day'.compareTo(from) >= 0 && '$day'.compareTo(today) <= 0;
    final pay = [for (final p in got) if (inside(p['paidOn'])) p];
    int sum(Iterable<Json> l) => l.fold(0, (n, p) => n + _i(p['amountCents']));
    Widget total(String label, int cents, String key) => Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      fitText(label, TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: nc.muted)),
      const SizedBox(height: 2),
      FittedBox(fit: BoxFit.scaleDown, child: Text(money(cents), key: ValueKey(key),
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: cents == 0 ? nc.muted : nc.ink))),
    ]));
    final line = Container(width: 1, height: 30, margin: const EdgeInsets.symmetric(horizontal: 8), color: nc.outline);
    return InkWell(onTap: _open, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Row(children: [
      // What changed hands, not what was earned (owner 2026-12-24: "why are they different").
      total(widget.team ? 'Ödenen maaş' : 'Alınan maaş', sum(pay.where((p) => p['kind'] != 'Avans')), 'money-sum-pay-$from'), line,
      total('Avans', sum(pay.where((p) => p['kind'] == 'Avans')), 'money-sum-advance-$from'), line,
      total('Dükkan için', sum([for (final c in claims) if (c['kind'] == 'masraf' && c['state'] != 'cancelled' && c['state'] != 'rejected' && inside(c['date'])) c]),
          'money-sum-shop-$from'),
    ])));
  }
}

class MoneyPage extends StatefulWidget {
  const MoneyPage({super.key, required this.link, this.team = false, this.payWeek, this.payPart = false});
  final CloudLink link;
  final bool team;
  /// Opens "Maaşımı aldım" for this week at once; [payPart] = only a part.
  final String? payWeek;
  final bool payPart;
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

  /// What the shop still owes per week, newest week first (owner 2026-12-22);
  /// for the Yönetici of everybody. Null until it is read.
  List<({String week, int cents, bool overdue, String id, String name})>? balance;

  /// The three subjects of the page (owner 2026-12-24: "so random"): one at a time.
  late _Side side = widget.payWeek != null ? _Side.pay : _Side.shop;

  /// Yönetici: one person only.
  String? person;

  @override
  void initState() {
    super.initState();
    _load().then((_) {
      if (mounted && data != null && widget.payWeek != null) _gotPaid('Ödeme', week: widget.payWeek, part: widget.payPart);
    });
  }

  /// This week and the four before it, minus what waits for Nohut POS.
  Future<void> _loadBalance() async {
    final all = team, d = data, monday = WorkFormat.mondayOf(today);
    var read = 0;
    final weeks = await Future.wait([for (var i = 0; i < 5; i++) () async {
      final w = WorkFormat.addDays(monday, -7 * i);
      try {
        final r = await widget.link.read(all ? 'nohut_payroll_week' : 'nohut_workforce_own_week', {'p_week_start': w});
        read++;
        if (all) {
          return [for (final x in rows(r['rows'])) if (x['remainingCents'] is int) (week: w, overdue: x['overdue'] == true, id: '${x['employeeId']}', name: '${x['name'] ?? ''}',
            cents: (x['remainingCents'] as int) - waitingFor({'received': [for (final p in rows(d?['teamReceived'])) if ('${p['employeeId']}' == '${x['employeeId']}') p]}, w))];
        }
        final pay = r['week'] is Map ? (r['week'] as Map)['pay'] : null;
        if (pay is Map && pay['remainingCents'] is int) {
          return [(week: w, cents: (pay['remainingCents'] as int) - waitingFor(d, w), overdue: pay['overdue'] == true, id: '', name: '')];
        }
      } catch (_) {/* this week is left out */}
      return const <({String week, int cents, bool overdue, String id, String name})>[];
    }()]);
    if (mounted && all == team && read > 0) setState(() => balance = [for (final l in weeks) for (final w in l) if (w.cents > 0) w]);
  }

  String get today => '${data?['today'] ?? ''}';

  Future<void> _load() async {
    setState(() { busy = true; error = null; });
    try {
      final r = await loadMoney(widget.link);
      if (mounted) setState(() => data = r);
      if (mounted && (team || r['linked'] == true)) unawaited(_loadBalance());
      if (mounted) unawaited(_loadClosed());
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

  Future<void> _claim() async {
    final v = await _sheet(_ClaimSheet(today: today));
    if (v == null || !mounted) return;
    side = _Side.shop;
    final id = widget.link.requestIdFor('claim:${DateTime.now().microsecondsSinceEpoch}');
    await _run(() async {
      final row = <String, dynamic>{'p_kind': 'masraf', 'p_day': v['day'], 'p_amount': v['amount'], 'p_what': v['what'], 'p_place': v['place']};
      final kept = await widget.link.post(OutItem.claim, 'claim', row, id);
      if (kept != null) return kept.held ? heldText : 'Kaydedildi; Yönetici’ye gönderildi ✓';
      final r = await widget.link.read('nohut_staff_claim_save', {'p_id': id, ...row});
      return switch (r['status']) {
        'ok' => 'Kaydedildi; Yönetici’ye gönderildi ✓',
        'not_linked' => 'Hesabınız bir personel kaydına bağlı değil. Yönetici’ye söyleyin.',
        'too_many' => 'Çok fazla bekleyen kayıt var. Önce eskiler sonuçlansın.',
        _ => 'Kaydedilemedi. Bilgileri kontrol edin.',
      };
    });
  }

  Future<Json?> _sheet(Widget sheet) =>
      showModalBottomSheet<Json>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => sheet);

  bool get canEdit => data?['canEdit'] == true;

  /// Who may correct this row; the database checks the same.
  bool _editable(Json c, bool boss) => canEdit && c['local'] != true && (c['state'] != 'paid' || (c['kind'] != 'avans' && (boss || c['byPerson'] == true)));

  /// Every field of a row, also of one that was taken back or marked paid.
  Future<void> _edit(Json c) async {
    final v = await _sheet(_ClaimSheet(today: today, row: c));
    if (v == null || !mounted) return;
    await _run(() => _change(c, v));
  }

  Future<String?> _change(Json c, Json v) async {
    final r = await widget.link.read('nohut_staff_claim_edit', {'p_id': c['id'], 'p_day': v['day'], 'p_amount': v['amount'],
      'p_what': v['what'], 'p_place': v['place'], if (v['open'] == true) 'p_state': 'open'});
    return switch (r['status']) {
      'ok' => v['open'] == true ? 'Kayıt tekrar bekliyor ✓' : 'Kayıt düzeltildi ✓',
      'already_decided' => 'Bu kaydı Yönetici sonuçlandırdı. Düzeltmek için Yönetici’ye söyleyin.',
      'too_many' => 'Çok fazla bekleyen kayıt var. Önce eskiler sonuçlansın.',
      _ => 'Kayıt bulunamadı.',
    };
  }

  /// "Geri getir": the same row, open again.
  Future<void> _reopen(Json c) => _run(() => _change(c, {'day': c['date'], 'amount': c['amountCents'],
      'what': c['what'], 'place': c['place'], 'open': true}));

  Future<String?> _decide(Json c, String state, String? method) async {
    final r = await widget.link.read('nohut_staff_claim_decide', {'p_id': c['id'], 'p_state': state, 'p_method': method,
      if (state == 'paid' && canEdit) 'p_amount': c['amountCents']});
    return switch (r['status']) {
      'ok' => switch (state) { 'paid' => 'Ödendi olarak kaydedildi ✓', 'cancelled' => 'Kayıt geri alındı. “Geri getir” ile tekrar açabilirsiniz.', _ => 'Reddedildi.' },
      'already_decided' => 'Bu kayıt zaten sonuçlanmış.',
      'changed' => 'Tutar az önce değişti. Yeni tutarı kontrol edip tekrar dokunun.',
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
      return _decide(c, 'paid', method);
    });
  }

  /// "Kısmi aldım" / "Kısmi ödendi" (owner 2026-12-23): a part of one
  /// purchase; the rest stays open.
  Future<void> _part(Json c, {required bool boss}) async {
    final whole = _i(c['amountCents']);
    final v = await _sheet(_PartSheet(boss: boss, cents: whole, title: '${c['what']}'));
    if (v == null || !mounted) return;
    final id = widget.link.requestIdFor('part:${c['id']}:${DateTime.now().microsecondsSinceEpoch}');
    await _run(() async {
      final r = await widget.link.read('nohut_staff_claim_part', {'p_id': c['id'], 'p_part_id': id, 'p_method': v['method'],
        'p_amount': v['cents'], 'p_expected': whole});
      return switch (r['status']) {
        'ok' => '${money(_i(v['cents']))} kaydedildi ✓ Kalan ${money(whole - _i(v['cents']))}',
        'already_decided' => 'Bu kayıt zaten sonuçlanmış.',
        'changed' => 'Tutar az önce değişti. Yeni tutarı kontrol edip tekrar dokunun.',
        _ => 'Kayıt bulunamadı.',
      };
    });
  }

  /// One purchase is one card (owner 2026-12-24): the parts already received
  /// are written on it. A part whose purchase is not in [list] stays a card.
  static List<Json> _purchases(List<Json> list) {
    final ids = {for (final c in list) c['id']};
    return [for (final c in list) if (c['partOf'] == null || !ids.contains(c['partOf'])) c];
  }
  static List<Json> _partsOf(Json c, List<Json> list) => [for (final x in list)
    if (x['partOf'] == c['id'] && (x['state'] == 'paid' || x['state'] == 'open')) x];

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
      return _decide(c, 'paid', method);
    });
  }

  /// "Aldım" for salary or an advance; [old] corrects an earlier one.
  Future<void> _gotPaid(String kind, {Json? old, String? week, bool part = false}) async {
    final v = await _sheet(_ReceivedSheet(link: widget.link, today: today, kind: kind, old: old, week: week, part: part,
        waiting: (w) => waitingFor(data, w)));
    if (v == null || !mounted) return;
    side = v['kind'] == 'Avans' || (v['kind'] == null && kind == 'Avans') ? _Side.advance : _Side.pay;
    final delete = v.remove('delete') == true;
    // Owner 2026-12-23: the same advance was written twice after an old
    // refusal was still on the page.
    if (old == null && sameReceived(receivedNow(data?['payments'], data?['received']), v) != null) {
      final twice = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Bu kayıt zaten var'),
        content: Text('${kindText(v['kind'])} · ${WorkFormat.day('${v['paidOn']}')} · ${money(_i(v['amountCents']))}\nAynı parayı bir kez daha mı aldınız?'),
        actions: [
          TextButton(key: const ValueKey('received-twice-yes'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Evet, bir daha aldım')),
          FilledButton(key: const ValueKey('received-twice-no'), onPressed: () => Navigator.pop(ctx, false), child: const Text('Hayır, vazgeç')),
        ]));
      if (twice != true || !mounted) return;
    }
    if (delete) {
      final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Kayıt silinsin mi?'),
        content: Text('${kindText(old!['kind'])} · ${WorkFormat.day('${old['paidOn']}')} · ${money(_i(old['amountCents']))}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          FilledButton(key: const ValueKey('received-delete-yes'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Sil')),
        ]));
      if (yes != true || !mounted) return;
    }
    final id = widget.link.requestIdFor('received:${DateTime.now().microsecondsSinceEpoch}');
    await _run(() async {
      Object? replaces;
      if (old != null) replaces = old['state'] == null ? old['requestId'] : old['replaces'];
      if (old != null && old['state'] == 'pending') {
        final r = await widget.link.read('nohut_staff_received_cancel', {'p_request_id': old['requestId']});
        // Nohut POS took it in the meantime: correct the saved payment.
        if (r['status'] != 'ok') {
          if (data?['canReplace'] != true) throw const FormatException('Nohut POS bu kaydı az önce aldı. Düzeltmeyi POS’ta Personel › Maaşlar’dan yapın.');
          replaces = old['requestId'];
        }
        if (delete && replaces == null) return 'Kayıt silindi ✓';
      }
      final kept = old == null ? await widget.link.post(OutItem.command, 'pay_received', {...v}, id) : null;
      if (kept?.held == true) return heldText;
      if (kept == null) await widget.link.enqueue('pay_received', {
        if (delete) ...{for (final k in const ['weekStart', 'paidOn', 'method', 'kind', 'amountCents']) k: old![k], 'void': true} else ...v,
        'replaces': ?replaces, 'requestId': id});
      final (state, why) = await widget.link.waitCommand(id, attempts: 5);
      return switch (state) {
        'confirmed' => delete ? 'Kayıt silindi ✓' : 'Kaydedildi ✓ Maaşınıza işlendi.',
        'rejected' => 'Kaydedilmedi: ${why ?? 'işlem reddedildi.'}',
        _ => delete ? 'Alındı. Nohut POS açılınca silinir.' : 'Kaydınız alındı. Nohut POS açılınca maaşınıza işlenir.',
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

  Widget _claimCard(Json c, {required bool boss, List<Json> of = const []}) {
    final nc = context.nohut;
    final open = c['state'] == 'open', id = '${c['id']}', edit = _editable(c, boss) && !busy;
    final advance = c['kind'] == 'avans', place = '${c['place'] ?? ''}';
    final split = _partsOf(c, of), own = _i(c['amountCents']);
    int sum(String state) => split.fold(0, (n, x) => n + (x['state'] == state ? _i(x['amountCents']) : 0));
    final paid = sum('paid') + (c['state'] == 'paid' ? own : 0), left = sum('open') + (open ? own : 0);
    Widget fit(String text) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1));
    const tight = ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 6)));
    final (label, tone) = switch (c['state']) {
      'open' => ('Bekliyor', NohutTone.warning),
      'paid' => ('${c['partOf'] == null ? 'Ödendi' : 'Kısmi ödendi'} · ${methodText(c['method'])}', NohutTone.success),
      'rejected' => ('Reddedildi', NohutTone.danger),
      _ => ('Geri alındı', NohutTone.neutral),
    };
    return Card(key: ValueKey('claim-$id'), clipBehavior: Clip.antiAlias, child: InkWell(
      key: ValueKey('claim-edit-$id'), onTap: edit ? () => _edit(c) : null,
      child: Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          DateSquare('${c['date']}', today: c['date'] == today), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(boss ? '${c['name']}¦' : advance ? 'Avans' : '${c['what']}¦',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
            const SizedBox(height: 2),
            // The person's own words are not translated ("Pazar" is also Sunday).
            Text(boss && advance ? 'Avans istiyor' : '${[if (boss) c['what'], if (place.isNotEmpty) place].join(' · ')}¦',
                style: TextStyle(color: boss ? nc.ink : nc.muted, fontSize: 13.5)),
            if (split.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(
              'Toplam ${money(paid + left)} · Alınan ${money(paid)}', key: ValueKey('claim-parts-$id'),
              style: TextStyle(color: nc.heading, fontSize: 13, fontWeight: FontWeight.w700))),
          ])),
          const SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (split.isNotEmpty && left > 0) Text('Kalan', style: TextStyle(color: nc.muted, fontSize: 12.5)),
            Text(money(split.isEmpty ? own : left > 0 ? left : paid), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
            if (edit) Padding(padding: const EdgeInsets.only(top: 4), child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.edit_outlined, size: 15, color: nc.heading), const SizedBox(width: 4),
              Text('Düzenle', style: TextStyle(color: nc.heading, fontSize: 12.5, fontWeight: FontWeight.w700)),
            ])),
          ]),
        ]),
        const SizedBox(height: 10),
        for (final x in split) _partRow(x, boss),
        if (!open && split.isNotEmpty) _partRow(c, boss)
        else if (!open) Row(children: [
          NohutPill(label, tone: tone), const Spacer(),
          if (edit) TextButton.icon(key: ValueKey('claim-reopen-$id'), onPressed: () => _reopen(c),
              icon: const Icon(Icons.undo, size: 18), label: Text(c['state'] == 'paid' ? 'Ödenmedi yap' : 'Geri getir')),
        ])
        else Row(children: [
          Expanded(child: OutlinedButton(
            style: tight,
            key: ValueKey(boss ? 'claim-reject-$id' : 'claim-cancel-$id'),
            onPressed: busy ? null : () => _run(() => _decide(c, boss ? 'rejected' : 'cancelled', null)),
            child: fit(boss ? 'Reddet' : 'Geri Al'))),
          const SizedBox(width: 8),
          if (!advance && _i(c['amountCents']) > 1) ...[
            Expanded(child: OutlinedButton(
              style: tight,
              key: ValueKey('claim-part-$id'),
              onPressed: busy ? null : () => _part(c, boss: boss),
              child: fit(boss ? 'Kısmi ödendi' : 'Kısmi aldım'))),
            const SizedBox(width: 8),
          ],
          Expanded(child: FilledButton(
            style: tight,
            key: ValueKey(boss ? 'claim-pay-$id' : 'claim-got-$id'),
            onPressed: busy ? null : () => boss ? _pay(c) : _received(c),
            child: fit(boss ? 'Ödendi' : 'Aldım'))),
        ]),
      ]))));
  }

  /// One part of a purchase, inside its card.
  Widget _partRow(Json x, bool boss) {
    final nc = context.nohut, id = '${x['id']}', open = x['state'] == 'open', color = open ? nc.warning : nc.success;
    return Padding(key: ValueKey('claim-part-row-$id'), padding: const EdgeInsets.only(bottom: 8), child: Container(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 2, 4, 2), constraints: const BoxConstraints(minHeight: 44),
      decoration: BoxDecoration(color: color.withValues(alpha: .1), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Icon(open ? Icons.schedule : Icons.check_circle_outline, size: 18, color: color), const SizedBox(width: 8),
        Expanded(child: Text([money(_i(x['amountCents'])), if (open) 'Bekliyor' else if (x['state'] == 'paid') methodText(x['method']) else 'Reddedildi'].join(' · '),
            maxLines: 2, style: TextStyle(color: nc.ink, fontSize: 13.5, fontWeight: FontWeight.w700))),
        if (open) TextButton(key: ValueKey('claim-got-$id'), onPressed: busy ? null : () => boss ? _pay(x) : _received(x), child: Text(boss ? 'Ödendi' : 'Aldım'))
        else if (_editable(x, boss) && !busy) TextButton(key: ValueKey('claim-reopen-$id'), onPressed: () => _reopen(x),
            child: Text(x['state'] == 'paid' ? 'Ödenmedi yap' : 'Geri getir')),
      ])));
  }

  Map<String, Json> _weeks = const {};
  bool _closed(Json p) => advanceClosed(p, _weeks[advanceKey(p, team: team)], today,
      waiting: team ? 0 : waitingFor(data, '${p['weekStart']}'));

  /// Which advances were settled with a wage.
  Future<void> _loadClosed() async {
    final own = team, d = data;
    final w = await loadAdvanceWeeks(widget.link, receivedNow(d?[own ? 'teamPayments' : 'payments'], d?[own ? 'teamReceived' : 'received']), team: own);
    if (mounted && own == team) setState(() => _weeks = w);
  }

  Widget _moneyRow(Json p, {bool boss = false}) {
    final state = p['state'];
    final wait = switch (state) {
      null => null, 'rejected' => 'Kaydedilmedi: ${p['message'] ?? 'işlem reddedildi'}', 'conflict' => 'Kaydedilmedi: ${p['message'] ?? 'yenileyin'}',
      'expired' => 'Süresi doldu, tekrar girin',
      'confirmed' => p['void'] == true ? 'Silindi' : 'Kaydedildi', _ => p['void'] == true ? 'Silinecek · Nohut POS bekleniyor' : 'Nohut POS bekleniyor'};
    final edit = !boss && !busy && canEdit && p['void'] != true && p['requestId'] != null && state != 'processing' && state != 'confirmed';
    return _row(p['requestId'] == null ? null : ValueKey('received-${p['requestId']}'), '${p['paidOn']}',
      [if (boss) '${p['name'] ?? 'Personel'}', kindText(p['kind']), methodText(p['method'])].join(' · '),
      [if ('${p['weekStart'] ?? ''}'.length == 10) '${_weekShort('${p['weekStart']}')} haftası',
        if (p['kind'] == 'Avans' && _closed(p)) 'maaşla kapandı ✓', ?wait].join('\n'), _i(p['amountCents']),
      onTap: edit ? () => _gotPaid('${p['kind'] ?? 'Ödeme'}', old: p) : null);
  }

  /// One finished record: its day, what it was, how much.
  Widget _row(Key? key, String day, String title, String text, int cents, {VoidCallback? onTap, Widget? action, List<Widget> under = const []}) {
    final nc = context.nohut;
    return InkWell(key: key, onTap: onTap, child: Padding(padding: const EdgeInsetsDirectional.fromSTEB(8, 9, 14, 9), child: Column(children: [
      Row(children: [
        if (day.length == 10) DateSquare(day, today: day == today), const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          if (text.isNotEmpty) Text(text, style: TextStyle(color: nc.muted, fontSize: 13)),
        ])),
        const SizedBox(width: 8),
        Text(money(cents), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        ?action,
        if (onTap != null && action == null) Padding(padding: const EdgeInsetsDirectional.only(start: 8), child: Icon(Icons.edit_outlined, size: 17, color: nc.heading)),
      ]),
      for (final u in under) Padding(padding: const EdgeInsetsDirectional.only(start: 58, top: 6), child: u),
    ])));
  }

  /// A purchase that is settled, refused or taken back.
  Widget _claimRow(Json c, {required bool boss, List<Json> of = const []}) {
    final id = '${c['id']}', edit = _editable(c, boss) && !busy, split = _partsOf(c, of), place = '${c['place'] ?? ''}';
    final state = switch (c['state']) { 'paid' => methodText(c['method']), 'rejected' => 'Reddedildi', _ => 'Geri alındı' };
    final own = [if (boss) c['what'], if (place.isNotEmpty) place].join(' · ');
    return _row(ValueKey('claim-$id'), '${c['date']}', c['kind'] == 'avans' && !boss ? 'Avans' : '${boss ? c['name'] : c['what']}¦',
      // The person's own words are not translated.
      '${[if (own.isNotEmpty) own, if (split.isEmpty && state.isNotEmpty) tr(state)].join(' · ')}¦', split.fold(_i(c['amountCents']), (n, x) => n + _i(x['amountCents'])),
      onTap: edit ? () => _edit(c) : null,
      action: !edit || split.isNotEmpty ? null : IconButton(key: ValueKey('claim-reopen-$id'), onPressed: () => _reopen(c),
          tooltip: c['state'] == 'paid' ? 'Ödenmedi yap' : 'Geri getir', icon: const Icon(Icons.undo, size: 20)),
      under: [if (split.isNotEmpty) for (final x in [...split, c]) _partRow(x, boss)]);
  }

  /// Newest month first, each with its sum, the days inside newest first.
  List<Widget> _byMonth(List<Json> list, String field, int Function(Json) cents, Widget Function(Json) row) {
    final months = <String, List<Json>>{};
    for (final x in [...list]..sort((a, b) => '${b[field]}'.compareTo('${a[field]}'))) {
      final day = '${x[field]}';
      months.putIfAbsent(day.length == 10 ? day.substring(0, 7) : '', () => []).add(x);
    }
    return [for (final MapEntry(key: m, value: of) in months.entries) ...[
      _heading(m.isEmpty ? '' : '${tr(slipMonths[int.parse(m.substring(5)) - 1])} ${m.substring(0, 4)}¦', of.fold<int>(0, (n, x) => n + cents(x))),
      _group([for (final x in of) row(x)]),
    ]];
  }

  Widget _heading(String text, [int? cents]) => Padding(padding: const EdgeInsets.fromLTRB(4, 16, 4, 6), child: Row(children: [
    Expanded(child: Text(text, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: context.nohut.heading))),
    if (cents != null) Text(money(cents), style: TextStyle(fontWeight: FontWeight.w700, color: context.nohut.muted)),
  ]));

  Widget _group(List<Widget> of) => Card(clipBehavior: Clip.antiAlias, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    for (final (i, w) in of.indexed) ...[if (i > 0) Divider(height: 1, color: context.nohut.outline), w]]));

  /// "21 – 27 Ara": without the days, so it fits beside the buttons.
  String _weekShort(String week) {
    String day(String d) => WorkFormat.day(d).split(' ').skip(1).join(' ');
    final a = day(week).split(' '), b = day(WorkFormat.addDays(week, 6));
    return a.last == b.split(' ').last ? '${a.first} – $b' : '${a.join(' ')} – $b';
  }

  /// The purchases for the shop on one slip, with PDF (owner 2026-12-24).
  Widget _shopSlip() => OutlinedButton.icon(key: const ValueKey('money-shop-slip'), icon: const Icon(Icons.picture_as_pdf_outlined, size: 19),
    label: const Text('Alışveriş fişi · PDF'), onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PaySlipPage(link: widget.link, team: team, shop: true))));

  /// The weeks that are not paid in full.
  Widget _weeksLeft(List<({String week, int cents, bool overdue, String id, String name})> left) {
    final nc = context.nohut;
    return Card(key: const ValueKey('money-balance'), clipBehavior: Clip.antiAlias, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (i, w) in left.indexed) ...[
        if (i > 0) Divider(height: 1, color: nc.outline),
        Padding(padding: const EdgeInsets.fromLTRB(14, 10, 14, 10), child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (w.name.isNotEmpty) Text('${w.name}¦', style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(_weekShort(w.week), style: w.name.isEmpty ? const TextStyle(fontWeight: FontWeight.w700) : TextStyle(color: nc.muted, fontSize: 13)),
            if (!team) Text(money(w.cents), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
            if (w.overdue) Text('Ödeme günü geçti.', style: TextStyle(color: nc.danger, fontSize: 12.5)),
          ])),
          if (team) Text(money(w.cents), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)) else ...[
            OutlinedButton(key: ValueKey('balance-part-${w.week}'), onPressed: busy ? null : () => _gotPaid('Ödeme', week: w.week, part: true),
                child: const Text('Kısmi aldım')),
            const SizedBox(width: 8),
            FilledButton(key: ValueKey('balance-all-${w.week}'), onPressed: busy ? null : () => _gotPaid('Ödeme', week: w.week),
                child: const Text('Aldım')),
          ],
        ])),
      ]]));
  }

  /// The green panel: the whole sum, and the three subjects to choose from.
  Widget _panel(int? pay, int shop, int waiting, int advance) {
    Widget cell(_Side s, String label, int? cents, String note) {
      final on = s == side;
      return Expanded(child: Semantics(button: true, selected: on, child: Material(color: on ? Colors.white.withValues(alpha: .12) : Colors.transparent,
        borderRadius: BorderRadius.circular(12), clipBehavior: Clip.antiAlias,
        child: InkWell(key: ValueKey('money-tab-${s.name}'), onTap: () => setState(() => side = s), child: Column(children: [
          Padding(padding: const EdgeInsets.fromLTRB(6, 9, 6, 7), child: Column(children: [
            fitText(label, TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: on ? weekGold : weekSoft)),
            const SizedBox(height: 3),
            fitText(cents == null ? '—' : money(cents), TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: (cents ?? 0) > 0 ? Colors.white : weekSoft)),
            const SizedBox(height: 2),
            fitText(note, const TextStyle(fontSize: 12, color: weekSoft)),
          ])),
          Container(height: 3, color: on ? weekGold : Colors.transparent),
        ])))));
    }
    return Container(key: const ValueKey('money-panel'), padding: const EdgeInsets.fromLTRB(10, 14, 10, 10),
      decoration: BoxDecoration(color: context.nohut.brandPanel, borderRadius: BorderRadius.circular(18)),
      child: Column(children: [
        Text(upperTr(tr(team ? 'Personele borç' : 'Toplam alacağım')), style: TextStyle(color: weekGold, fontSize: 13.5, fontWeight: FontWeight.w800, letterSpacing: rtl ? 0 : 1.6)),
        FittedBox(fit: BoxFit.scaleDown, child: Text(pay == null ? '—' : money(pay + shop), key: const ValueKey('money-balance-total'),
            style: const TextStyle(color: Colors.white, fontSize: 36, height: 1.25, fontWeight: FontWeight.w800))),
        const SizedBox(height: 10),
        Row(children: [
          cell(_Side.shop, 'Dükkan için', shop, waiting == 0 ? 'bekleyen yok' : '$waiting bekliyor'), const SizedBox(width: 4),
          cell(_Side.advance, 'Avans', advance, advance == 0 ? 'hepsi kapandı ✓' : 'maaştan düşülecek'), const SizedBox(width: 4),
          cell(_Side.pay, 'Maaş', pay, pay == 0 ? 'hepsi ödendi' : 'kalan'),
        ]),
      ]));
  }

  /// "Dükkan için ödedim", "Avans aldım", "Maaşımı aldım": always one tap away.
  Widget _actions() {
    final nc = context.nohut;
    Widget tile(String key, IconData icon, String text, VoidCallback onTap) => Expanded(child: Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: InkWell(
      key: ValueKey(key), onTap: busy ? null : onTap, child: Padding(padding: const EdgeInsets.fromLTRB(6, 12, 6, 10), child: Column(children: [
        Container(width: 40, height: 40, decoration: BoxDecoration(color: nc.heading.withValues(alpha: .1), shape: BoxShape.circle), child: Icon(icon, size: 21, color: nc.heading)),
        const SizedBox(height: 7),
        SizedBox(height: 36, child: Center(child: Text(text, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5, height: 1.2, fontWeight: FontWeight.w700)))),
      ])))));
    return Row(children: [
      tile('money-expense', Icons.shopping_basket_outlined, 'Dükkan için ödedim', _claim), const SizedBox(width: 8),
      tile('money-got-advance', Icons.payments_outlined, 'Avans aldım', () => _gotPaid('Avans')), const SizedBox(width: 8),
      tile('money-got', Icons.check_circle_outline, 'Maaşımı aldım', () => _gotPaid('Ödeme')),
    ]);
  }

  Widget _empty(String text) => Padding(padding: const EdgeInsets.only(top: 10), child: Card(child: NohutEmpty(icon: Icons.swap_horiz_rounded, message: text)));

  /// Folded away until somebody needs it.
  Widget _folded(String key, String title, List<Widget> of) => Padding(padding: const EdgeInsets.only(top: 14), child: Card(clipBehavior: Clip.antiAlias,
    child: ExpansionTile(key: ValueKey(key), shape: const Border(), title: Text('${tr(title)} (${of.length})¦', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: context.nohut.muted)),
      children: [for (final w in of) ...[Divider(height: 1, color: context.nohut.outline), w]])));

  @override
  Widget build(BuildContext context) {
    final d = data, nc = context.nohut, linked = d?['linked'] == true, ready = d != null && (team || linked);
    final people = <String, String>{};
    if (team) {
      for (final x in [...rows(d?['team']), ...rows(d?['teamPayments']), ...rows(d?['teamReceived'])]) {
        if (x['employeeId'] != null) people.putIfAbsent('${x['employeeId']}', () => '${x['name'] ?? 'Personel'}');
      }
      for (final w in balance ?? const []) { people.putIfAbsent(w.id, () => w.name); }
    }
    final who = people.containsKey(person) ? person : null;
    List<Json> of(Object? list) => [for (final x in rows(list)) if (who == null || '${x['employeeId']}' == who) x];
    final claims = of(d?[team ? 'team' : 'claims']), received = of(d?[team ? 'teamReceived' : 'received']);
    final got = receivedNow(of(d?[team ? 'teamPayments' : 'payments']), received);
    // Refused once, written again since: nothing left to tell.
    final failed = [if (!team) for (final p in received) if ((!_waits(p) || p['void'] == true) && !(p['void'] != true && sameReceived(got, p) != null)) p];
    final advances = [for (final p in got) if (p['kind'] == 'Avans') p], pays = [for (final p in got) if (p['kind'] != 'Avans') p];
    final advanceOpen = [for (final p in advances) if (!_closed(p)) p];
    final left = balance == null ? null : [for (final w in balance!) if (who == null || w.id == who) w];
    final live = [for (final c in claims) if (c['state'] != 'cancelled') c], buys = [for (final c in live) if (c['kind'] == 'masraf') c];
    int sum(Iterable<Json> l) => l.fold(0, (n, x) => n + _i(x['amountCents']));
    bool isOpen(Json c, List<Json> all) => c['state'] == 'open' || _partsOf(c, all).any((x) => x['state'] == 'open');
    final cards = _purchases(buys), waiting = [for (final c in cards) if (isOpen(c, buys)) c]..sort((a, b) => '${b['date']}'.compareTo('${a['date']}'));
    final asked = [for (final c in live) if (c['kind'] == 'avans') c];
    List<Widget> gone(String kind) => [for (final c in claims) if (c['state'] == 'cancelled' && c['kind'] == kind) _claimRow(c, boss: team)];
    List<Widget> lost(bool advance) {
      final l = [for (final p in failed) if ((p['kind'] == 'Avans') == advance) p];
      return [if (l.isNotEmpty) ...[_heading('Kaydedilmeyenler ve silinenler'), _group([for (final p in l) _moneyRow(p)])]];
    }

    List<Widget> body() => switch (side) {
      _Side.shop => [
        if (cards.isEmpty) _empty(team ? 'Bekleyen alacak yok.' : 'Henüz kayıt yok.') else ...[
          const SizedBox(height: 12), _shopSlip(),
        ],
        if (waiting.isNotEmpty) _heading('Bekleyenler', sum([for (final c in buys) if (c['state'] == 'open') c])),
        for (final c in waiting) _claimCard(c, boss: team, of: buys),
        ..._byMonth([for (final c in cards) if (!waiting.contains(c)) c], 'date', (c) => c['state'] != 'paid' ? 0 : _i(c['amountCents']) + sum(_partsOf(c, buys)),
            (c) => _claimRow(c, boss: team, of: buys)),
        if (gone('masraf') case final l when l.isNotEmpty) _folded('money-gone', 'Geri alınanlar', l),
      ],
      _Side.advance => [
        if (advances.isEmpty && asked.isEmpty) _empty('Avans kaydı yok.'),
        if (asked.any((c) => c['state'] == 'open')) _heading('Bekleyenler'),
        for (final c in asked) if (c['state'] == 'open') _claimCard(c, boss: team),
        if (advanceOpen.isNotEmpty) ...[_heading('Maaştan düşülecek', sum(advanceOpen)), _group([for (final p in advanceOpen) _moneyRow(p, boss: team)])],
        ..._byMonth([for (final p in advances) if (_closed(p)) p], 'paidOn', (p) => _i(p['amountCents']), (p) => _moneyRow(p, boss: team)),
        ...lost(true),
        if ([for (final c in asked) if (c['state'] != 'open') _claimRow(c, boss: team), ...gone('avans')] case final l when l.isNotEmpty) _folded('money-asked', 'Eski avans istekleri', l),
      ],
      _Side.pay => [
        if ((left ?? const []).isEmpty && pays.isEmpty) _empty('Kayıtlı maaş ödemesi yok.'),
        if ((left ?? const []).isNotEmpty) ...[_heading(team ? 'Kalan maaşlar' : 'Kalan maaşım', [for (final w in left!) w.cents].fold<int>(0, (a, b) => a + b)), _weeksLeft(left)],
        ..._byMonth(pays, 'paidOn', (p) => _i(p['amountCents']), (p) => _moneyRow(p, boss: team)),
        ...lost(false),
      ],
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Avans ve alacak')),
      body: RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (busy) const LinearProgressIndicator(),
          if (d?['manage'] == true && linked) Padding(padding: const EdgeInsets.only(bottom: 10), child: SegmentedButton<bool>(
            key: const ValueKey('money-side'), showSelectedIcon: false,
            segments: const [ButtonSegment(value: true, label: Text('Ekip')), ButtonSegment(value: false, label: Text('Benim'))],
            selected: {team}, onSelectionChanged: (s) {
              setState(() { team = s.first; _weeks = const {}; balance = null; person = null; });
              unawaited(_loadClosed());
              unawaited(_loadBalance());
            })),
          if (error != null && d == null) Card(child: NohutEmpty(icon: Icons.cloud_off_outlined, message: error!, action: 'Tekrar dene', onAction: _load))
          else if (d != null && !ready) _empty('Hesabınız bir personel kaydına bağlı değil. Yönetici’ye söyleyin.')
          else if (ready) ...[
            if (people.length > 1) Padding(padding: const EdgeInsets.only(bottom: 10), child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
              for (final (id, name) in [(null, 'Herkes'), for (final e in people.entries) (e.key, '${e.value}¦')]) Padding(padding: const EdgeInsetsDirectional.only(end: 8),
                child: ChoiceChip(key: ValueKey('money-person-$id'), showCheckmark: false, label: Text(name), selected: who == id, onSelected: (_) => setState(() => person = id))),
            ]))),
            _panel(left?.fold<int>(0, (n, w) => n + w.cents), sum([for (final c in buys) if (c['state'] == 'open') c]), waiting.length, sum(advanceOpen)),
            if (!team) ...[const SizedBox(height: 10), _actions()],
            ...body(),
            if (team) Padding(padding: const EdgeInsets.only(top: 14), child: Text(
              '“Ödendi” para göndermez, yalnız kaydeder. Avans maaştan düşülür. Dükkan için yapılan harcama Finans’a '
              'kendiliğinden eklenmez; gerekirse Finans › Gider’den girin.',
              style: TextStyle(color: nc.muted, fontSize: 12.5, height: 1.35))),
          ],
        ])))])),
    );
  }
}

enum _Side { shop, advance, pay }

/// Where the shop buys (owner 2026-12-22); "Diğer" opens a text field.
const shopPlaces = ['A101', 'Hakmar', 'Bim', 'Şok', 'Şakarlar', 'Ekmek'];

class _ClaimSheet extends StatefulWidget {
  const _ClaimSheet({required this.today, this.row});
  final String today;
  /// The row to correct; null adds one.
  final Json? row;
  @override
  State<_ClaimSheet> createState() => _ClaimSheetState();
}

class _ClaimSheetState extends State<_ClaimSheet> {
  Json? get row => widget.row;
  late final _was = '${row?['place'] ?? ''}'.trim();
  late final _known = shopPlaces.where((p) => p.toLowerCase() == _was.toLowerCase()).firstOrNull;
  late final amount = TextEditingController(text: row == null ? '' : _plain(_i(row!['amountCents'])));
  late final what = TextEditingController(text: '${row?['what'] ?? ''}');
  late final place = TextEditingController(text: _known == null ? _was : '');
  late String day = '${row?['date'] ?? widget.today}';
  late String? shop = _known ?? (_was.isEmpty ? null : 'Diğer');
  String? error;

  @override
  void dispose() { amount.dispose(); what.dispose(); place.dispose(); super.dispose(); }

  void _save() {
    final cents = parseTl(amount.text), text = what.text.trim(), other = place.text.trim();
    if (cents == null || cents <= 0 || cents > 10000000) return setState(() => error = 'Tutarı girin (ör. 250,50).');
    if (text.isEmpty) return setState(() => error = 'Ne aldığınızı yazın.');
    if (shop == 'Diğer' && other.isEmpty) return setState(() => error = 'Nereden aldığınızı yazın.');
    final state = row?['state'];
    Navigator.pop(context, <String, dynamic>{'day': day, 'amount': cents, 'what': text, 'place': shop == 'Diğer' ? other : shop,
      // A corrected row that was taken back or refused waits again.
      if (state == 'cancelled' || state == 'rejected') 'open': true});
  }

  @override
  Widget build(BuildContext context) {
    final state = row?['state'], again = state == 'cancelled' || state == 'rejected';
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(row == null ? 'Dükkan için ödedim' : 'Kaydı düzelt', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        TextField(key: const ValueKey('claim-amount'), controller: amount, autofocus: row == null,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Tutar', suffixText: '₺')),
        const SizedBox(height: 12),
        _DayPicker(label: 'Hangi gün?', day: day, today: widget.today, onPick: (d) => setState(() => day = d)),
        const SizedBox(height: 12),
        TextField(key: const ValueKey('claim-what'), controller: what, maxLength: 200,
            decoration: const InputDecoration(labelText: 'Ne aldınız?', counterText: '')),
        const SizedBox(height: 12),
        Text('Nereden?', style: TextStyle(color: context.nohut.muted, fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final p in [...shopPlaces, 'Diğer']) ChoiceChip(key: ValueKey('claim-shop-$p'), label: Text(p), selected: shop == p,
              onSelected: (on) => setState(() => shop = on ? p : null)),
        ]),
        if (shop == 'Diğer') Padding(padding: const EdgeInsets.only(top: 10), child: TextField(key: const ValueKey('claim-place'), controller: place,
            maxLength: 120, decoration: const InputDecoration(labelText: 'Yerin adı', counterText: ''))),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 10),
            child: Text(error!, style: TextStyle(color: context.nohut.danger, fontWeight: FontWeight.w600))),
        const SizedBox(height: 14),
        FilledButton(key: const ValueKey('claim-save'), onPressed: _save,
            child: Text(row == null ? 'Gönder' : again ? 'Kaydet ve geri getir' : 'Kaydet')),
      ])));
  }
}

/// Bugün / Dün / Başka gün, always with the chosen date written out.
class _DayPicker extends StatelessWidget {
  const _DayPicker({required this.label, required this.day, required this.today, required this.onPick});
  final String label, day, today;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final yesterday = WorkFormat.addDays(today, -1), other = day != today && day != yesterday;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text.rich(TextSpan(text: '${tr(label)}  ', children: [TextSpan(text: tr(WorkFormat.day(day)),
          style: TextStyle(color: context.nohut.heading, fontWeight: FontWeight.w800))]), key: const ValueKey('day-chosen'),
          style: TextStyle(color: context.nohut.muted, fontSize: 13, fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 4, children: [
        ChoiceChip(key: const ValueKey('day-today'), label: const Text('Bugün'), selected: day == today, onSelected: (_) => onPick(today)),
        ChoiceChip(key: const ValueKey('day-yesterday'), label: const Text('Dün'), selected: day == yesterday, onSelected: (_) => onPick(yesterday)),
        ChoiceChip(key: const ValueKey('day-other'), avatar: other ? null : const Icon(Icons.event, size: 17),
          label: Text(other ? WorkFormat.day(day) : 'Başka gün'), selected: other, onSelected: (_) async {
            final last = WorkFormat.parse(today), first = last.subtract(const Duration(days: 119)), now = WorkFormat.parse(day);
            final d = await showDatePicker(context: context, initialDate: now, firstDate: now.isBefore(first) ? now : first, lastDate: last);
            if (d != null) onPick(WorkFormat.iso(d));
          }),
      ]),
    ]);
  }
}

/// A part of a purchase the restaurant owes: how much, and cash or IBAN.
class _PartSheet extends StatefulWidget {
  const _PartSheet({required this.boss, required this.cents, required this.title});
  final bool boss;
  final int cents;
  final String title;
  @override
  State<_PartSheet> createState() => _PartSheetState();
}

class _PartSheetState extends State<_PartSheet> {
  final amount = TextEditingController();
  String? method, error;
  @override
  void dispose() { amount.dispose(); super.dispose(); }

  void _save() {
    final cents = parseTl(amount.text);
    if (cents == null || cents <= 0) return setState(() => error = 'Tutarı girin (ör. 1.250,00).');
    if (cents >= widget.cents) return setState(() => error = 'Kısmi tutar kalandan (${money(widget.cents)}) az olmalı.');
    if (method == null) return setState(() => error = 'Nakit mi, IBAN mı seçin.');
    Navigator.pop(context, <String, dynamic>{'cents': cents, 'method': method});
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, typed = parseTl(amount.text) ?? 0;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.boss ? 'Kısmi ödendi' : 'Kısmi aldım', style: Theme.of(context).textTheme.titleLarge),
        Text('${widget.title} · ${money(widget.cents)}', style: TextStyle(color: nc.muted)),
        const SizedBox(height: 12),
        TextField(key: const ValueKey('part-amount'), controller: amount, autofocus: true,
            onChanged: (_) => setState(() => error = null),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: widget.boss ? 'Ödenen tutar' : 'Aldığım tutar', suffixText: '₺')),
        if (typed > 0 && typed < widget.cents) Padding(padding: const EdgeInsets.only(top: 6),
            child: Text('Bundan sonra kalan ${money(widget.cents - typed)}', key: const ValueKey('part-after'),
                style: TextStyle(color: nc.heading, fontWeight: FontWeight.w700))),
        const SizedBox(height: 10),
        SegmentedButton<String>(key: const ValueKey('part-method'), emptySelectionAllowed: true, showSelectedIcon: false, segments: const [
          ButtonSegment(value: 'Nakit', icon: Icon(Icons.payments_outlined), label: Text('Nakit')),
          ButtonSegment(value: 'Havale/EFT', icon: Icon(Icons.account_balance_outlined), label: Text('IBAN / Havale')),
        ], selected: {?method}, onSelectionChanged: (s) => setState(() { method = s.firstOrNull; error = null; })),
        const SizedBox(height: 14),
        if (error != null) Padding(padding: const EdgeInsets.only(bottom: 8),
            child: Text(error!, style: TextStyle(color: nc.danger, fontWeight: FontWeight.w600))),
        FilledButton(key: const ValueKey('part-save'), onPressed: _save, child: const Text('Kaydet')),
      ])));
  }
}

class _ReceivedSheet extends StatefulWidget {
  const _ReceivedSheet({required this.link, required this.today, required this.kind, required this.waiting, this.old, this.week, this.part = false});
  final CloudLink link;
  final String today, kind;
  final String? week;
  final bool part;
  final int Function(String week) waiting;
  /// The earlier "aldım" to correct.
  final Json? old;
  @override
  State<_ReceivedSheet> createState() => _ReceivedSheetState();
}

class _ReceivedSheetState extends State<_ReceivedSheet> {
  Json? get old => widget.old;
  late String week = '${old?['weekStart'] ?? widget.week ?? WorkFormat.addDays(WorkFormat.mondayOf(widget.today), -7)}';
  late String day = '${old?['paidOn'] ?? widget.today}';
  late final amount = TextEditingController(text: old == null ? '' : _plain(_i(old!['amountCents'])));
  late String kind = widget.kind;
  late String? method = old?['method'] as String?;
  String? error;
  /// An advance belongs to the week of its day; no week question.
  bool get salary => kind != 'Avans';
  int? remaining, paid;
  bool loading = false;
  late bool part = widget.part;

  @override
  void initState() { super.initState(); amount.addListener(_typed); if (salary) _week(week); }
  void _typed() => setState(() => error = null);

  void _part(bool on) => setState(() {
    part = on;
    error = null;
    amount.text = on || (remaining ?? 0) <= 0 ? '' : _plain(remaining!);
  });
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
        remaining = pay is Map && pay['remainingCents'] is int
            ? (pay['remainingCents'] as int) - (old == null ? widget.waiting(w) : 0) : null;
        paid = pay is Map && pay['paidCents'] is int ? pay['paidCents'] as int : null;
        if (salary && old == null) amount.text = !part && (remaining ?? 0) > 0 ? _plain(remaining!) : '';
      });
    } catch (_) {/* the amount can still be typed */} finally {
      if (mounted && week == w) setState(() => loading = false);
    }
  }

  void _save() {
    final cents = parseTl(amount.text);
    if (cents == null || cents <= 0 || cents > 10000000) return setState(() => error = 'Tutarı girin (ör. 1.250,00).');
    if (salary && old == null && part && (remaining ?? 0) > 0 && cents >= remaining!) {
      return setState(() => error = 'Kısmi tutar kalandan (${money(remaining!)}) az olmalı.');
    }
    if (method == null) return setState(() => error = 'Nakit mi, IBAN mı seçin.');
    Navigator.pop(context, <String, dynamic>{'weekStart': salary ? week : WorkFormat.mondayOf(day), 'paidOn': day, 'method': method,
      'kind': kind, 'amountCents': cents, if (salary && old == null && paid != null) 'expectedPaidCents': paid! + widget.waiting(week)});
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final thisWeek = WorkFormat.mondayOf(widget.today);
    final typed = parseTl(amount.text) ?? 0;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(old != null ? 'Kaydı düzelt' : salary ? 'Maaşımı aldım' : 'Avans aldım', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        SegmentedButton<String>(showSelectedIcon: false, segments: const [
          ButtonSegment(value: 'Ödeme', label: Text('Maaş')), ButtonSegment(value: 'Avans', label: Text('Avans')),
        ], selected: {kind}, onSelectionChanged: (s) { setState(() => kind = s.first); if (salary) _week(week); }),
        const SizedBox(height: 8),
        if (salary) Row(children: [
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
        if (salary && old == null) ...[
          const SizedBox(height: 8),
          SegmentedButton<bool>(key: const ValueKey('received-part'), showSelectedIcon: false, segments: const [
            ButtonSegment(value: false, label: Text('Tamamını aldım')), ButtonSegment(value: true, label: Text('Kısmi aldım')),
          ], selected: {part}, onSelectionChanged: (s) => _part(s.first)),
        ],
        const SizedBox(height: 8),
        TextField(key: const ValueKey('received-amount'), controller: amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Aldığım tutar', suffixText: '₺')),
        if (salary && old == null && typed > 0 && remaining != null && typed <= remaining!) Padding(padding: const EdgeInsets.only(top: 6),
            child: Text('Bundan sonra kalan ${money(remaining! - typed)}', key: const ValueKey('received-after'),
                style: TextStyle(color: nc.heading, fontWeight: FontWeight.w700))),
        const SizedBox(height: 10),
        SegmentedButton<String>(key: const ValueKey('received-method'), emptySelectionAllowed: true, showSelectedIcon: false, segments: const [
          ButtonSegment(value: 'Nakit', icon: Icon(Icons.payments_outlined), label: Text('Nakit')),
          ButtonSegment(value: 'Havale/EFT', icon: Icon(Icons.account_balance_outlined), label: Text('IBAN / Havale')),
        ], selected: {?method}, onSelectionChanged: (s) => setState(() => method = s.firstOrNull)),
        const SizedBox(height: 10),
        _DayPicker(label: 'Hangi gün aldınız?', day: day, today: widget.today, onPick: (d) => setState(() => day = d)),
        const SizedBox(height: 14),
        if (error != null) Padding(padding: const EdgeInsets.only(bottom: 8),
            child: Text(error!, style: TextStyle(color: nc.danger, fontWeight: FontWeight.w600))),
        FilledButton(key: const ValueKey('received-save'), onPressed: _save, child: Text(old == null ? 'Aldım' : 'Kaydet')),
        if (old != null) Padding(padding: const EdgeInsets.only(top: 6), child: TextButton.icon(key: const ValueKey('received-delete'),
            style: TextButton.styleFrom(foregroundColor: nc.danger), onPressed: () => Navigator.pop(context, <String, dynamic>{'delete': true}),
            icon: const Icon(Icons.delete_outline), label: const Text('Kaydı sil'))),
        Padding(padding: const EdgeInsets.only(top: 8), child: Text('Kendiliğinden onaylanır. Yönetici de bildirim alır.',
            textAlign: TextAlign.center, style: TextStyle(color: nc.muted, fontSize: 12.5))),
      ])));
  }
}
