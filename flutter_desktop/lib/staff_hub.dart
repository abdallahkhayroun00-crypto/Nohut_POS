/// Personel section (owner 2026-12-22: "all settings and data for personnel,
/// include photo, Mesai, Vardiya, settings; full access, edit the old ones").
///
/// One place for the team. Nothing is calculated here: Vardiya and Mesai go
/// through workforce.dart / work_import.dart, wages through payroll.dart, so
/// the phones and Finans show the same numbers. Every correction of an old
/// record asks for a reason and keeps the previous value.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nohut_core/photo_crop.dart';
import 'package:nohut_core/work_stats.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'operations.dart' show saveEmployee;
import 'operations_ui.dart' show EditState, askFields, editStaffPerson;
import 'order_reporting.dart' show istanbulStamp;
import 'overview_panel.dart' show WeekRoster;
import 'payroll.dart';
import 'payroll_panel.dart';
import 'pos_logic.dart';
import 'shifts.dart' show shiftsOf;
import 'staff_profiles.dart';
import 'staff_slip.dart';
import 'staff_stats.dart';
import 'work_import.dart';
import 'workforce.dart';

const _actor = 'Yönetici (Windows POS)';
const _dayNames = ['Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi', 'Pazar'];
const _monthNames = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz',
  'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];

String _hm(int minutes) => minutes == 0 ? '—'
    : '${minutes ~/ 60} sa${minutes % 60 == 0 ? '' : ' ${minutes % 60} dk'}';
String _date(String day) => day.length < 10 ? day : '${day.substring(8, 10)}.${day.substring(5, 7)}.${day.substring(0, 4)}';
String _weekLabel(String monday) {
  final a = DateTime.parse(monday), b = DateTime.parse(addDays(monday, 6));
  return a.month == b.month ? '${a.day} – ${b.day} ${_monthNames[b.month - 1]} ${b.year}'
      : '${a.day} ${_monthNames[a.month - 1]} – ${b.day} ${_monthNames[b.month - 1]} ${b.year}';
}

/// "9", "930", "9:30" and "09.30" are all 09:30-style times; else null.
String? readTime(String text) {
  final m = RegExp(r'^(\d{1,2})(?:[:.]?(\d{2}))?$').firstMatch(text.trim());
  if (m == null) return null;
  final h = int.parse(m[1]!), min = int.parse(m[2] ?? '0');
  return h > 23 || min > 59 ? null : '${'$h'.padLeft(2, '0')}:${'$min'.padLeft(2, '0')}';
}

int? _cents(String text) {
  final t = text.trim();
  if (t.isEmpty) return 0;
  final v = double.tryParse(t.contains(',') ? t.replaceAll('.', '').replaceAll(',', '.') : t);
  return v == null || !v.isFinite || v < 0 || v > 1000000 ? null : (v * 100).round();
}

/// Saves a person's details in the cloud; null when the POS is not linked.
typedef SaveStaffProfile = Future<Map<String, dynamic>> Function(
    int employeeId, Map<String, Object?> profile, String? expected);

class StaffHub extends StatefulWidget {
  const StaffHub({super.key, required this.state, required this.edit, required this.read,
    this.accounts, this.connection, this.saveProfile, this.printSlip, this.initialTab = 'Ekip', this.now});
  final Json state;
  final EditState edit;
  /// Current state (dialogs stay open across edits).
  final Json Function() read;
  /// Sign-in accounts: everyone (null) or one person.
  final Widget Function(int? employeeId)? accounts;
  final Widget? connection;
  final SaveStaffProfile? saveProfile;
  /// Sends a slip to the receipt printer; throws when it cannot.
  final Future<void> Function(String text)? printSlip;
  final String initialTab;
  final DateTime? now;

  @override
  State<StaffHub> createState() => _StaffHubState();
}

class _StaffHubState extends State<StaffHub> {
  late String tab = widget.initialTab;
  String personTab = 'Mesai & Vardiya';
  int? person;
  late String week = weekStartOf(_today);
  int _seq = 0;

  DateTime get _now => (widget.now ?? DateTime.now()).toUtc();
  String get _today => istanbulDayOfInstant(_now);
  String _requestId() => 'pos-${_now.microsecondsSinceEpoch}-${_seq++}';

  int? _manager(Json state) {
    try { return windowsManagerId(state); } on FormatException { return null; }
  }

  /// Tries [change] on a copy first, so the form can show what is wrong;
  /// then saves it. Null when it was saved.
  String? _apply(void Function(Json state) change) {
    try {
      change(copyJson(widget.read()));
    } on FormatException catch (e) {
      return e.message;
    } on WorkforceConflict catch (e) {
      return e.message;
    } on PayrollConflict catch (e) {
      return e.message;
    }
    return widget.edit(change) ? null : 'Kaydedilemedi. Tekrar deneyin.';
  }

  void _toast(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  void _slips([int? id]) => showDialog<void>(context: context, builder: (_) => StaffSlipDialog(
    read: widget.read, edit: widget.edit, print: widget.printSlip!, person: id, week: id == null ? null : week, now: widget.now));

  // ------------------------------------------------------------ forms
  Future<void> _form(String title, String subtitle, List<Widget> Function(StateSetter set) fields,
      String? Function() save, {String action = 'Kaydet', Widget Function(BuildContext ctx)? extra}) async {
    String? error;
    await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: Text(title),
      content: SizedBox(width: 420, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (subtitle.isNotEmpty) Text(subtitle, style: Ledger.small),
          const SizedBox(height: 10),
          ...fields(set),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!,
            key: const ValueKey('staff-form-error'),
            style: const TextStyle(color: Ledger.debit, fontWeight: FontWeight.w700))),
        ]))),
      actions: [
        if (extra != null) extra(ctx),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('staff-form-save'), onPressed: () {
          final e = save();
          if (e == null) { Navigator.pop(ctx); } else { set(() => error = e); }
        }, child: Text(action)),
      ],
    )));
  }

  Widget _text(String key, String label, TextEditingController c, {String? hint, ValueChanged<String>? onChanged}) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextField(key: ValueKey(key), controller: c, onChanged: onChanged,
      decoration: InputDecoration(labelText: label, helperText: hint, helperMaxLines: 2)));

  Widget _day(String label, String value, ValueChanged<String> onPick, StateSetter set) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: OutlinedButton.icon(
      style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft),
      icon: const Icon(Icons.calendar_today_outlined, size: 17),
      label: Text('$label: ${_date(value)} · ${_dayNames[DateTime.parse(value).weekday - 1]}'),
      onPressed: () async {
        final d = await showDatePicker(context: context, initialDate: DateTime.parse(value),
          firstDate: DateTime(2020), lastDate: DateTime.parse(addDays(_today, 400)));
        if (d != null) set(() => onPick(dayOf(d)));
      }));

  Future<void> _planForm(Json e, String day, [Json? plan]) async {
    var date = plan == null ? day : '${plan['date']}', off = plan?['dayOff'] == true, repeat = 0;
    String? overlap;
    final start = TextEditingController(text: plan == null || off ? '10:00' : '${plan['start']}');
    final end = TextEditingController(text: plan == null || off ? '18:00' : '${plan['end']}');
    final note = TextEditingController(text: '${plan?['note'] ?? ''}');
    Json payload(String action) => {'requestId': _requestId(), 'action': action, 'employeeId': e['id'],
      if (plan != null) ...{'id': plan['id'], 'expectedUpdatedAt': plan['updatedAt']},
      if (action == 'plan_save') ...{'date': date, 'dayOff': off, 'start': readTime(start.text) ?? '',
        'end': readTime(end.text) ?? '', 'note': note.text, 'repeatWeeks': repeat,
        if (overlap != null) 'confirmOverlap': true}};
    String? run(Json p) => _apply((s) => changePlan(s, p, actorId: _manager(s), actorName: _actor, manager: true, now: widget.now));
    await _form(plan == null ? '${e['name']} · Vardiya Ekle' : '${e['name']} · Vardiyayı Düzenle',
      'Vardiya plandır; maaş yalnız Mesai’den hesaplanır.', (set) => [
        _day('Gün', date, (d) => date = d, set),
        SwitchListTile(key: const ValueKey('plan-off'), contentPadding: EdgeInsets.zero, value: off,
          title: const Text('İzinli'), onChanged: (v) => set(() => off = v)),
        if (!off) Row(children: [
          Expanded(child: _text('plan-start', 'Başlangıç', start)), const SizedBox(width: 12),
          Expanded(child: _text('plan-end', 'Bitiş', end)),
        ]),
        _text('plan-note', 'Not (isteğe bağlı)', note),
        if (plan == null) DropdownButtonFormField<int>(initialValue: repeat,
          decoration: const InputDecoration(labelText: 'Tekrar'),
          items: [for (var i = 0; i <= 8; i++) DropdownMenuItem(value: i,
            child: Text(i == 0 ? 'Yalnız bu hafta' : 'Sonraki $i hafta da aynı'))],
          onChanged: (v) => repeat = v ?? 0),
      ], () {
        try {
          return run(payload('plan_save'));
        } on OverlapWarning catch (w) {
          overlap = w.message;
          return '${w.message}. Yine de kaydetmek için tekrar “Kaydet” deyin.';
        }
      }, extra: plan == null ? null : (ctx) => TextButton(
        key: const ValueKey('plan-cancel'),
        style: TextButton.styleFrom(foregroundColor: Ledger.debit),
        onPressed: () {
          final error = run(payload('plan_cancel'));
          Navigator.pop(ctx);
          if (error != null) _toast(error);
        }, child: const Text('Vardiyayı Sil')));
  }

  void _copyWeek(Json e) {
    final before = shiftPlansOf(widget.read()).length;
    final p = {'requestId': _requestId(), 'action': 'plan_copy_week', 'employeeId': e['id'],
      'fromWeekStart': addDays(week, -7), 'toWeekStart': week};
    final error = _apply((s) => changePlan(s, p, actorId: _manager(s), actorName: _actor, manager: true, now: widget.now));
    final n = shiftPlansOf(widget.read()).length - before;
    _toast(error ?? (n == 0 ? 'Geçen haftada kopyalanacak vardiya yok.' : '$n vardiya kopyalandı.'));
  }

  Future<void> _workForm(Json e, String day, [Json? work]) async {
    var date = work == null ? day : istanbulDayOfInstant(DateTime.parse('${work['start']}'));
    final start = TextEditingController(text: work == null ? '' : hmOf(DateTime.parse('${work['start']}')));
    final end = TextEditingController(text: work?['end'] == null ? '' : hmOf(DateTime.parse('${work!['end']}')));
    final note = TextEditingController();
    final history = asMaps(work?['corrections']);
    String moment(Object? v) => v == null ? 'açık' : hmOf(DateTime.parse('$v'));
    String? save() {
      final a = readTime(start.text), b = end.text.trim().isEmpty ? '' : readTime(end.text);
      if (a == null || b == null) return 'Saati 09:30 gibi yazın.';
      if (work == null) {
        final p = {'requestId': _requestId(), 'action': 'work_save', 'date': date, 'start': a,
          if (b.isNotEmpty) 'end': b, 'note': note.text};
        return _apply((s) => changeWork(s, p, actorId: e['id'] as int, actorName: _actor, now: widget.now));
      }
      if (b.isEmpty) return 'Bitiş saatini yazın.';
      return _apply((s) => managerCorrectWork(s, shiftId: '${work['id']}', expectedUpdatedAt: '${work['updatedAt']}',
        date: date, start: a, end: b, reason: note.text, by: _actor, now: widget.now));
    }
    await _form(work == null ? '${e['name']} · Mesai Ekle' : '${e['name']} · Mesaiyi Düzelt',
      work == null ? 'Çalışılan gerçek saat. Bugün için Bitiş boş kalabilir; mesai açık başlar.'
          : 'Eski değer ve neden kayıtta kalır.', (set) => [
        _day('Gün', date, (d) => date = d, set),
        Row(children: [
          Expanded(child: _text('work-start', 'Başlangıç', start)), const SizedBox(width: 12),
          Expanded(child: _text('work-end', 'Bitiş', end)),
        ]),
        _text('work-note', work == null ? 'Not (isteğe bağlı)' : 'Neden (zorunlu)', note),
        if (history.isNotEmpty) ...[
          const Text('DEĞİŞİKLİKLER', style: Ledger.caps),
          for (final h in history.reversed.take(5)) Padding(padding: const EdgeInsets.only(top: 5), child: Text(
            '${istanbulStamp(h['at'])} · ${h['by'] ?? ''}: ${moment((h['before'] as Map?)?['start'])}–${moment((h['before'] as Map?)?['end'])}'
            ' → ${moment((h['after'] as Map?)?['start'])}–${moment((h['after'] as Map?)?['end'])} · ${h['reason'] ?? ''}',
            style: Ledger.small)),
        ],
      ], save, extra: work == null ? null : (ctx) => TextButton(
        key: const ValueKey('work-void'),
        style: TextButton.styleFrom(foregroundColor: Ledger.debit),
        onPressed: () async {
          Navigator.pop(ctx);
          final why = await askFields(context, 'Mesaiyi İptal Et', [('Neden', note.text)],
            validate: (v) => v.first.trim().isEmpty ? 'Neden gerekli' : null);
          if (why == null) return;
          final error = _apply((s) => managerVoidWork(s, shiftId: '${work['id']}',
            expectedUpdatedAt: '${work['updatedAt']}', reason: why.first, by: _actor, now: widget.now));
          if (error != null) _toast(error);
        }, child: const Text('İptal Et')));
  }

  Future<void> _payForm(Json e, Json status) async {
    final open = status['remainingCents'] as int? ?? 0;
    var kind = 'Ödeme', method = 'Nakit', day = _today;
    final cash = TextEditingController(text: open > 0 ? (open / 100).toStringAsFixed(2).replaceAll('.', ',') : '');
    final bank = TextEditingController();
    final note = TextEditingController();
    final id = _requestId();
    await _form('${e['name']} · Ödeme Yaz', '${_weekLabel(week)} · Kalan ${open > 0 ? formatTry(open) : '—'}\n'
      'Dışarıda yapılan ödemeyi kaydeder; para göndermez.', (set) => [
        Row(children: [
          Expanded(child: DropdownButtonFormField<String>(initialValue: kind,
            decoration: const InputDecoration(labelText: 'Tür'),
            items: [for (final k in payrollKinds) DropdownMenuItem(value: k, child: Text(k))],
            onChanged: (v) => kind = v ?? kind)),
          const SizedBox(width: 12),
          Expanded(child: DropdownButtonFormField<String>(key: const ValueKey('pay-method'), initialValue: method,
            decoration: const InputDecoration(labelText: 'Yöntem'),
            items: [for (final k in payrollMethods) DropdownMenuItem(value: k, child: Text(k))],
            onChanged: (v) => set(() {
              final typed = cash.text.trim().isEmpty ? bank.text : cash.text;
              method = v ?? method;
              cash.text = method == 'Havale/EFT' ? '' : typed;
              bank.text = method == 'Havale/EFT' ? typed : '';
            }))),
        ]),
        const SizedBox(height: 10),
        if (method != 'Havale/EFT') _text('pay-cash', 'Nakit (₺)', cash),
        if (method != 'Nakit') _text('pay-bank', 'Havale / EFT (₺)', bank),
        _day('Ödeme günü', day, (d) => day = d, set),
        _text('pay-note', 'Not (isteğe bağlı)', note),
      ], () {
        final c = _cents(cash.text), b = _cents(bank.text);
        if (c == null || b == null) return 'Tutar geçersiz.';
        return _apply((s) => recordPayrollPayment(s, {'requestId': id, 'employeeId': e['id'], 'weekStart': week,
          'kind': kind, 'method': method, 'cashCents': c, 'bankCents': b, 'paidOn': day, 'note': note.text},
          by: _actor, now: widget.now));
      });
  }

  Future<void> _reverse(Json payment) async {
    final why = await askFields(context, 'Ödemeyi Geri Al · ${formatTry(payment['amountCents'] as int)}', [('Neden', '')],
      validate: (v) => v.first.trim().isEmpty ? 'Neden gerekli' : null);
    if (why == null) return;
    final error = _apply((s) => reversePayrollPayment(s, {'id': payment['id'], 'reason': why.first}, by: _actor, now: widget.now));
    if (error != null) _toast(error);
  }

  Future<void> _rateForm(Json e) async {
    var type = payTypes.contains(e['payType']) ? '${e['payType']}' : 'Saatlik', from = _today;
    final rate = TextEditingController(text: e['payRateCents'] is int
        ? ((e['payRateCents'] as int) / 100).toStringAsFixed(2).replaceAll('.', ',') : '');
    await _form('${e['name']} · Ücret', 'Seçilen günden itibaren geçerlidir; önceki günler eski ücretle kalır.', (set) => [
      DropdownButtonFormField<String>(initialValue: type, decoration: const InputDecoration(labelText: 'Ücret türü'),
        items: [for (final t in payTypes) DropdownMenuItem(value: t, child: Text(t))], onChanged: (v) => type = v ?? type),
      const SizedBox(height: 10),
      _text('rate-amount', 'Ücret (₺ / saat veya hafta)', rate),
      _day('Geçerlilik', from, (d) => from = d, set),
    ], () {
      final c = _cents(rate.text);
      if (c == null) return 'Ücret geçersiz.';
      return _apply((s) => setEmployeeRate(s, employeeId: e['id'] as int, payType: type, rateCents: c,
        effectiveFrom: from, by: _actor, now: widget.now));
    });
  }

  Future<void> _add() async {
    final before = {for (final e in asMaps(widget.read()['employees'])) e['id']};
    await editStaffPerson(context, widget.edit);
    final fresh = asMaps(widget.read()['employees']).where((e) => !before.contains(e['id'])).firstOrNull;
    if (fresh != null && mounted) {
      setState(() { tab = 'Ekip'; person = fresh['id'] as int; personTab = 'Hesap & Ayarlar'; });
    }
  }

  Future<void> _profileForm(Json e) async {
    final id = e['id'] as int, now = staffProfiles.value[id] ?? const <String, dynamic>{};
    final saved = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => StaffProfileForm(
      name: '${e['name'] ?? ''}', profile: now,
      save: (p) => widget.saveProfile!(id, p, now['updatedAt'] as String?)));
    if (saved == null) return;
    staffProfiles.value = {...staffProfiles.value, id: saved};
    _toast('${e['name']} bilgileri kaydedildi.');
  }

  // ------------------------------------------------------------ data
  List<Json> _weekOf(List<Json> rows, String Function(Json) day) => [for (final r in rows)
    if (day(r).compareTo(week) >= 0 && day(r).compareTo(addDays(week, 6)) <= 0) r];

  List<Json> _work(int id) => _weekOf([for (final w in shiftsOf(widget.state))
      if (w['employeeId'] == id && w['voided'] != true && DateTime.tryParse('${w['start']}') != null) w],
    (w) => istanbulDayOfInstant(DateTime.parse('${w['start']}')))
      ..sort((a, b) => '${a['start']}'.compareTo('${b['start']}'));

  List<Json> _plans(int id) => _weekOf([for (final p in shiftPlansOf(widget.state))
      if (p['employeeId'] == id && p['cancelled'] != true) p], (p) => '${p['date']}');

  int _minutes(Json w) => w['end'] != null ? workMinutes(w)
      : _now.difference(DateTime.parse('${w['start']}')).inMinutes.clamp(0, 24 * 60);

  Json? _open(int id) => shiftsOf(widget.state).where((w) => w['employeeId'] == id && w['voided'] != true && w['end'] == null).firstOrNull;

  (int, int) _orders(Json e) {
    var n = 0, cents = 0;
    for (final o in asMaps(widget.state['orders'])) {
      if (!const ['Masa', 'Gel-Al'].contains(o['source']) || o['cancelled'] == true || o['demoRemoteStatus'] != null) continue;
      final at = DateTime.tryParse('${o['createdAt']}');
      if (at == null || weekStartOf(istanbulDayOfInstant(at)) != week) continue;
      final id = asMaps(o['batches']).firstOrNull?['staffId'];
      if (id is int ? id != e['id'] : orderOwnerName(o) != e['name']) continue;
      n++;
      cents += orderTotalCents(o);
    }
    return (n, cents);
  }

  // ------------------------------------------------------------ team
  Widget _teamFigures(List<Json> people) {
    final working = people.where((e) => _open(e['id'] as int) != null).toList();
    var worked = 0, planned = 0;
    for (final e in people) {
      worked += _work(e['id'] as int).fold(0, (n, w) => n + _minutes(w));
      planned += _plans(e['id'] as int).fold(0, (n, p) => n + planMinutes(p));
    }
    final pay = payrollWeek(widget.state, week, today: _today);
    int sum(String k) => pay.fold(0, (n, r) => n + (r[k] as int? ?? 0));
    final left = sum('remainingCents');
    return LedgerSheet(child: LedgerFigures(minWidth: 180, [
      LedgerFigure('Şu an çalışan', '${working.length}', color: working.isEmpty ? null : Ledger.credit,
        foot: working.isEmpty ? 'Açık mesai yok' : working.map((e) => '${e['name']}'.split(' ').first).join(', ')),
      LedgerFigure('Ekip mesaisi', _hm(worked), foot: 'Plan: ${_hm(planned)}'),
      LedgerFigure('Haftanın maaşı', formatTry(sum('earnedCents')),
        foot: pay.any((r) => r['earnedCents'] == null) ? 'Ücreti olmayan kişi var' : 'Mesai saatlerinden'),
      LedgerFigure('Kalan ödeme', formatTry(left), color: left > 0 ? Ledger.debit : Ledger.credit,
        foot: 'Ödenen ${formatTry(sum('paidCents'))}'),
    ]));
  }

  Widget _status(Json e) {
    if (e['active'] != true) return const LedgerStatus('Pasif', Ledger.muted);
    final open = _open(e['id'] as int);
    if (open != null) return LedgerStatus('Çalışıyor · ${hmOf(DateTime.parse('${open['start']}'))}', Ledger.credit);
    final today = shiftPlansOf(widget.state).where((p) =>
      p['employeeId'] == e['id'] && p['cancelled'] != true && p['date'] == _today).toList();
    if (today.any((p) => p['dayOff'] == true)) return const LedgerStatus('Bugün izinli', Ledger.amber);
    if (today.isNotEmpty) return LedgerStatus('Bugün ${today.first['start']}–${today.first['end']}', Ledger.kicker);
    return const LedgerStatus('Bugün plan yok', Ledger.muted);
  }

  Widget _card(Json e, bool selected) {
    final id = e['id'] as int, worked = _work(id).fold<int>(0, (n, w) => n + _minutes(w));
    return InkWell(
      key: ValueKey('staff-person-$id'),
      onTap: () => setState(() => person = id),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        decoration: BoxDecoration(color: selected ? Ledger.wash : null, border: Border(
          left: BorderSide(width: 4, color: selected ? NohutBrand.green : Colors.transparent),
          bottom: const BorderSide(color: Ledger.ruleSoft))),
        child: Row(children: [
          Opacity(opacity: e['active'] == true ? 1 : .45, child: nohutAvatar(e, size: 54)),
          const SizedBox(width: 13),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${e['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: Ledger.title(16.5)),
            const SizedBox(height: 3),
            _status(e),
            if (worked > 0) Padding(padding: const EdgeInsets.only(top: 3), child: Text('${_hm(worked)} çalıştı', style: Ledger.small)),
          ])),
        ])));
  }

  // ------------------------------------------------------------ one person
  Widget _person(Json e) {
    final id = e['id'] as int;
    return ValueListenableBuilder(valueListenable: staffProfiles, builder: (context, all, _) {
      final p = all[id] ?? const <String, dynamic>{};
      final phone = '${p['phone'] ?? ''}'.isNotEmpty ? '${p['phone']}' : '${e['phone'] ?? ''}';
      return LedgerSheet(padding: const EdgeInsets.fromLTRB(26, 24, 26, 26), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Tooltip(message: widget.saveProfile == null ? '' : 'Fotoğrafı değiştir', child: InkWell(
              customBorder: const CircleBorder(),
              onTap: widget.saveProfile == null ? null : () => _profileForm(e),
              child: Container(padding: const EdgeInsets.all(3),
                decoration: const BoxDecoration(shape: BoxShape.circle, color: NohutBrand.gold),
                child: nohutAvatar(e, size: 108)))),
            const SizedBox(width: 22),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(['${e['role'] ?? 'Personel'}', if ('${e['jobTitle'] ?? ''}'.isNotEmpty) '${e['jobTitle']}'].join(' · ').toUpperCase(),
                style: Ledger.caps),
              const SizedBox(height: 4),
              Text('${e['name'] ?? ''}', style: Ledger.title(30)),
              const SizedBox(height: 7),
              _status(e),
              const SizedBox(height: 8),
              Wrap(spacing: 18, runSpacing: 4, children: [
                if (phone.isNotEmpty) _copy('Telefon', phone, phone),
                if ('${p['iban'] ?? ''}'.isNotEmpty) _copy('IBAN', staffIbanText(p['iban']), '${p['iban']}'),
              ]),
            ])),
            OutlinedButton.icon(key: ValueKey('staff-edit-$id'), onPressed: () => editStaffPerson(context, widget.edit, e),
              icon: const Icon(Icons.edit_outlined, size: 17), label: const Text('Düzenle')),
          ]),
          const SizedBox(height: 14),
          LedgerTabs(keyPrefix: 'staff-person-tab-', selected: personTab,
            tabs: const ['Mesai & Vardiya', 'Maaş', 'Bilgiler', 'Hesap & Ayarlar'],
            onSelect: (t) => setState(() => personTab = t)),
          const SizedBox(height: 20),
          switch (personTab) {
            'Maaş' => _wages(e),
            'Bilgiler' => _details(e, p),
            'Hesap & Ayarlar' => _settings(e),
            _ => _weekSheet(e),
          },
        ]));
    });
  }

  Widget _copy(String label, String shown, String value) => InkWell(
    key: ValueKey('staff-copy-$label'),
    onTap: () async {
      await Clipboard.setData(ClipboardData(text: value));
      if (mounted) _toast('$label kopyalandı.');
    },
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Text('$label  ', style: Ledger.small),
      Flexible(child: Text(shown, style: Ledger.figure(13.5, weight: FontWeight.w600))),
      const SizedBox(width: 6), const Icon(Icons.copy, size: 14, color: Ledger.kicker),
    ]));

  /// Seven lines: what was planned, what was worked, and both on one track.
  Widget _weekSheet(Json e) {
    final id = e['id'] as int, work = _work(id), plans = _plans(id);
    final worked = work.fold<int>(0, (n, w) => n + _minutes(w)), planned = plans.fold<int>(0, (n, p) => n + planMinutes(p));
    final stats = workStats(employeeWorkEntries(widget.state, e, _now), _today);
    final (orders, sales) = _orders(e);
    final sent = weekStatus(widget.state, id, week), status = '${sent['status']}';
    Widget chip(String key, String text, Color color, VoidCallback? onTap, {bool outlined = false, bool edited = false}) => InkWell(
      key: ValueKey(key), onTap: onTap,
      child: Container(margin: const EdgeInsets.only(right: 6, top: 2, bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: outlined ? null : color, border: Border.all(color: color), borderRadius: BorderRadius.circular(3)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(text, style: Ledger.figure(13, color: outlined ? const Color(0xff7A5B22) : Colors.white)),
          if (edited) const Padding(padding: EdgeInsets.only(left: 5), child: Icon(Icons.history, size: 13, color: Colors.white)),
        ])));
    Widget add(String key, String tip, VoidCallback onTap) => IconButton(key: ValueKey(key), tooltip: tip,
      visualDensity: VisualDensity.compact, constraints: const BoxConstraints(minWidth: 30, minHeight: 30), padding: EdgeInsets.zero,
      icon: const Icon(Icons.add, size: 17, color: Ledger.muted), onPressed: onTap);
    final active = e['active'] == true;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LedgerFigures(minWidth: 150, [
        LedgerFigure('Çalışılan', _hm(worked), foot: 'Plan: ${_hm(planned)}'),
        LedgerFigure('Bu ay', _hm(stats.month.minutes), foot: '${stats.month.days} gün · geçen ay ${_hm(stats.lastMonth.minutes)}'),
        LedgerFigure('Aldığı sipariş', '$orders', foot: 'Masa / Gel-Al · ${formatTry(sales)}'),
        LedgerFigure('Hafta bildirimi', status, foot: sent['submittedAt'] == null ? 'Telefondan henüz gönderilmedi'
            : istanbulStamp(sent['submittedAt']),
          color: status == 'Gönderildi' ? Ledger.credit : status == 'Değişti' ? Ledger.amber : Ledger.muted),
      ]),
      const SizedBox(height: 20),
      LayoutBuilder(builder: (context, box) { final wide = box.maxWidth >= 760; return LedgerTable(columns: [
        LedgerColumn('Gün', width: wide ? 118 : 92),
        const LedgerColumn('Vardiya (plan)', flex: 3),
        const LedgerColumn('Mesai (çalışılan)', flex: 4),
        if (wide) const LedgerColumn('08:00 – 02:00', flex: 4),
        const LedgerColumn('Süre', width: 92, end: true),
      ], rows: [
        for (var i = 0; i < 7; i++) () {
          final day = addDays(week, i);
          final ps = plans.where((p) => p['date'] == day).toList();
          final ws = work.where((w) => istanbulDayOfInstant(DateTime.parse('${w['start']}')) == day).toList();
          return <Widget>[
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ledgerCell(_dayNames[i], strong: day == _today, color: day == _today ? NohutBrand.green : null),
              Text(day == _today ? 'Bugün' : _date(day).substring(0, 5), style: Ledger.small),
            ]),
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (final p in ps) chip('staff-plan-${p['id']}', p['dayOff'] == true ? 'İzinli' : '${p['start']}–${p['end']}',
                NohutBrand.gold, active ? () => _planForm(e, day, p) : null, outlined: true),
              if (active) add('staff-plan-add-$day', 'Vardiya ekle', () => _planForm(e, day)),
            ]),
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (final w in ws) chip('staff-work-${w['id']}',
                '${hmOf(DateTime.parse('${w['start']}'))}–${w['end'] == null ? 'şimdi' : hmOf(DateTime.parse('${w['end']}'))}',
                w['end'] == null ? const Color(0xff2E8B66) : NohutBrand.green, () => _workForm(e, day, w),
                edited: asMaps(w['corrections']).isNotEmpty),
              if (active && day.compareTo(_today) <= 0) add('staff-work-add-$day', 'Mesai ekle', () => _workForm(e, day)),
            ]),
            if (wide) _DayTrack(day: day, plans: ps, work: ws, now: _now),
            ledgerCell(_hm(ws.fold(0, (n, w) => n + _minutes(w))), figure: true),
          ];
        }(),
      ], total: [
        ledgerCell('Toplam', strong: true), ledgerCell(_hm(planned), figure: true, strong: true),
        ledgerCell(_hm(worked), figure: true, strong: true),
        if (wide) ledgerCell(planned == 0 || worked == 0 ? '' : worked >= planned ? 'Plandan ${_hm(worked - planned)} fazla'
            : 'Plandan ${_hm(planned - worked)} az', color: Ledger.muted),
        ledgerCell(_hm(worked), figure: true, strong: true),
      ]); }),
      const SizedBox(height: 14),
      Wrap(spacing: 10, runSpacing: 8, children: [
        if (widget.printSlip != null) OutlinedButton.icon(key: ValueKey('staff-slip-$id'), onPressed: () => _slips(id),
          icon: const Icon(Icons.print_outlined, size: 17), label: const Text('Haftanın Fişi')),
        if (active) OutlinedButton.icon(key: const ValueKey('staff-copy-week'), onPressed: () => _copyWeek(e),
          icon: const Icon(Icons.copy_all_outlined, size: 17), label: const Text('Geçen haftanın vardiyasını kopyala')),
        OutlinedButton.icon(key: ValueKey('work-import-$id'), onPressed: () => showDialog<void>(context: context,
            builder: (_) => WorkImportDialog(state: widget.read(), employee: e, edit: widget.edit)),
          icon: const Icon(Icons.content_paste_go_outlined, size: 17), label: const Text('Mesajdan Mesai Aktar')),
        OutlinedButton.icon(key: ValueKey('work-records-$id'), onPressed: () => showDialog<void>(context: context,
            builder: (_) => WorkRecordsDialog(read: widget.read, employee: e, edit: widget.edit)),
          icon: const Icon(Icons.schedule_outlined, size: 17), label: const Text('Son 120 Gün')),
      ]),
      const SizedBox(height: 14),
      const LedgerNote('Bir saate dokunup düzeltin veya iptal edin; + ile ekleyin. Üstteki oklarla eski haftalara gidin, onlar da düzeltilebilir. '
        'Personel kendi mesaisini telefondan onaysız girer.'),
    ]);
  }

  Widget _wages(Json e) {
    final id = e['id'] as int, now = payrollStatus(widget.state, id, week, today: _today);
    String money(Object? c) => c is int ? formatTry(c) : '—';
    final payments = payrollPaymentsFor(widget.state, id, week)..sort((a, b) => '${b['createdAt']}'.compareTo('${a['createdAt']}'));
    final undone = {for (final p in payments) if (p['reverses'] != null) p['reverses']};
    final rate = payRateOn(e, week);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LedgerFigures(minWidth: 150, [
        LedgerFigure('Kazanılan', money(now['earnedCents']), foot: rate == null ? 'Bu hafta için ücret yok'
            : '${rate.$1} · ${formatTry(rate.$2)}'),
        LedgerFigure('Ödenen', money(now['paidCents']), color: Ledger.credit,
          foot: (now['advanceCents'] as int) > 0 ? 'Avans ${money(now['advanceCents'])}' : null),
        LedgerFigure('Kalan', money(now['remainingCents']),
          color: (now['remainingCents'] as int? ?? 0) > 0 ? Ledger.debit : null,
          foot: 'Ödeme günü ${_date('${now['dueDate']}')}'),
        LedgerFigure('Durum', '${now['financialStatus']}', color: payStatusColor('${now['financialStatus']}'),
          foot: now['overdue'] == true ? 'Gecikti' : _hm(now['minutes'] as int)),
      ]),
      const SizedBox(height: 20),
      LedgerHead(kicker: _weekLabel(week), title: 'Bu haftanın ödemeleri', size: 19, trailing: now['legacy'] == true ? null
        : FilledButton.icon(key: const ValueKey('staff-pay'), onPressed: () => _payForm(e, now),
            icon: const Icon(Icons.add, size: 18), label: const Text('Ödeme Yaz'))),
      if (payments.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 16),
        child: Text('Bu hafta için ödeme yazılmadı.', style: Ledger.small)),
      for (final p in payments) LedgerLine(
        label: '${p['kind']} · ${p['method']}',
        note: [_date('${p['paidOn']}'), if ('${p['note'] ?? ''}'.isNotEmpty) '${p['note']}', '${p['createdBy'] ?? ''}'].join(' · '),
        amount: money(p['amountCents']), amountColor: (p['amountCents'] as int) < 0 ? Ledger.debit : null,
        trailing: p['reverses'] == null && !undone.contains(p['id'])
          ? TextButton(key: ValueKey('staff-pay-undo-${p['id']}'), onPressed: () => _reverse(p), child: const Text('Geri Al'))
          : undone.contains(p['id']) ? const Text('Geri alındı', style: Ledger.small) : null),
      const SizedBox(height: 24),
      const LedgerHead(kicker: 'Geçmiş', title: 'Haftalar', size: 19, subtitle: 'Bir haftaya dokununca üstte açılır ve düzeltilir.'),
      const SizedBox(height: 10),
      LedgerTable(columns: const [
        LedgerColumn('Hafta', flex: 4), LedgerColumn('Saat', flex: 2, end: true), LedgerColumn('Kazanılan', flex: 2, end: true),
        LedgerColumn('Ödenen', flex: 2, end: true), LedgerColumn('Kalan', flex: 2, end: true), LedgerColumn('Durum', flex: 3),
      ], rows: [
        for (var i = 0; i < 10; i++) () {
          final w = addDays(weekStartOf(_today), -7 * i), r = payrollStatus(widget.state, id, w, today: _today);
          final none = r['financialStatus'] == 'Çalışma kaydı yok';
          String cell(String k) => none ? '—' : money(r[k]);
          return <Widget>[
            InkWell(key: ValueKey('staff-week-$w'), onTap: () => setState(() => week = w),
              child: Text(_weekLabel(w), style: TextStyle(fontFamily: NohutBrand.bodyFont, fontSize: 14, color: NohutBrand.green,
                fontWeight: w == week ? FontWeight.w700 : FontWeight.w400,
                decoration: TextDecoration.underline, decorationColor: Ledger.rule))),
            ledgerCell(_hm(r['minutes'] as int), figure: true),
            ledgerCell(cell('earnedCents'), figure: true), ledgerCell(cell('paidCents'), figure: true),
            ledgerCell(cell('remainingCents'), figure: true, color: (r['remainingCents'] as int? ?? 0) > 0 ? Ledger.debit : null),
            LedgerStatus('${r['financialStatus']}', payStatusColor('${r['financialStatus']}')),
          ];
        }(),
      ]),
    ]);
  }

  Widget _details(Json e, Json p) {
    String s(String k) => '${p[k] ?? ''}'.trim();
    final rows = <(String, String, String?)>[
      ('Doğum günü', s('birthDate').isEmpty ? '' : _date(s('birthDate')), null),
      ('Telefon', s('phone'), s('phone')), ('E-posta', s('email'), s('email')),
      ('IBAN', staffIbanText(p['iban']), s('iban')), ('IBAN sahibi', s('ibanName'), s('ibanName')),
      ('Acil durumda aranacak', [s('emergencyName'), s('emergencyPhone')].where((x) => x.isNotEmpty).join(' · '),
        s('emergencyPhone')),
      ('Kullanıcı adı', s('username'), null),
      ('İşe başlama', _date('${e['startDate'] ?? ''}'), null), ('Not', '${e['notes'] ?? ''}', null),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LedgerHead(title: 'Kişisel bilgiler', size: 19,
        subtitle: 'Personel telefonda Ayarlar › Bilgilerim’den yazar; siz buradan düzeltebilirsiniz.',
        trailing: widget.saveProfile == null ? null : FilledButton.icon(key: const ValueKey('staff-profile-edit'),
          onPressed: () => _profileForm(e), icon: const Icon(Icons.edit_outlined, size: 17), label: const Text('Bilgileri Düzenle'))),
      for (final (label, text, copy) in rows) LedgerLine(label: text.trim().isEmpty ? '—' : text, note: label,
        trailing: copy == null || copy.isEmpty ? null : IconButton(key: ValueKey('profile-copy-$label'), tooltip: '$label kopyala',
          icon: const Icon(Icons.copy, size: 17), onPressed: () async {
            await Clipboard.setData(ClipboardData(text: copy));
            if (mounted) _toast('$label kopyalandı.');
          })),
      if (widget.saveProfile == null) const Padding(padding: EdgeInsets.only(top: 14),
        child: LedgerNote('Bu bilgiler buluttadır. Düzenlemek için Bulut & Senkronizasyon bağlantısı gerekir.')),
    ]);
  }

  Widget _settings(Json e) {
    final id = e['id'] as int, active = e['active'] == true, paid = isPayrollEligible(e);
    final history = asMaps(e['payHistory'])..sort((a, b) => '${b['effectiveFrom']}'.compareTo('${a['effectiveFrom']}'));
    final rate = payRateOn(e, _today);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LedgerHead(title: 'Ücret', size: 19, subtitle: rate == null ? 'Ücret belirlenmedi' : 'Bugün geçerli: ${rate.$1} · ${formatTry(rate.$2)}',
        trailing: OutlinedButton.icon(key: const ValueKey('staff-rate'), onPressed: () => _rateForm(e),
          icon: const Icon(Icons.payments_outlined, size: 17), label: const Text('Ücreti Değiştir'))),
      for (final h in history.take(6)) LedgerLine(label: '${h['payType']} · ${formatTry(h['rateCents'] as int)}',
        note: '${h['effectiveFrom'] == '2000-01-01' ? 'Baştan beri' : '${_date('${h['effectiveFrom']}')} tarihinden itibaren'} · ${h['setBy'] ?? ''}'),
      const SizedBox(height: 20),
      const LedgerHead(title: 'Durum', size: 19),
      Material(type: MaterialType.transparency, child: SwitchListTile(key: ValueKey('staff-payroll-$id'), contentPadding: EdgeInsets.zero, value: paid,
        title: const Text('Maaş bordrosuna dahil'), subtitle: const Text('İşletme sahibi gibi maaş almayanlarda kapalı tutun.'),
        onChanged: (v) => widget.edit((s) => setPayrollEligible(s, id, v)))),
      Material(type: MaterialType.transparency, child: SwitchListTile(key: ValueKey('staff-active-$id'), contentPadding: EdgeInsets.zero, value: active,
        title: const Text('Aktif personel'), subtitle: const Text('Kapatınca yeni siparişlerde görünmez; geçmişi ve maaşı kalır.'),
        onChanged: (v) => widget.edit((s) => saveEmployee(s, id, '${e['name']}', '${e['role'] ?? 'Personel'}', v)))),
      if (widget.accounts != null) ...[
        const SizedBox(height: 20),
        const LedgerHead(title: 'Giriş ve telefonlar', size: 19),
        const SizedBox(height: 12),
        KeyedSubtree(key: ValueKey('staff-account-$id'), child: widget.accounts!(id)),
      ],
    ]);
  }

  Widget _team(List<Json> all) {
    final people = [...all.where((e) => e['active'] == true), ...all.where((e) => e['active'] != true)];
    final chosen = people.where((e) => e['id'] == person).firstOrNull ?? people.firstOrNull;
    if (chosen == null) {
      return const LedgerSheet(child: Text('Henüz personel yok. “Personel Ekle” ile başlayın.', style: Ledger.small));
    }
    final list = LedgerSheet(padding: EdgeInsets.zero, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(18, 14, 14, 10), child: Text('EKİP · ${all.where((e) => e['active'] == true).length} KİŞİ', style: Ledger.caps)),
      const LedgerRule(),
      for (final e in people) _card(e, e['id'] == chosen['id']),
    ]));
    final detail = KeyedSubtree(key: ValueKey('staff-detail-${chosen['id']}'), child: _person(chosen));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _teamFigures(all.where((e) => e['active'] == true).toList()),
      const SizedBox(height: 18),
      LayoutBuilder(builder: (context, box) => box.maxWidth >= 940
        ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: box.maxWidth >= 1100 ? 292 : 246, child: list), const SizedBox(width: 18), Expanded(child: detail)])
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [list, const SizedBox(height: 18), detail])),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final all = asMaps(widget.state['employees']), current = weekStartOf(_today);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(padding: EdgeInsets.only(left: 6), child: Text('PERSONEL DEFTERİ', style: Ledger.caps)),
          const SizedBox(height: 2),
          if (tab == 'Ekip' || tab == 'Maaşlar') Row(children: [
            Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: LedgerStepper(
              label: _weekLabel(week), size: 28, labelKey: const ValueKey('staff-week'),
              prevTip: 'Önceki hafta', nextTip: 'Sonraki hafta',
              onPrev: () => setState(() => week = addDays(week, -7)), onNext: () => setState(() => week = addDays(week, 7)),
              onLabel: () async {
                final d = await showDatePicker(context: context, initialDate: DateTime.parse(week),
                  firstDate: DateTime(2020), lastDate: DateTime.parse(addDays(_today, 400)), helpText: 'Haftaya git');
                if (d != null) setState(() => week = weekStartOf(dayOf(d)));
              }))),
            if (week != current) TextButton(key: const ValueKey('staff-this-week'),
              onPressed: () => setState(() => week = current), child: const Text('Bu Hafta')),
          ]) else Padding(padding: const EdgeInsets.only(left: 6, top: 4, bottom: 8), child: Text(tab, style: Ledger.title(28))),
        ])),
        const SizedBox(width: 12),
        if (widget.printSlip != null) ...[
          OutlinedButton.icon(key: const ValueKey('staff-slips'), onPressed: () => _slips(),
            icon: const Icon(Icons.print_outlined, size: 18), label: const Text('Saat ve Maaş Fişi')),
          const SizedBox(width: 10),
        ],
        OutlinedButton.icon(key: const ValueKey('team-work-import'),
          onPressed: () => showDialog<void>(context: context,
            builder: (_) => TeamWorkImportDialog(state: widget.read(), edit: widget.edit)),
          icon: const Icon(Icons.upload_file_outlined, size: 18), label: const Text('Ekip Mesai Aktar (CSV)')),
        const SizedBox(width: 10),
        FilledButton.icon(onPressed: _add,
          icon: const Icon(Icons.person_add_outlined, size: 18), label: const Text('Personel Ekle')),
      ]),
      const SizedBox(height: 8),
      LedgerTabs(keyPrefix: 'staff-tab-', selected: tab, tabs: [
        'Ekip', 'Haftalık Çizelge', 'Maaşlar',
        if (widget.accounts != null) 'Hesaplar & Yetkiler',
        if (widget.connection != null) 'Telefon Bağlantısı',
      ], onSelect: (t) => setState(() => tab = t)),
      const SizedBox(height: 18),
      if (tab == 'Ekip') _team(all),
      if (tab == 'Haftalık Çizelge') ...[
        WeekRoster(state: widget.state, businessDay: _today, now: widget.now, onOpen: (e) => setState(() {
          person = e['id'] as int; personTab = 'Mesai & Vardiya'; tab = 'Ekip'; })),
        const SizedBox(height: 18),
        StaffStatsPanel(state: widget.state, businessDay: _today, now: widget.now),
      ],
      if (tab == 'Maaşlar') PayrollPanel(state: widget.state, edit: widget.edit, week: week, onPay: (id) => setState(() {
        person = id; personTab = 'Maaş'; tab = 'Ekip'; })),
      if (tab == 'Hesaplar & Yetkiler') widget.accounts!(null),
      if (tab == 'Telefon Bağlantısı') widget.connection!,
    ]);
  }
}

/// Plan (gold outline) above work (green) on one 08:00–02:00 line.
class _DayTrack extends StatelessWidget {
  const _DayTrack({required this.day, required this.plans, required this.work, required this.now});
  final String day;
  final List<Json> plans, work;
  final DateTime now;

  @override
  Widget build(BuildContext context) => SizedBox(height: 26, width: double.infinity, child: CustomPaint(painter: _TrackPainter([
    for (final p in plans) if (p['dayOff'] != true) (planWindow(p).$1, planWindow(p).$2, true),
    for (final w in work) (DateTime.parse('${w['start']}'), w['end'] == null ? now : DateTime.parse('${w['end']}'), false),
  ], instantOf(day, '08:00'))));
}

class _TrackPainter extends CustomPainter {
  const _TrackPainter(this.bars, this.from);
  final List<(DateTime, DateTime, bool)> bars;
  final DateTime from;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()..color = Ledger.ruleSoft;
    for (var i = 0; i <= 6; i++) {
      canvas.drawRect(Rect.fromLTWH((size.width - 1) * i / 6, 0, 1, size.height), line);
    }
    double x(DateTime t) => (t.difference(from).inMinutes / (18 * 60)).clamp(0.0, 1.0) * size.width;
    for (final (a, b, plan) in bars) {
      final r = Rect.fromLTRB(x(a), plan ? 3 : 14, x(b) - x(a) < 3 ? x(a) + 3 : x(b), plan ? 11 : 23);
      if (plan) {
        canvas.drawRect(r, Paint()..color = NohutBrand.gold.withValues(alpha: .22));
        canvas.drawRect(r.deflate(.5), Paint()..color = NohutBrand.gold..style = PaintingStyle.stroke);
      } else {
        canvas.drawRect(r, Paint()..color = NohutBrand.green);
      }
    }
  }

  @override
  bool shouldRepaint(_TrackPainter old) => true;
}

/// Bilgilerim for the manager: the same fields as the phone form, plus the
/// face crop. Answers with the saved profile, or null.
class StaffProfileForm extends StatefulWidget {
  const StaffProfileForm({super.key, required this.name, required this.profile, required this.save});
  final String name;
  final Json profile;
  final Future<Map<String, dynamic>> Function(Map<String, Object?> profile) save;
  @override
  State<StaffProfileForm> createState() => _StaffProfileFormState();
}

class _StaffProfileFormState extends State<StaffProfileForm> {
  static const _labels = {'phone': 'Telefon', 'email': 'E-posta', 'iban': 'IBAN', 'ibanName': 'IBAN sahibinin adı',
    'emergencyName': 'Acil durumda aranacak kişi', 'emergencyPhone': 'Acil durum telefonu'};
  late final _text = {for (final k in _labels.keys) k: TextEditingController(
    text: k == 'iban' ? staffIbanText(widget.profile[k]) : '${widget.profile[k] ?? ''}')};
  late String? _birth = widget.profile['birthDate'] as String?;
  late final _crop = photoCrop('${widget.profile['photoUrl'] ?? ''}');
  late final _photo = TextEditingController(text: _crop.url);
  late double _x = _crop.x, _y = _crop.y, _zoom = _crop.zoom;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in _text.values) { c.dispose(); }
    _photo.dispose();
    super.dispose();
  }

  String get _link {
    final url = _photo.text.trim();
    return url.isEmpty || (_zoom <= 1.001 && (_x - .5).abs() < .001 && (_y - .5).abs() < .001) ? url
        : '$url#yuz=${_x.toStringAsFixed(3)},${_y.toStringAsFixed(3)},${_zoom.toStringAsFixed(2)}';
  }

  Future<void> _save() async {
    if (_photo.text.trim().isNotEmpty && Uri.tryParse(_photo.text.trim())?.scheme != 'https') {
      return setState(() => _error = 'Resim linki https:// ile başlamalı.');
    }
    setState(() { _busy = true; _error = null; });
    String? error;
    try {
      final r = await widget.save({'birthDate': _birth, 'photoUrl': _link,
        for (final k in _labels.keys) k: _text[k]!.text.trim()});
      if (r['status'] == 'ok' && r['profile'] is Map) {
        if (mounted) Navigator.pop(context, Map<String, dynamic>.from(r['profile'] as Map));
        return;
      }
      error = switch (r['status']) {
        'invalid_iban' => 'IBAN hatalı. TR ile başlayan 26 haneyi kontrol edin.',
        'changed' => 'Bu kişi bilgilerini az önce telefondan değiştirdi. Kapatıp birkaç dakika sonra yeniden açın.',
        'no_account' => 'Bu kişinin bulut hesabı yok. Önce Hesap & Ayarlar’dan hesap oluşturun.',
        _ => 'Bir bilgi hatalı. Telefonu, e-postayı ve resim linkini kontrol edin.',
      };
    } catch (_) {
      error = 'Sunucuya ulaşılamadı. Tekrar deneyin.';
    }
    if (mounted) setState(() { _busy = false; _error = error; });
  }

  Widget _slider(String key, String label, double value, double min, double max, ValueChanged<double> change) => Row(children: [
    SizedBox(width: 104, child: Text(label, style: Ledger.small)),
    Expanded(child: Slider(key: ValueKey(key), value: value, min: min, max: max, onChanged: (v) => setState(() => change(v)))),
  ]);

  @override
  Widget build(BuildContext context) {
    final url = _photo.text.trim(), https = Uri.tryParse(url)?.scheme == 'https', at = Alignment(_x * 2 - 1, _y * 2 - 1);
    return AlertDialog(
      title: Text('${widget.name} · Bilgiler'),
      content: SizedBox(width: 640, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: 136, height: 136, padding: const EdgeInsets.all(3),
              decoration: const BoxDecoration(shape: BoxShape.circle, color: NohutBrand.gold),
              child: ClipOval(child: Container(color: Ledger.wash, child: https
                ? Transform.scale(scale: _zoom, alignment: at, child: Image.network(url, fit: BoxFit.cover, alignment: at,
                    errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, color: Ledger.muted)))
                : const Icon(Icons.person_outline, size: 54, color: Ledger.muted)))),
            const SizedBox(width: 20),
            Expanded(child: Column(children: [
              TextField(key: const ValueKey('profile-photoUrl'), controller: _photo, onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Resim linki', helperMaxLines: 2,
                  helperText: 'https:// ile başlar. Instagram ve LinkedIn linkleri bir süre sonra bozulabilir.')),
              if (https) ...[
                _slider('crop-zoom', 'Yakınlaştır', _zoom, 1, 8, (v) => _zoom = v),
                _slider('crop-x', 'Sol – Sağ', _x, 0, 1, (v) => _x = v),
                _slider('crop-y', 'Yukarı – Aşağı', _y, 0, 1, (v) => _y = v),
              ],
            ])),
          ]),
          const SizedBox(height: 14),
          OutlinedButton.icon(key: const ValueKey('profile-birth'),
            style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft),
            onPressed: () async {
              final d = await showDatePicker(context: context, firstDate: DateTime(1940), lastDate: DateTime(DateTime.now().year - 13, 12, 31),
                initialDate: DateTime.tryParse(_birth ?? '') ?? DateTime(2000), helpText: 'Doğum günü');
              if (d != null && mounted) setState(() => _birth = dayOf(d));
            },
            icon: const Icon(Icons.cake_outlined, size: 18), label: Text('Doğum günü: ${_birth == null ? 'seçin' : _date(_birth!)}')),
          LayoutBuilder(builder: (context, box) => Wrap(spacing: 16, runSpacing: 10, children: [
            for (final k in _labels.keys) SizedBox(width: (box.maxWidth - 16) / 2, child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: TextField(key: ValueKey('profile-$k'), controller: _text[k], decoration: InputDecoration(labelText: _labels[k])))),
          ])),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 14), child: Text(_error!,
            key: const ValueKey('profile-error'), style: const TextStyle(color: Ledger.debit, fontWeight: FontWeight.w700))),
        ]))),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('profile-save'), onPressed: _busy ? null : _save,
          child: Text(_busy ? 'Kaydediliyor…' : 'Kaydet')),
      ]);
  }
}
