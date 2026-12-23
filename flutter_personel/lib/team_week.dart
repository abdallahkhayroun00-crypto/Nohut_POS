/// The team (owner 2026-12-23): who works now, today, tomorrow and the rest of
/// the week, and everybody's plan and hours. Yönetici sees it on Ana Sayfa,
/// Personel in "Ekip". Colleagues see plans and hours, never pay: the server
/// (`nohut_team_week_view`) sends the rate to a Yönetici only.
library;

import 'dart:async';

import 'cloud_link.dart' hide Json;
import 'pos_api.dart' show Json, money, rows;
import 'profile_pages.dart' show StaffPhoto;
import 'style.dart';
import 'tr.dart';
import 'work_overlay.dart' show overlayWork, planSpan;
import 'work_page.dart' show WorkFormat;

DateTime _wall(Object? iso) => (DateTime.tryParse('$iso') ?? DateTime.utc(1970)).toUtc().add(const Duration(hours: 3));
/// A person's name stays as it is in every language.
String _own(String s) => '${s.replaceAll('¦', '|')}¦';
/// Clock times read from left to right in Arabic too.
String _ltr(String s) => rtl ? '\u2066$s\u2069' : s;

class TeamShift {
  TeamShift(this.start, this.end, this.pause);
  final DateTime start;
  final DateTime? end;
  final int pause;
  bool get open => end == null;
  String get day => WorkFormat.iso(_wall(start.toIso8601String()));
  String get from => _hm(start);
  String? get to => end == null ? null : _hm(end!);
  static String _hm(DateTime t) => _wall(t.toUtc().toIso8601String()).toIso8601String().substring(11, 16);
  int minutes(DateTime now) {
    final m = (end ?? now).difference(start).inMinutes - pause;
    return m < 0 ? 0 : m;
  }
}

class TeamPerson {
  TeamPerson(Json j)
      : id = '${j['id']}', name = '${j['name'] ?? ''}', photo = j['photoUrl'] as String?, me = j['me'] == true,
        plans = rows(j['plans']),
        rateCents = j['payType'] == 'Saatlik' && j['rateCents'] is num ? (j['rateCents'] as num).toInt() : null,
        shifts = [for (final x in rows(j['work'])) if (DateTime.tryParse('${x['start']}') case final a?)
          TeamShift(a.toUtc(), DateTime.tryParse('${x['end']}')?.toUtc(), (x['breakMinutes'] as num?)?.toInt() ?? 0)];
  final String id, name;
  final String? photo;
  final bool me;
  final List<Json> plans;
  final List<TeamShift> shifts;
  final int? rateCents;

  List<Json> plansOn(String day) => [for (final p in plans) if (p['date'] == day && p['dayOff'] != true) p];
  bool offOn(String day) => plans.any((p) => p['date'] == day && p['dayOff'] == true) && plansOn(day).isEmpty;
  List<TeamShift> shiftsOn(String day) => [for (final s in shifts) if (s.day == day) s];
  TeamShift? get openShift => shifts.where((s) => s.open).lastOrNull;
  int workedOn(String day, DateTime now) => shiftsOn(day).fold(0, (n, s) => n + s.minutes(now));
  int plannedOn(String day) => plansOn(day).fold(0, (n, p) => n + _planMinutes(p));

  static int _planMinutes(Json p) {
    final (a, b) = planSpan(p);
    final m = b.difference(a).inMinutes - ((p['breakMinutes'] as num?)?.toInt() ?? 0);
    return m < 0 ? 0 : m;
  }
}

String planText(Json p) => _ltr('${p['start']}–${p['end']}${p['endsNextDay'] == true ? ' (+1)' : ''}');

class TeamWeek {
  TeamWeek(this.start, this.today, this.people);
  final String start, today;
  final List<TeamPerson> people;
  List<String> get days => [for (var i = 0; i < 7; i++) WorkFormat.addDays(start, i)];
  int worked(TeamPerson p, DateTime now) => days.fold(0, (n, d) => n + p.workedOn(d, now));
  int planned(TeamPerson p) => days.fold(0, (n, d) => n + p.plannedOn(d));
}

/// One week, with the plans that still wait for Nohut POS laid over it.
Future<TeamWeek> loadTeamWeek(CloudLink link, [String? weekStart]) async {
  final r = await link.read('nohut_team_week_view', {'p_week_start': weekStart});
  if (r['status'] != 'ok') throw const FormatException('team');
  final start = '${r['weekStart']}', people = rows(r['people']);
  // "Geçen haftayı kopyala" that waits: its plans are those of another week.
  final copies = {for (final p in people) for (final w in rows(p['writes']))
    if (w['state'] != 'confirmed' && w['payload'] is Map && w['payload']['action'] == 'plan_copy_week' && w['payload']['toWeekStart'] == start)
      '${w['payload']['fromWeekStart']}'};
  final old = <Json>[for (final from in copies) ...rows((await link.read('nohut_team_week_view', {'p_week_start': from}))['people'])];
  return TeamWeek(start, '${r['today']}', [
    for (final p in people) TeamPerson({...p, 'plans': overlayWork({'weekStart': start, 'plans': p['plans']}, rows(p['writes']),
        previous: [for (final o in old) if (o['id'] == p['id']) ...rows(o['plans'])])['plans']}),
  ]);
}

/// The weeks read so far, shared by the cards of one screen.
class TeamWeeks extends ChangeNotifier {
  TeamWeeks(this.link) {
    unawaited(load());
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      // Only while a card shows it.
      if (hasListeners) unawaited(load(weekStart: current, quiet: true));
    });
  }
  final CloudLink link;
  late final Timer _tick;
  final _weeks = <String, TeamWeek>{};
  final _busy = <String>{};
  final _failed = <String>{};
  /// Monday of this week, once known.
  String? current, today;
  bool _gone = false;

  TeamWeek? week(String? start) => _weeks[start ?? current];
  bool failed(String? start) => _failed.contains(start ?? current ?? '');

  Future<void> load({String? weekStart, bool quiet = false}) async {
    final key = weekStart ?? current ?? '';
    if (!_busy.add(key)) return;
    if (_failed.remove(key) && !quiet) notifyListeners();
    try {
      // Always the server's own "this week" for the current one: after
      // Sunday midnight that is another Monday.
      final w = await loadTeamWeek(link, weekStart == current ? null : weekStart);
      if (_gone) return;
      if (weekStart == null || weekStart == current) current = w.start;
      today = w.today;
      _weeks[w.start] = w;
    } catch (_) {
      if (_gone) return;
      if (_weeks[key] == null) _failed.add(key);
    } finally {
      _busy.remove(key);
    }
    notifyListeners();
  }

  void want(String start) { if (_weeks[start] == null) unawaited(load(weekStart: start)); }

  @override
  void dispose() { _gone = true; _tick.cancel(); super.dispose(); }
}

/// Owns the [TeamWeeks] of a screen.
class TeamScope extends StatefulWidget {
  const TeamScope({super.key, required this.link, required this.builder});
  final CloudLink link;
  final Widget Function(BuildContext context, TeamWeeks weeks) builder;
  @override
  State<TeamScope> createState() => _TeamScopeState();
}

class _TeamScopeState extends State<TeamScope> {
  late final weeks = TeamWeeks(widget.link);
  @override
  void dispose() { weeks.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: weeks, builder: (c, _) => widget.builder(c, weeks));
}

/// Swipe to the next or the one before, also from right to left in Arabic.
class _Swipe extends StatelessWidget {
  const _Swipe({super.key, required this.onMove, required this.child});
  final void Function(int by) onMove;
  final Widget child;
  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onHorizontalDragEnd: (d) {
      final v = (d.primaryVelocity ?? 0) * (Directionality.of(context) == TextDirection.rtl ? -1 : 1);
      if (v.abs() > 200) onMove(v < 0 ? 1 : -1);
    }, child: child);
}

class _Loading extends StatelessWidget {
  const _Loading({required this.weeks, required this.start});
  final TeamWeeks weeks;
  final String? start;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(16), child: weeks.failed(start)
    ? Row(children: [
        Expanded(child: Text('Ekip bilgisi alınamadı.', style: TextStyle(color: context.nohut.muted))),
        TextButton(key: const ValueKey('team-retry'), onPressed: () => weeks.load(weekStart: start), child: const Text('Tekrar dene')),
      ])
    : const LinearProgressIndicator());
}

BoxDecoration get _head => const BoxDecoration(gradient: LinearGradient(
    colors: [NohutStyle.greenDeep, NohutStyle.green], begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd));
const _onSoft = Color(0xffd6eadf);

Widget _title(IconData icon, String text) => Row(children: [
  Icon(icon, color: const Color(0xffe2c47e), size: 22),
  const SizedBox(width: 8),
  Expanded(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 18, color: Colors.white))),
]);

/// "Kim çalışıyor?": now, then the chosen day; a swipe goes to the next one.
class TeamDayCard extends StatefulWidget {
  const TeamDayCard({super.key, required this.weeks, this.onOpen});
  final TeamWeeks weeks;
  /// Opens the page with everybody's plan (Personel).
  final VoidCallback? onOpen;
  @override
  State<TeamDayCard> createState() => _TeamDayCardState();
}

class _TeamDayCardState extends State<TeamDayCard> {
  /// Null is today, also after midnight.
  String? picked;

  void _pick(String day) {
    final today = widget.weeks.today;
    setState(() => picked = day == today ? null : day);
    widget.weeks.want(WorkFormat.mondayOf(day));
  }

  @override
  Widget build(BuildContext context) {
    final weeks = widget.weeks, now = DateTime.now().toUtc();
    final this_ = weeks.week(null), today = weeks.today;
    final day = picked ?? today;
    final start = day == null ? null : WorkFormat.mondayOf(day);
    final week = start == null ? null : weeks.week(start);
    final working = [for (final p in this_?.people ?? const <TeamPerson>[]) if (p.openShift != null) p];
    return Card(key: const ValueKey('team-day'), margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 14, 12), decoration: _head,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _title(Icons.groups_2_outlined, 'Kim çalışıyor?'),
            const SizedBox(height: 10),
            if (this_ != null && working.isEmpty)
              const Text('Şu an kimse çalışmıyor.', key: ValueKey('team-now-none'), style: TextStyle(color: _onSoft))
            else Wrap(spacing: 8, runSpacing: 8, children: [for (final p in working) _now(p, now)]),
          ])),
        if (today == null || day == null) _Loading(weeks: weeks, start: null) else
        _Swipe(key: const ValueKey('team-day-swipe'), onMove: (by) => _pick(WorkFormat.addDays(day, by)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _strip(context, start!, day, today),
            if (week == null) _Loading(weeks: weeks, start: start) else ..._day(context, week, day, today, now),
          ])),
        if (widget.onOpen != null) ...[
          Divider(height: 1, color: context.nohut.outline),
          TextButton.icon(key: const ValueKey('team-open'), onPressed: widget.onOpen,
            icon: const Icon(Icons.calendar_month_outlined, size: 19), label: const Text('Ekip planı ve saatler')),
        ],
      ]));
  }

  Widget _now(TeamPerson p, DateTime now) {
    final s = p.openShift!;
    return Container(key: ValueKey('team-now-${p.id}'), padding: const EdgeInsetsDirectional.fromSTEB(6, 6, 12, 6),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .12), borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white24)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(padding: const EdgeInsets.all(2), decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xff7ed6a5)),
            child: StaffPhoto(url: p.photo, name: p.name, radius: 17)),
        const SizedBox(width: 8),
        Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_own(p.name), maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14)),
          Text('Giriş ${_ltr(s.from)} · ${WorkFormat.hours(s.minutes(now))}', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _onSoft, fontSize: 12)),
        ])),
      ]));
  }

  Widget _strip(BuildContext context, String start, String day, String today) {
    final nc = context.nohut, week = widget.weeks.week(start);
    return Padding(padding: const EdgeInsets.fromLTRB(2, 8, 2, 4), child: Row(children: [
      IconButton(key: const ValueKey('team-day-prev'), tooltip: 'Önceki hafta', visualDensity: VisualDensity.compact, padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 32, minHeight: 44), onPressed: () => _pick(WorkFormat.addDays(day, -7)), icon: const Icon(Icons.chevron_left)),
      for (var i = 0; i < 7; i++) Expanded(child: () {
        final d = WorkFormat.addDays(start, i), on = d == day;
        final n = week?.people.where((p) => p.plansOn(d).isNotEmpty || p.shiftsOn(d).isNotEmpty).length ?? 0;
        final parts = WorkFormat.day(d).split(' ');
        return Semantics(selected: on, button: true, child: InkWell(key: ValueKey('team-day-$d'), onTap: () => _pick(d), borderRadius: BorderRadius.circular(12),
          child: Container(margin: const EdgeInsets.symmetric(horizontal: 1.5), padding: const EdgeInsets.symmetric(vertical: 5),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: on ? NohutStyle.green : null,
              border: Border.all(color: d == today ? NohutStyle.gold : on ? NohutStyle.green : nc.outline, width: d == today ? 1.8 : 1)),
            child: Column(children: [
              FittedBox(fit: BoxFit.scaleDown, child: Text(parts[0], style: TextStyle(fontSize: 11.5, color: on ? Colors.white : nc.muted))),
              Text(parts[1], style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: on ? Colors.white : nc.ink)),
              // How many people come that day.
              Text(n == 0 ? '·' : '$n', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700,
                  color: on ? const Color(0xffe2c47e) : n == 0 ? nc.muted : nc.success)),
            ]))));
      }()),
      IconButton(key: const ValueKey('team-day-next'), tooltip: 'Sonraki hafta', visualDensity: VisualDensity.compact, padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 32, minHeight: 44), onPressed: () => _pick(WorkFormat.addDays(day, 7)), icon: const Icon(Icons.chevron_right)),
    ]));
  }

  List<Widget> _day(BuildContext context, TeamWeek week, String day, String today, DateTime now) {
    final nc = context.nohut;
    bool coming(TeamPerson p) => p.plansOn(day).isNotEmpty || p.shiftsOn(day).isNotEmpty;
    String at(TeamPerson p) => p.plansOn(day).isNotEmpty ? '${p.plansOn(day).first['start']}' : p.shiftsOn(day).first.from;
    final list = week.people.where(coming).toList()..sort((a, b) => at(a).compareTo(at(b)));
    final off = [for (final p in week.people) if (!coming(p) && p.offOn(day)) p];
    final none = [for (final p in week.people) if (!coming(p) && !p.offOn(day)) p.name];
    final label = day == today ? 'Bugün' : day == WorkFormat.addDays(today, 1) ? 'Yarın' : day == WorkFormat.addDays(today, -1) ? 'Dün' : null;
    return [
      Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 4), child: Row(children: [
        if (label != null) ...[Text(label, key: const ValueKey('team-day-label'),
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: nc.heading)), const SizedBox(width: 8)],
        Expanded(child: Text(WorkFormat.day(day), style: TextStyle(fontSize: label == null ? 16 : 13.5,
            fontWeight: label == null ? FontWeight.w800 : FontWeight.w600, color: label == null ? nc.heading : nc.muted))),
      ])),
      if (list.isEmpty && off.isEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: Text('Bu gün için plan yazılmamış.', key: const ValueKey('team-day-empty'), style: TextStyle(color: nc.muted))),
      for (final p in list) _person(context, p, day, now),
      for (final p in off) _line(context, p, 'team-off-${p.id}', '', const NohutPill('İzinli')),
      if (none.isNotEmpty && list.length + off.length > 0) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Text('Planı yok: ${_ltr(none.join(', '))}', key: const ValueKey('team-day-none'), style: TextStyle(fontSize: 12.5, color: nc.muted))),
      const SizedBox(height: 12),
    ];
  }

  Widget _person(BuildContext context, TeamPerson p, String day, DateTime now) {
    final plans = p.plansOn(day), shifts = p.shiftsOn(day);
    final open = shifts.any((s) => s.open);
    final worked = [for (final s in shifts) s.open ? 'Giriş ${_ltr(s.from)}' : _ltr('${s.from}–${s.to}')].join(' · ');
    return _line(context, p, 'team-day-person-${p.id}',
      plans.isEmpty ? worked : ['Plan ${plans.map(planText).join(' · ')}', if (worked.isNotEmpty) worked].join('\n'),
      open ? const NohutPill('Çalışıyor', tone: NohutTone.success)
        : shifts.isNotEmpty ? NohutPill(WorkFormat.hours(p.workedOn(day, now)), tone: NohutTone.brand) : null);
  }

  Widget _line(BuildContext context, TeamPerson p, String key, String detail, Widget? end) => Padding(
    key: ValueKey(key), padding: const EdgeInsets.fromLTRB(16, 6, 16, 6), child: Row(children: [
      StaffPhoto(url: p.photo, name: p.name, radius: 20), const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_own(p.name), maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: context.nohut.ink)),
        for (final x in detail.split('\n')) if (x.isNotEmpty)
          Text(x, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: context.nohut.muted)),
      ])),
      if (end != null) ...[const SizedBox(width: 8), end],
    ]));
}

/// "Haftalık Plan": everybody's seven days, plan against hours worked.
class TeamPlanCard extends StatefulWidget {
  const TeamPlanCard({super.key, required this.weeks, this.onOpenPayroll});
  final TeamWeeks weeks;
  final VoidCallback? onOpenPayroll;
  @override
  State<TeamPlanCard> createState() => _TeamPlanCardState();
}

class _TeamPlanCardState extends State<TeamPlanCard> {
  /// Null is this week.
  String? start;
  /// Null shows everybody.
  String? only;

  void _move(int by) {
    final weeks = widget.weeks, from = start ?? weeks.current;
    if (from == null) return;
    final next = WorkFormat.addDays(from, 7 * by);
    setState(() => start = next == weeks.current ? null : next);
    weeks.want(next);
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, weeks = widget.weeks, now = DateTime.now().toUtc();
    final monday = start ?? weeks.current, week = weeks.week(start);
    final everyone = week?.people ?? weeks.week(null)?.people ?? const <TeamPerson>[];
    final pick = everyone.any((p) => p.id == only) ? only : null;
    final people = [for (final p in week?.people ?? const <TeamPerson>[]) if (pick == null || p.id == pick) p];
    final worked = week == null ? 0 : people.fold<int>(0, (n, p) => n + week.worked(p, now));
    final planned = week == null ? 0 : people.fold<int>(0, (n, p) => n + week.planned(p));
    final label = monday == null || weeks.current == null ? '' : switch (WorkFormat.parse(monday).difference(WorkFormat.parse(weeks.current!)).inDays) {
      0 => 'Bu hafta', 7 => 'Gelecek hafta', -7 => 'Geçen hafta', _ => ''};
    return Card(key: const ValueKey('team-plan'), margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias,
      child: _Swipe(key: const ValueKey('team-plan-swipe'), onMove: _move, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 4, 12), decoration: _head,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: _title(Icons.event_available, 'Haftalık Plan')),
              IconButton(key: const ValueKey('team-plan-prev'), tooltip: 'Önceki hafta', onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left, color: Colors.white)),
              IconButton(key: const ValueKey('team-plan-next'), tooltip: 'Sonraki hafta', onPressed: () => _move(1), icon: const Icon(Icons.chevron_right, color: Colors.white)),
            ]),
            if (monday != null) Row(children: [
              if (label.isNotEmpty) ...[Text(label, key: const ValueKey('team-plan-label'),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14)), const SizedBox(width: 8)],
              Flexible(child: Text('${WorkFormat.day(monday)} – ${WorkFormat.day(WorkFormat.addDays(monday, 6))}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _onSoft, fontSize: 13))),
            ]),
            if (week != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(
                'Çalışılan ${WorkFormat.hours(worked)} · Plan ${WorkFormat.hours(planned)}', key: const ValueKey('team-plan-total'),
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14))),
          ])),
        if (everyone.length > 1) SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Row(children: [
            ChoiceChip(key: const ValueKey('team-pick-all'), label: const Text('Herkes'), selected: pick == null, showCheckmark: false,
                onSelected: (_) => setState(() => only = null)),
            for (final p in everyone) Padding(padding: const EdgeInsetsDirectional.only(start: 8), child: ChoiceChip(
              key: ValueKey('team-pick-${p.id}'), avatar: StaffPhoto(url: p.photo, name: p.name, radius: 12),
              label: Text(_own(p.name)), selected: pick == p.id, showCheckmark: false,
              onSelected: (_) => setState(() => only = pick == p.id ? null : p.id))),
          ])),
        if (week == null) _Loading(weeks: weeks, start: start)
        else if (people.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text('Personel kaydı yok.', style: TextStyle(color: nc.muted)))
        else for (final p in people) _person(context, week, p, now, detail: pick != null),
        Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 12), child: Wrap(spacing: 14, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          _legend(context, null, 'Plan'), _legend(context, nc.success, 'Çalışılan saat'),
          if (widget.onOpenPayroll != null) TextButton.icon(key: const ValueKey('team-week-payroll'), onPressed: widget.onOpenPayroll,
              icon: const Icon(Icons.payments_outlined, size: 18), label: const Text('Haftalık Maaş Ödemeleri')),
        ])),
      ])));
  }

  Widget _legend(BuildContext context, Color? fill, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
    Container(width: 14, height: 10, decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(3),
        border: fill == null ? Border.all(color: NohutStyle.gold, width: 1.6) : null)),
    const SizedBox(width: 5), Text(text, style: TextStyle(fontSize: 12, color: context.nohut.muted)),
  ]);

  Widget _person(BuildContext context, TeamWeek week, TeamPerson p, DateTime now, {required bool detail}) {
    final nc = context.nohut, worked = week.worked(p, now), planned = week.planned(p);
    return InkWell(key: ValueKey('team-plan-person-${p.id}'), onTap: () => setState(() => only = detail ? null : p.id),
      child: Padding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 4), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          StaffPhoto(url: p.photo, name: p.name, radius: 18), const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_own(p.name), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: nc.ink)),
            Text('Çalışılan ${WorkFormat.hours(worked)} · Plan ${WorkFormat.hours(planned)}', key: ValueKey('team-hours-${p.id}'),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: nc.muted)),
          ])),
          if (p.rateCents != null) Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(money((worked * p.rateCents! / 60).round()), key: ValueKey('team-money-${p.id}'),
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: nc.heading)),
            Text('Tahmini', style: TextStyle(fontSize: 11.5, color: nc.muted)),
          ]),
        ]),
        const SizedBox(height: 8),
        if (detail) for (final d in week.days) _row(context, week, p, d, now)
        else IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final d in week.days) Expanded(child: _cell(context, week, p, d, now)),
        ])),
        const SizedBox(height: 8), Divider(height: 1, color: nc.outline),
      ])));
  }

  Widget _cell(BuildContext context, TeamWeek week, TeamPerson p, String d, DateTime now) {
    final nc = context.nohut, plans = p.plansOn(d), worked = p.workedOn(d, now), today = d == week.today;
    Widget small(String s, Color c, {FontWeight w = FontWeight.w700, double size = 12}) => FittedBox(fit: BoxFit.scaleDown,
        child: Text(s, maxLines: 1, style: TextStyle(fontSize: size, fontWeight: w, color: c, height: 1.25)));
    final parts = WorkFormat.day(d).split(' ');
    return Container(key: ValueKey('team-cell-${p.id}-$d'), margin: const EdgeInsets.symmetric(horizontal: 1.5),
      padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
      constraints: const BoxConstraints(minHeight: 84),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(9), color: today ? NohutStyle.gold.withValues(alpha: .14) : nc.raised,
          border: Border.all(color: plans.isNotEmpty ? NohutStyle.gold : nc.outline, width: plans.isNotEmpty ? 1.4 : 1)),
      child: Column(children: [
        small('${parts[0]} ${parts[1]}', nc.muted, size: 10.5),
        const SizedBox(height: 3),
        if (plans.isEmpty && p.offOn(d)) small('İzinli', nc.muted, size: 11) else if (plans.isEmpty) small('—', nc.muted),
        for (final x in plans) ...[small('${x['start']}', nc.ink), small('${x['end']}', nc.ink)],
        const Spacer(),
        if (worked > 0) Container(width: double.infinity, margin: const EdgeInsets.only(top: 3), padding: const EdgeInsets.symmetric(vertical: 1, horizontal: 2),
          decoration: BoxDecoration(color: nc.success, borderRadius: BorderRadius.circular(5)),
          child: small(_ltr('${worked ~/ 60}:${'${worked % 60}'.padLeft(2, '0')}'), nc.card, size: 11)),
      ]));
  }

  /// One person's day in words.
  Widget _row(BuildContext context, TeamWeek week, TeamPerson p, String d, DateTime now) {
    final nc = context.nohut, plans = p.plansOn(d), shifts = p.shiftsOn(d), today = d == week.today;
    return Container(key: ValueKey('team-row-$d'), padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 8),
      decoration: BoxDecoration(color: today ? NohutStyle.gold.withValues(alpha: .14) : null, borderRadius: BorderRadius.circular(9)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 92, child: Text(WorkFormat.day(d), style: TextStyle(fontSize: 13, fontWeight: today ? FontWeight.w800 : FontWeight.w600, color: nc.muted))),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(plans.isNotEmpty ? 'Plan ${plans.map(planText).join(' · ')}' : p.offOn(d) ? 'İzinli' : 'Plan yok',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: plans.isEmpty ? nc.muted : nc.ink)),
          for (final s in shifts) Text(s.open ? 'Giriş ${_ltr(s.from)} · çalışıyor' : 'Çalıştı ${_ltr('${s.from}–${s.to}')}',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: nc.success)),
        ])),
        if (shifts.isNotEmpty) Text(WorkFormat.hours(p.workedOn(d, now)), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: nc.success)),
      ]));
  }
}

/// Personel › Ekip.
class TeamPage extends StatelessWidget {
  const TeamPage({super.key, required this.link});
  final CloudLink link;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ekip')),
    body: TeamScope(link: link, builder: (context, weeks) => RefreshIndicator(
      onRefresh: () => weeks.load(weekStart: weeks.current),
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
        TeamDayCard(weeks: weeks), const SizedBox(height: 14), TeamPlanCard(weeks: weeks),
      ]))));
}
