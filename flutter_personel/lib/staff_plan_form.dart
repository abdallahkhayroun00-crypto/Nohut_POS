/// "Vardiya Planla" (owner 2026-12-24): the team plans each other's Vardiya,
/// Yönetici and Personel alike, several days in one go, also for the next weeks. Each day is a
/// command of its own; Nohut POS takes them when it is on and notes who
/// planned them.
library;

import 'dart:async';

import 'cloud_link.dart' hide Json;
import 'pos_api.dart' show Json;
import 'style.dart';
import 'team_week.dart';
import 'tr.dart';
import 'week_look.dart' show ltrText;
import 'work_page.dart' show WorkFormat;

bool canPlanStaff(CloudLink? link) => link?.info?.isOwner == true || (link?.info?.grants.contains('shifts.self') ?? false);

/// The commands for [days] of one week and the [repeat] weeks after it. A day
/// that has a plan already is changed, never planned twice.
List<Json> staffPlanCommands({required int employeeId, required List<String> days, required int repeat,
    required Json? Function(String date) existing, required bool dayOff, String start = '', String end = ''}) {
  final out = <Json>[];
  for (final day in days) {
    Json? run;
    for (var w = 0; w <= repeat; w++) {
      final date = WorkFormat.addDays(day, 7 * w), old = existing(date);
      if (old == null && run != null) {
        run['repeatWeeks'] = (run['repeatWeeks'] as int) + 1;
        continue;
      }
      final c = <String, dynamic>{'action': 'plan_save', 'employeeId': employeeId, 'date': date, 'dayOff': dayOff,
        'start': dayOff ? '' : start, 'end': dayOff ? '' : end, 'confirmOverlap': true,
        if (old == null) 'repeatWeeks': 0 else ...{'id': '${old['id']}', 'expectedUpdatedAt': '${old['updatedAt']}'}};
      out.add(c);
      run = old == null ? c : null;
    }
  }
  return out;
}

/// Two people whose hours of [day] can change places: one plan each, not the
/// same hours, and nobody has started.
bool canSwapShifts(TeamWeek week, TeamPerson a, TeamPerson b, String day) {
  // A shift started yesterday can still overlap today in Türkiye.
  // Do not modify a day where actual work has already taken place.
  final midnight = DateTime.parse('${day}T00:00:00+03:00').toUtc();
  bool worked(TeamPerson p) => p.shifts.any((s) => s.day == day ||
      (s.day.compareTo(day) < 0 &&
          (s.end == null ? day == week.today : s.end!.isAfter(midnight))));
  if (day.compareTo(week.today) < 0 || worked(a) || worked(b)) return false;
  final x = a.plansOn(day), y = b.plansOn(day);
  bool ready(TeamPerson p, List<Json> plans) => plans.length == 1 && plans.single['locked'] != true && plans.single['updatedAt'] != null && int.tryParse(p.id) != null;
  return ready(a, x) && ready(b, y) && (x.single['start'] != y.single['start'] || x.single['end'] != y.single['end']);
}

List<Json> swapShiftCommands(TeamPerson a, TeamPerson b, String day) {
  final x = a.plansOn(day).single, y = b.plansOn(day).single;
  Json give(TeamPerson to, Json own, Json hours) => {'action': 'plan_save', 'employeeId': int.parse(to.id), 'date': day, 'dayOff': false,
    'start': '${hours['start']}', 'end': '${hours['end']}', 'confirmOverlap': true, 'id': '${own['id']}', 'expectedUpdatedAt': '${own['updatedAt']}',
    if (own['note'] case final String note when note.isNotEmpty) 'note': note};
  return [give(a, x, y), give(b, y, x)];
}

/// One tap and it is done, no question first (owner 2026-12-26); "Geri al"
/// puts it back. After a lost connection "Tekrar dene" sends the very same
/// two requests, so nothing is changed twice and no half stays behind.
Future<void> swapShifts(BuildContext context, TeamWeeks weeks, String a, String b, String day, {List<Json>? again}) async {
  final link = weeks.link, monday = WorkFormat.mondayOf(day), messenger = ScaffoldMessenger.of(context);
  void say(String text, [String? label, VoidCallback? run]) {
    if (!messenger.mounted) return;
    messenger..hideCurrentSnackBar()..showSnackBar(SnackBar(content: Text(text), duration: Duration(seconds: label == null ? 4 : 8), persist: false,
        action: label == null ? null : SnackBarAction(label: tr(label), onPressed: run!)));
  }
  var commands = again;
  try {
    if (commands == null) {
      final week = await loadTeamWeek(link, monday);
      TeamPerson? of(String id) => week.people.where((p) => p.id == id).firstOrNull;
      final x = of(a), y = of(b);
      if (x == null || y == null || !canSwapShifts(week, x, y, day)) {
        await weeks.load(weekStart: monday, quiet: true);
        return say('Bu vardiyalar az önce değişti. Tekrar bakın.');
      }
      commands = swapShiftCommands(x, y, day);
    }
    final ids = <String>[];
    for (final c in commands) {
      final id = link.requestIdFor('staff:staff_plan_save:$c');
      await link.enqueue('staff_plan_save', {...c, 'requestId': id});
      ids.add(id);
    }
    String? refused;
    for (final id in ids) {
      final (state, why) = await link.waitCommand(id, attempts: 1);
      if (state == 'rejected') refused = 'Nohut POS kaydetmedi: ${why ?? 'işlem reddedildi.'}';
    }
    await weeks.load(weekStart: monday, quiet: true);
    if (refused != null) return say(refused);
    say('✓ Vardiyalar yer değiştirdi.', 'Geri al', () { if (context.mounted) unawaited(swapShifts(context, weeks, a, b, day)); });
  } catch (_) {
    say('Bağlantı yok. Tekrar deneyin.', 'Tekrar dene', () { if (context.mounted) unawaited(swapShifts(context, weeks, a, b, day, again: commands)); });
  }
}

Future<void> planStaff(BuildContext context, TeamWeeks weeks, TeamWeek week, TeamPerson person, {String? day}) async {
  final done = await showModalBottomSheet<String>(context: context, isScrollControlled: true, showDragHandle: true, useSafeArea: true,
      builder: (_) => _StaffPlanSheet(weeks: weeks, week: week, person: person, day: day));
  if (done == null || !context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
}

class _StaffPlanSheet extends StatefulWidget {
  const _StaffPlanSheet({required this.weeks, required this.week, required this.person, this.day});
  final TeamWeeks weeks;
  final TeamWeek week;
  final TeamPerson person;
  final String? day;
  @override
  State<_StaffPlanSheet> createState() => _StaffPlanSheetState();
}

class _StaffPlanSheetState extends State<_StaffPlanSheet> {
  late final open = [for (final d in widget.week.days) if (d.compareTo(widget.week.today) >= 0) d];
  late final picked = {if (widget.day != null && open.contains(widget.day)) widget.day!};
  late final Json? first = widget.day == null ? null : _planOf(widget.person, widget.day!);
  late bool off = first?['dayOff'] == true;
  late TimeOfDay? start = off ? null : WorkFormat.parseHm(first?['start']);
  late TimeOfDay? end = off ? null : WorkFormat.parseHm(first?['end']);
  int repeat = 0;
  bool busy = false;
  String? error;

  static Json? _planOf(TeamPerson p, String day) => p.plans.where((x) => x['date'] == day).firstOrNull;

  /// The hours the team already has, one tap away.
  late final presets = <String>{
    for (final p in widget.week.people) for (final x in p.plans) if (x['dayOff'] != true) '${x['start']}–${x['end']}',
    '10:30–21:30', '10:30–16:30', '16:30–21:30',
  }.take(6).toList();

  Future<void> _time(bool isStart) async {
    final t = await showTimePicker(context: context, initialTime: (isStart ? start : end) ?? const TimeOfDay(hour: 10, minute: 30),
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!));
    if (t != null) setState(() => isStart ? start = t : end = t);
  }

  /// Same content, same request: a second tap never plans twice.
  Future<void> _send(String action, List<Json> commands) async {
    final link = widget.weeks.link;
    String? asked;
    for (final c in commands) {
      asked ??= link.requestIdFor('staff:$action:$c');
      await link.enqueue(action, {...c, 'requestId': link.requestIdFor('staff:$action:$c')});
    }
    if (asked == null) return;
    final (state, why) = await link.waitCommand(asked, attempts: 2);
    if (state == 'rejected') throw FormatException('Nohut POS kaydetmedi: ${why ?? 'işlem reddedildi.'}');
  }

  /// The plans on the picked days, with those of the weeks that repeat.
  Future<Map<String, Json>> _existing() async {
    final link = widget.weeks.link;
    final later = await Future.wait([for (var w = 0; w <= repeat; w++) loadTeamWeek(link, WorkFormat.addDays(widget.week.start, 7 * w))]);
    return {for (final w in later) for (final p in w.people) if (p.id == widget.person.id) for (final x in p.plans.reversed) '${x['date']}': x};
  }

  Future<void> _run(String success, Future<void> Function(Map<String, Json> plans) work) async {
    setState(() { busy = true; error = null; });
    try {
      final plans = await _existing();
      final dates = [for (final d in picked) for (var w = 0; w <= repeat; w++) WorkFormat.addDays(d, 7 * w)];
      if (dates.any((d) => plans[d]?['locked'] == true)) throw const FormatException('Bu hafta kopyalanıyor; Nohut POS açılınca düzenleyin.');
      await work(plans);
      for (var w = 0; w <= repeat; w++) { await widget.weeks.load(weekStart: WorkFormat.addDays(widget.week.start, 7 * w), quiet: true); }
      if (mounted) Navigator.pop(context, success);
    } on FormatException catch (e) {
      if (mounted) setState(() { busy = false; error = e.message; });
    } catch (_) {
      if (mounted) setState(() { busy = false; error = 'Bağlantı yok. Tekrar deneyin.'; });
    }
  }

  void _save() {
    if (picked.isEmpty) return setState(() => error = 'Gün seçin.');
    if (!off && (start == null || end == null)) return setState(() => error = 'Başlangıç ve bitiş saatini seçin.');
    _run('✓ Vardiya kaydedildi.', (plans) => _send('staff_plan_save', staffPlanCommands(
        employeeId: int.parse(widget.person.id), days: picked.toList()..sort(), repeat: repeat, existing: (d) => plans[d],
        dayOff: off, start: off ? '' : WorkFormat.hm(start!), end: off ? '' : WorkFormat.hm(end!))));
  }

  void _delete() => _run('✓ Vardiya silindi.', (plans) => _send('staff_plan_cancel', [
    for (final d in picked) for (var w = 0; w <= repeat; w++) if (plans[WorkFormat.addDays(d, 7 * w)] case final p?)
      {'action': 'plan_cancel', 'employeeId': int.parse(widget.person.id), 'id': '${p['id']}', 'expectedUpdatedAt': '${p['updatedAt']}'}]));

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, theme = Theme.of(context);
    Widget head(String s) => Padding(padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Text(upperTr(s), style: TextStyle(fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: nc.muted)));
    final from = start == null ? null : WorkFormat.hm(start!), to = end == null ? null : WorkFormat.hm(end!);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(child: Column(key: const ValueKey('staff-plan-form'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Vardiya Planla', style: theme.textTheme.headlineSmall),
        Text('${widget.person.name.replaceAll('¦', '|')}¦', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: nc.muted)),
        head('Günler'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final d in open) FilterChip(key: ValueKey('staff-plan-day-$d'), label: Text(WorkFormat.day(d)), selected: picked.contains(d), showCheckmark: false,
              selectedColor: nc.brandPanel, labelStyle: TextStyle(fontWeight: FontWeight.w700, color: picked.contains(d) ? Colors.white : nc.ink),
              onSelected: (v) => setState(() { error = null; v ? picked.add(d) : picked.remove(d); })),
          if (picked.length < open.length) ActionChip(key: const ValueKey('staff-plan-all'), label: const Text('Tüm hafta'), onPressed: () => setState(() { error = null; picked.addAll(open); })),
        ]),
        ColleaguesOn(weeks: widget.weeks, days: picked.isEmpty ? open : (picked.toList()..sort()), others: (p) => p.id != widget.person.id),
        head('Saatler'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final x in presets) ChoiceChip(key: ValueKey('staff-plan-time-$x'), label: Text(ltrText(x)), selected: !off && x == '$from–$to', showCheckmark: false,
              onSelected: (_) => setState(() { error = null; off = false; start = WorkFormat.parseHm(x.split('–')[0]); end = WorkFormat.parseHm(x.split('–')[1]); })),
          ChoiceChip(key: const ValueKey('staff-plan-off'), label: const Text('İzinli'), selected: off, showCheckmark: false, onSelected: (_) => setState(() { error = null; off = !off; })),
        ]),
        if (!off) Padding(padding: const EdgeInsets.only(top: 10), child: Row(children: [
          Expanded(child: OutlinedButton(key: const ValueKey('staff-plan-start'), onPressed: () => _time(true), child: Text(from == null ? 'Başlangıç' : 'Başlangıç $from'))),
          const SizedBox(width: 8),
          Expanded(child: OutlinedButton(key: const ValueKey('staff-plan-end'), onPressed: () => _time(false), child: Text(to == null ? 'Bitiş' : 'Bitiş $to'))),
        ])),
        const SizedBox(height: 16),
        DropdownButtonFormField<int>(key: const ValueKey('staff-plan-repeat'), initialValue: repeat, decoration: const InputDecoration(labelText: 'Tekrarla'),
          items: [for (var i = 0; i <= 8; i++) DropdownMenuItem(value: i, child: Text(i == 0 ? 'Tekrarlama' : '$i hafta daha'))],
          onChanged: (v) => setState(() => repeat = v ?? 0)),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(error!, key: const ValueKey('staff-plan-error'), style: TextStyle(fontWeight: FontWeight.w600, color: theme.colorScheme.error))),
        const SizedBox(height: 14),
        FilledButton(key: const ValueKey('staff-plan-save'), onPressed: busy ? null : _save,
            child: busy ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Kaydet')),
        if (picked.any((d) => _planOf(widget.person, d) != null)) TextButton.icon(key: const ValueKey('staff-plan-delete'), onPressed: busy ? null : _delete,
            style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error), icon: const Icon(Icons.delete_outline, size: 18), label: const Text('Seçili günlerin planını sil')),
      ])));
  }
}
