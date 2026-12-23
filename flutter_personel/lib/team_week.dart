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
  const _Loading({required this.weeks, required this.start, this.onDark = false});
  final bool onDark;
  final TeamWeeks weeks;
  final String? start;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(16), child: weeks.failed(start)
    ? Row(children: [
        Expanded(child: Text('Ekip bilgisi alınamadı.', style: TextStyle(color: onDark ? _onSoft : context.nohut.muted))),
        TextButton(key: const ValueKey('team-retry'), style: onDark ? TextButton.styleFrom(foregroundColor: Colors.white) : null, onPressed: () => weeks.load(weekStart: start), child: const Text('Tekrar dene')),
      ])
    : const LinearProgressIndicator());
}

const _onSoft = Color(0xffa9c6b8), _gold = Color(0xffe2c47e), _live = Color(0xff7ed6a5), _deep = Color(0xff0c2e22);
/// "21 – 27 Ara", or "28 Ara – 3 Oca".
String _range(String monday) {
  final a = WorkFormat.day(monday).split(' '), b = WorkFormat.day(WorkFormat.addDays(monday, 6)).split(' ');
  return a[2] == b[2] ? '${a[1]} – ${b[1]} ${b[2]}' : '${a[1]} ${a[2]} – ${b[1]} ${b[2]}';
}

/// One colour per person, on the green panel and on a card.
const _bright = [Color(0xff2E9466), Color(0xffc79a3f), Color(0xff4b93bd), Color(0xffb06a9f), Color(0xffd07a4f), Color(0xff7f8f3a)];
const _solid = [Color(0xff1F7A52), Color(0xffa5722a), Color(0xff2E6F95), Color(0xff8A4F7D), Color(0xffB5643A), Color(0xff66742c)];

/// The same person keeps the colour, whoever else is in the list.
Color _color(TeamWeeks weeks, TeamPerson p, List<Color> from) {
  final ids = [for (final x in weeks.week(null)?.people ?? const <TeamPerson>[]) x.id];
  final i = ids.indexOf(p.id);
  return from[(i < 0 ? p.id.hashCode.abs() : i) % from.length];
}

/// Clock lines and hours are always drawn from left to right.
Widget _clock(Widget child) => Directionality(textDirection: TextDirection.ltr, child: child);

Widget _fit(String text, TextStyle style) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1, style: style));

/// The green panel: who works now, the chosen day on a clock line, and the
/// seven days below. A swipe goes to the next day.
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
    final current = weeks.week(null), today = weeks.today;
    final day = picked ?? today;
    final start = day == null ? null : WorkFormat.mondayOf(day);
    final week = start == null ? null : weeks.week(start);
    final working = [for (final p in current?.people ?? const <TeamPerson>[]) if (p.openShift != null) p];
    return Material(key: const ValueKey('team-day'), color: context.nohut.brandPanel, borderRadius: BorderRadius.circular(18), clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 15, 16, 0), child: Row(children: [
          Expanded(child: Text(upperTr('Şu an çalışıyor'), style: const TextStyle(fontSize: 13, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: _gold))),
          if (working.isNotEmpty) ...[
            Container(width: 9, height: 9, decoration: BoxDecoration(shape: BoxShape.circle, color: _live,
                boxShadow: [BoxShadow(color: _live.withValues(alpha: .25), spreadRadius: 4)])),
            const SizedBox(width: 9),
            Text('${working.length} kişi', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _live)),
          ],
        ])),
        if (current == null) _Loading(weeks: weeks, start: null, onDark: true)
        else if (working.isEmpty) const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 14), child: Text('Şu an kimse çalışmıyor.',
            key: ValueKey('team-now-none'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white)))
        else Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 16), child: LayoutBuilder(builder: (context, c) {
          final two = working.length > 1, width = two ? (c.maxWidth - 10) / 2 : c.maxWidth;
          return Wrap(spacing: 10, runSpacing: 10, children: [for (final p in working) SizedBox(width: width, child: _now(p, now, today!, wide: !two))]);
        })),
        if (day != null && today != null) _Swipe(key: const ValueKey('team-day-swipe'), onMove: (by) => _pick(WorkFormat.addDays(day, by)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(height: 1, color: Colors.white12),
            _dayHead(day, today),
            if (week == null) _Loading(weeks: weeks, start: start, onDark: true) else ..._day(week, day, today, now),
            _strip(start!, day, today),
          ])),
        if (widget.onOpen != null) InkWell(key: const ValueKey('team-open'), onTap: widget.onOpen, child: Container(
          decoration: const BoxDecoration(color: _deep, border: Border(top: BorderSide(color: Colors.white12))),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), child: const Row(children: [
            Icon(Icons.calendar_month_outlined, size: 20, color: _gold), SizedBox(width: 10),
            Expanded(child: Text('Ekip planı ve saatler', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white))),
            Icon(Icons.chevron_right, color: _onSoft),
          ]))),
      ]));
  }

  Widget _now(TeamPerson p, DateTime now, String today, {required bool wide}) {
    final s = p.openShift!, minutes = s.minutes(now), color = _color(widget.weeks, p, _bright);
    final planned = p.plannedOn(s.day);
    final time = Text(WorkFormat.hours(minutes), maxLines: 1, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Colors.white));
    return Container(key: ValueKey('team-now-${p.id}'), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .07), borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.white.withValues(alpha: .15))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(padding: const EdgeInsets.all(2.5), decoration: const BoxDecoration(shape: BoxShape.circle, color: _live),
            child: _face(p, 24, color)),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_own(p.name), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white)),
            Text('Giriş ${_ltr(s.from)}', style: const TextStyle(fontSize: 13, color: _onSoft)),
          ])),
          if (wide) time,
        ]),
        if (!wide) ...[const SizedBox(height: 8), FittedBox(fit: BoxFit.scaleDown, child: time)],
        if (planned > 0) Padding(padding: const EdgeInsets.only(top: 8), child: ClipRRect(borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(minHeight: 7, value: (minutes / planned).clamp(0, 1).toDouble(), color: color, backgroundColor: Colors.white.withValues(alpha: .15)))),
      ]));
  }

  Widget _dayHead(String day, String today) {
    final label = day == today ? 'Bugün' : day == WorkFormat.addDays(today, 1) ? 'Yarın' : day == WorkFormat.addDays(today, -1) ? 'Dün' : null;
    Widget arrow(String key, String tip, int by, IconData icon) => IconButton(key: ValueKey(key), tooltip: tip, visualDensity: VisualDensity.compact,
        onPressed: () => _pick(WorkFormat.addDays(day, by)), icon: Icon(icon, color: _onSoft));
    return Padding(padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 0), child: Row(children: [
      Expanded(child: Text(label ?? WorkFormat.day(day), key: const ValueKey('team-day-label'), maxLines: 1,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white))),
      arrow('team-day-prev', 'Önceki gün', -1, Icons.chevron_left),
      if (label != null) Text(WorkFormat.day(day), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: _onSoft)),
      arrow('team-day-next', 'Sonraki gün', 1, Icons.chevron_right),
    ]));
  }

  List<Widget> _day(TeamWeek week, String day, String today, DateTime now) {
    bool coming(TeamPerson p) => p.plansOn(day).isNotEmpty || p.shiftsOn(day).isNotEmpty;
    final midnight = DateTime.parse('${day}T00:00:00+03:00').toUtc();
    double hour(DateTime t) => t.toUtc().difference(midnight).inMinutes / 60;
    List<(double, double, String)> plans(TeamPerson p) => [for (final x in p.plansOn(day)) if (planSpan(x) case (final a, final b)) (hour(a), hour(b), planText(x))];
    List<(double, double, String)> work(TeamPerson p) => [for (final s in p.shiftsOn(day))
      (hour(s.start), hour(s.end ?? now), s.open ? s.from : '${s.from}–${s.to}')];
    double first(TeamPerson p) => [...plans(p), ...work(p)].map((x) => x.$1).reduce((a, b) => a < b ? a : b);
    final list = week.people.where(coming).toList()..sort((a, b) => first(a).compareTo(first(b)));
    final off = [for (final p in week.people) if (!coming(p) && p.offOn(day)) p];
    final none = [for (final p in week.people) if (!coming(p) && !p.offOn(day)) p.name];
    final spans = [for (final p in list) ...[...plans(p), ...work(p)]];
    // The hours of the line: every bar fits, at least ten hours.
    var from = spans.isEmpty ? 10 : spans.map((x) => x.$1).reduce((a, b) => a < b ? a : b).floor();
    var to = spans.isEmpty ? 24 : spans.map((x) => x.$2).reduce((a, b) => a > b ? a : b).ceil();
    // Room for the line of this moment and its label.
    if (day == today && list.any((p) => p.openShift != null) && to < hour(now) + 1) to = (hour(now) + 1).ceil();
    while (to - from < 10) { to < 24 || from == 0 ? to++ : from--; }
    final at = hour(now), showNow = day == today && at > from && at < to;
    return [
      if (list.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 0), child: _clock(LayoutBuilder(builder: (context, c) {
        const face = 46.0;
        final width = c.maxWidth - face, unit = width / (to - from), step = to - from > 14 ? 4 : to - from > 10 ? 3 : 2;
        double x(double h) => (h - from) * unit;
        String hh(int h) => '${'${h % 24}'.padLeft(2, '0')}:00';
        return Stack(children: [
          for (var h = from + 1; h < to; h++) if ((h - from - 1) % step == 0) ...[
            Positioned(left: face + x(h.toDouble()), top: 22, bottom: 6, child: Container(width: 1, color: Colors.white10)),
            if (!showNow || (x(h.toDouble()) - x(at)).abs() > 40) Positioned(left: face + x(h.toDouble()) - 20, top: 2, width: 40,
                child: Text(hh(h), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, color: _onSoft))),
          ],
          // Behind the names and bars, so it never crosses a word.
          if (showNow)
            Positioned(left: face + x(at) - 1, top: 18, bottom: 6, child: Container(key: const ValueKey('team-now-line'), width: 2, color: Colors.white)),
          Padding(padding: const EdgeInsets.only(top: 24), child: Column(children: [for (final p in list) _bar(p, plans(p), work(p), x, face, day, now)])),
          if (showNow) ...[
            Positioned(left: (face + x(at) - 21).clamp(0, c.maxWidth - 42).toDouble(), top: 0, width: 42, child: Container(padding: const EdgeInsets.symmetric(vertical: 1.5),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(7)),
              child: Text(TeamShift._hm(now), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: NohutStyle.green)))),
          ],
        ]);
      })))
      else Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 10), child: Text(off.isEmpty ? 'Bu gün için plan yazılmamış.' : 'Planlı kimse yok.',
          key: const ValueKey('team-day-empty'), style: const TextStyle(fontSize: 14.5, color: _onSoft))),
      for (final p in off) Padding(key: ValueKey('team-off-${p.id}'), padding: const EdgeInsets.fromLTRB(16, 2, 16, 8), child: Row(children: [
        Opacity(opacity: .6, child: _face(p, 17, _color(widget.weeks, p, _bright))), const SizedBox(width: 12),
        Expanded(child: Text(_own(p.name), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white))),
        const Text('İzinli', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: _gold)),
      ])),
      if (none.isNotEmpty && list.length + off.length > 0) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text('Planı yok: ${_ltr(none.join(', '))}', key: const ValueKey('team-day-none'), style: const TextStyle(fontSize: 12.5, color: _onSoft))),
      const SizedBox(height: 6),
    ];
  }

  Widget _bar(TeamPerson p, List<(double, double, String)> plans, List<(double, double, String)> work, double Function(double) x, double face, String day, DateTime now) {
    final color = _color(widget.weeks, p, _bright), open = p.shiftsOn(day).any((s) => s.open);
    Widget at((double, double, String) s, {required bool worked}) => Positioned(left: x(s.$1), width: (x(s.$2) - x(s.$1)).clamp(4, 2000).toDouble(),
      top: worked && plans.isNotEmpty ? 4 : 0, bottom: worked && plans.isNotEmpty ? 4 : 0,
      child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(worked && plans.isNotEmpty ? 7 : 10),
        color: worked ? color : color.withValues(alpha: .22), border: worked ? null : Border.all(color: color, width: 1.5))));
    // The hours of the plan on the bars, else those worked.
    Widget label((double, double, String) s) => Positioned(left: x(s.$1), width: (x(s.$2) - x(s.$1)).clamp(44, 2000).toDouble(), top: 0, bottom: 0,
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 5), child: Center(child: _fit(s.$3, const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white,
          shadows: [Shadow(color: Color(0x99000000), blurRadius: 3)])))));
    return Padding(key: ValueKey('team-day-person-${p.id}'), padding: const EdgeInsets.only(bottom: 10), child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      SizedBox(width: face, child: Align(alignment: Alignment.centerLeft, child: _face(p, 17, color))),
      Expanded(child: Column(children: [
        Row(children: [
          Expanded(child: Text(_own(p.name), maxLines: 1, textAlign: TextAlign.left, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white))),
          if (work.isNotEmpty) Container(color: NohutStyle.green, padding: const EdgeInsets.only(left: 6), child: Text(open ? 'Çalışıyor' : WorkFormat.hours(p.workedOn(day, now)),
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: open ? _live : _onSoft))),
        ]),
        const SizedBox(height: 3),
        SizedBox(height: 32, child: Stack(clipBehavior: Clip.none, children: [
          for (final s in plans) at(s, worked: false), for (final s in work) at(s, worked: true),
          for (final s in plans.isEmpty ? work : plans) label(s),
        ])),
      ])),
    ]));
  }

  Widget _strip(String start, String day, String today) {
    final week = widget.weeks.week(start);
    return Container(color: _deep, padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8), child: Row(children: [
      for (var i = 0; i < 7; i++) Expanded(child: () {
        final d = WorkFormat.addDays(start, i), on = d == day, parts = WorkFormat.day(d).split(' ');
        final here = [for (final p in week?.people ?? const <TeamPerson>[]) if (p.plansOn(d).isNotEmpty || p.shiftsOn(d).isNotEmpty) p];
        return Semantics(selected: on, button: true, child: InkWell(key: ValueKey('team-day-$d'), onTap: () => _pick(d), borderRadius: BorderRadius.circular(13),
          child: Container(padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(13), color: on ? NohutStyle.cream : null,
              border: Border.all(color: d == today && !on ? _gold : Colors.transparent, width: 1.4)),
            child: Column(children: [
              _fit(parts[0], TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: on ? const Color(0xff8a6d25) : _onSoft)),
              Text(parts[1], style: TextStyle(fontSize: 19, height: 1.2, fontWeight: FontWeight.w800, color: on ? NohutStyle.green : Colors.white)),
              const SizedBox(height: 3),
              // One dot for each person who comes.
              SizedBox(height: 7, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (final p in here.take(4)) Container(width: 7, height: 7, margin: const EdgeInsets.symmetric(horizontal: 1.2),
                    decoration: BoxDecoration(shape: BoxShape.circle, color: _color(widget.weeks, p, _bright)))])),
            ]))));
      }()),
    ]));
  }
}

/// The photo, or the first letter in the person's colour.
Widget _face(TeamPerson p, double radius, Color color) => (p.photo ?? '').trim().isNotEmpty ? StaffPhoto(url: p.photo, name: p.name, radius: radius)
  : Container(width: radius * 2, height: radius * 2, alignment: Alignment.center, decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      child: Text('${p.name.trim().isEmpty ? '?' : upperTr(p.name.trim().characters.first)}¦', style: TextStyle(fontSize: radius * .85, fontWeight: FontWeight.w800, color: Colors.white)));

/// "Haftalık Plan": the days down the side, the people on top. A strong
/// colour was worked, a soft one is planned. A tap on a person opens the
/// seven days in words.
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
    final people = week?.people ?? const <TeamPerson>[];
    final pick = people.where((p) => p.id == only).firstOrNull;
    final label = monday == null || weeks.current == null ? '' : switch (WorkFormat.parse(monday).difference(WorkFormat.parse(weeks.current!)).inDays) {
      0 => 'Bu hafta', 7 => 'Gelecek hafta', -7 => 'Geçen hafta', _ => ''};
    return _Swipe(key: const ValueKey('team-plan-swipe'), onMove: _move, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsetsDirectional.only(start: 4, bottom: 4), child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(upperTr('Haftalık Plan'), style: TextStyle(fontSize: 12, letterSpacing: 1.3, fontWeight: FontWeight.w800, color: nc.muted)),
          if (monday != null) Text([if (label.isNotEmpty) label, _range(monday)].join(' · '),
              key: const ValueKey('team-plan-label'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: nc.heading)),
        ])),
        IconButton(key: const ValueKey('team-plan-prev'), tooltip: 'Önceki hafta', onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left)),
        IconButton(key: const ValueKey('team-plan-next'), tooltip: 'Sonraki hafta', onPressed: () => _move(1), icon: const Icon(Icons.chevron_right)),
      ])),
      Card(key: const ValueKey('team-plan'), margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (week == null) _Loading(weeks: weeks, start: start)
        else if (people.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text('Personel kaydı yok.', style: TextStyle(color: nc.muted)))
        else LayoutBuilder(builder: (context, c) {
          const side = 48.0, gap = 6.0;
          final cell = ((c.maxWidth - 24 - side) / people.length - gap).clamp(66, 2000).toDouble();
          final table = _table(context, week, now, side, gap, cell, pick);
          final width = side + people.length * (cell + gap) + 24;
          // More people than fit: the table itself scrolls.
          return width <= c.maxWidth + 1 ? table : SingleChildScrollView(scrollDirection: Axis.horizontal, child: SizedBox(width: width, child: table));
        }),
        if (widget.onOpenPayroll != null) TextButton.icon(key: const ValueKey('team-week-payroll'), onPressed: widget.onOpenPayroll,
            icon: const Icon(Icons.payments_outlined, size: 18), label: const Text('Haftalık Maaş Ödemeleri')),
      ])),
    ]));
  }

  Widget _table(BuildContext context, TeamWeek week, DateTime now, double side, double gap, double cell, TeamPerson? pick) {
    Widget line(Widget first, List<Widget> rest, {EdgeInsets padding = const EdgeInsets.fromLTRB(12, 0, 12, 6)}) => Padding(padding: padding,
      child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: side, child: first), for (final x in rest) Padding(padding: EdgeInsetsDirectional.only(start: gap), child: SizedBox(width: cell, child: x))])));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      line(const SizedBox(), padding: const EdgeInsets.fromLTRB(12, 12, 12, 10), [
        for (final p in week.people) InkWell(key: ValueKey('team-pick-${p.id}'), borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => only = pick?.id == p.id ? null : p.id),
          child: Opacity(opacity: pick == null || pick.id == p.id ? 1 : .4, child: Column(children: [
            Container(padding: const EdgeInsets.all(2.5), decoration: BoxDecoration(shape: BoxShape.circle,
                color: pick?.id == p.id ? NohutStyle.gold : Colors.transparent), child: _face(p, 21, _color(widget.weeks, p, _solid))),
            const SizedBox(height: 2),
            _fit(_own(p.name.trim().split(RegExp(r'\s+')).first), TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: context.nohut.ink)),
          ]))),
      ]),
      if (pick != null) _words(context, week, pick, now)
      else for (final d in week.days) line(_date(context, d, d == week.today), [for (final p in week.people) _cell(context, p, d, now)]),
      Container(margin: const EdgeInsets.only(top: 6), color: context.nohut.brandPanel, child: line(padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
        Center(child: _fit('Saat', const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: _onSoft))), [
          for (final p in week.people) Column(key: ValueKey('team-hours-${p.id}'), children: [
            _fit(WorkFormat.hours(week.worked(p, now)), const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white)),
            _fit('Plan ${WorkFormat.hours(week.planned(p))}', const TextStyle(fontSize: 12.5, color: _onSoft)),
            if (p.rateCents != null) KeyedSubtree(key: ValueKey('team-money-${p.id}'),
              child: _fit('≈ ${money((week.worked(p, now) * p.rateCents! / 60).round())}', const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: _gold))),
          ])])),
    ]);
  }

  Widget _date(BuildContext context, String d, bool today) {
    final nc = context.nohut, parts = WorkFormat.day(d).split(' ');
    return Container(padding: const EdgeInsets.symmetric(vertical: 3), decoration: BoxDecoration(color: today ? nc.brandPanel : null, borderRadius: BorderRadius.circular(11)),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Text(parts[1], style: TextStyle(fontSize: 17, height: 1.1, fontWeight: FontWeight.w800, color: today ? Colors.white : nc.ink)),
        _fit(parts[0], TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: today ? _gold : nc.muted)),
      ]));
  }

  Widget _cell(BuildContext context, TeamPerson p, String d, DateTime now) {
    final nc = context.nohut, plans = p.plansOn(d), shifts = p.shiftsOn(d), minutes = p.workedOn(d, now), color = _color(widget.weeks, p, _solid);
    final worked = shifts.isNotEmpty, dark = Theme.of(context).brightness == Brightness.dark;
    final soft = dark ? Color.lerp(color, Colors.white, .45)! : color;
    final off = plans.isEmpty && !worked && p.offOn(d);
    final hours = plans.isNotEmpty ? [for (final x in plans) _ltr('${x['start']}–${x['end']}')] : [for (final s in shifts) _ltr(s.open ? '${s.from}–…' : '${s.from}–${s.to}')];
    return InkWell(onTap: () => setState(() => only = p.id), borderRadius: BorderRadius.circular(11),
      child: Container(key: ValueKey('team-cell-${p.id}-$d'), constraints: const BoxConstraints(minHeight: 46), padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(11), color: worked ? color : plans.isNotEmpty ? color.withValues(alpha: dark ? .28 : .15) : nc.outline.withValues(alpha: .28)),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (off) _fit('İzinli', TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: nc.muted)),
          for (final x in hours) _fit(x, TextStyle(fontSize: 14, height: 1.2, fontWeight: FontWeight.w800, color: worked ? Colors.white : soft)),
          if (worked) _fit(WorkFormat.hours(minutes), const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xe6ffffff))),
        ])));
  }

  /// One person's days in words.
  Widget _words(BuildContext context, TeamWeek week, TeamPerson p, DateTime now) {
    final nc = context.nohut, color = _color(widget.weeks, p, _solid);
    final soft = Theme.of(context).brightness == Brightness.dark ? Color.lerp(color, Colors.white, .45)! : color;
    return Column(key: ValueKey('team-plan-person-${p.id}'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final d in week.days) Container(key: ValueKey('team-row-$d'), padding: const EdgeInsets.fromLTRB(12, 0, 14, 0),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: nc.outline))),
        child: Row(children: [
          SizedBox(width: 48, child: Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: _date(context, d, d == week.today))), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.plansOn(d).isNotEmpty ? 'Plan ${p.plansOn(d).map(planText).join(' · ')}' : p.offOn(d) ? 'İzinli' : 'Plan yok',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: p.plansOn(d).isEmpty ? nc.muted : nc.ink)),
            for (final s in p.shiftsOn(d)) Text(s.open ? 'Giriş ${_ltr(s.from)} · çalışıyor' : 'Çalıştı ${_ltr('${s.from}–${s.to}')}',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: soft)),
          ])),
          if (p.shiftsOn(d).isNotEmpty) Text(WorkFormat.hours(p.workedOn(d, now)), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: soft)),
        ])),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: TextButton.icon(key: const ValueKey('team-pick-all'), onPressed: () => setState(() => only = null),
          icon: const Icon(Icons.groups_2_outlined, size: 19), label: const Text('Herkesi göster'))),
    ]);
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
        TeamDayCard(weeks: weeks), const SizedBox(height: 18), TeamPlanCard(weeks: weeks),
      ]))));
}
