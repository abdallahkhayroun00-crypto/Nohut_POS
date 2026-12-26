/// Native Mesai / Vardiya / Maaş screens for the signed-in employee
/// (spec §24.4–24.6). Same server rules as the browser Personel app:
/// manual entry only, no approval, the weekly submission never blocks a
/// correction, and the server alone decides whose week this is.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';

import 'tr.dart';
import 'desk.dart';
import 'money_page.dart' show MoneyPage;
import 'pay_slip_page.dart';
import 'pos_api.dart';
import 'style.dart';
import 'team_week.dart' show ColleaguesOn, TeamScope;
import 'week_look.dart';
import 'work_overlay.dart' show planSpan;

/// Pure formatting helpers (unit-tested).
class WorkFormat {
  static const _days = ['Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt', 'Paz'];
  static const _months = ['Oca', 'Şub', 'Mar', 'Nis', 'May', 'Haz', 'Tem', 'Ağu', 'Eyl', 'Eki', 'Kas', 'Ara'];

  static DateTime parse(String day) => DateTime.utc(
      int.parse(day.substring(0, 4)), int.parse(day.substring(5, 7)), int.parse(day.substring(8, 10)));
  static String iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  static String mondayOf(String day) => addDays(day, 1 - parse(day).weekday);
  static String addDays(String day, int n) => iso(parse(day).add(Duration(days: n)));
  static String day(String day) {
    final d = parse(day);
    return '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';
  }
  static String failedTitle(Json f) {
    final day = '${f['date'] ?? ''}', plan = '${f['action']}'.startsWith('plan');
    final what = switch ('${f['action']}') {
      'work_void' => 'Mesai iptali', 'plan_cancel' => 'Vardiya silme', 'plan_copy_week' => 'Vardiya kopyalama',
      'week_submit' => 'Haftalık gönderim', _ => plan ? 'Vardiya' : 'Mesai'};
    if (day.isEmpty) return what;
    final end = '${f['end'] ?? ''}';
    return '$what ${WorkFormat.day(day)} · ${f['start']}–${end.isEmpty ? '…' : end}';
  }
  static String failedWhy(Json f) {
    final why = '${f['message'] ?? ''}'.trim();
    if (why.isNotEmpty) return why.endsWith('.') ? why : '$why.';
    return switch ('${f['state']}') {
      'expired' => 'Nohut POS uzun süre kapalı kaldı.',
      'conflict' => 'Kayıt bu arada değişmiş.',
      _ => 'Nohut POS kabul etmedi.',
    };
  }

  static bool isOpen(Json x) => x['voided'] != true && x['to'] == null && x['start'] != null;

  /// Minutes of an open record so far (Istanbul now − start − break).
  static int liveMinutes(Json x, [DateTime? now]) {
    final start = DateTime.tryParse('${x['start']}');
    if (start == null) return 0;
    final m = (now ?? DateTime.now()).toUtc().difference(start.toUtc()).inMinutes -
        ((x['breakMinutes'] as int?) ?? 0);
    return m < 0 ? 0 : m;
  }

  static String hours(Object? minutes) {
    final m = minutes is int ? minutes : 0;
    return '${m ~/ 60} sa${m % 60 == 0 ? '' : ' ${m % 60} dk'}';
  }
  static String hm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  static TimeOfDay? parseHm(Object? v) {
    final m = RegExp(r'^(\d{2}):(\d{2})$').firstMatch('${v ?? ''}');
    return m == null ? null : TimeOfDay(hour: int.parse(m.group(1)!), minute: int.parse(m.group(2)!));
  }
}

/// Request ids: one per distinct write. A retry of the same payload after a
/// lost connection reuses its id, so the server applies it only once.
class WorkRequestIds {
  final _ids = <String, String>{};
  final _random = Random.secure();
  String forPayload(Json payload) => _ids.putIfAbsent(jsonEncode(payload), () =>
      'apk${List.generate(24, (_) => _random.nextInt(16).toRadixString(16)).join()}');
  void done(Json payload) => _ids.remove(jsonEncode(payload));
}

class WorkPage extends StatefulWidget {
  const WorkPage({super.key, required this.api, this.initialTab = 0, this.add});
  final NohutApi api;
  /// 0 Mesai & Vardiya, 1 Maaş.
  final int initialTab;
  /// Opens the form at once: 'work' or 'plan'.
  final String? add;

  @override
  State<WorkPage> createState() => _WorkPageState();
}

class _WorkPageState extends State<WorkPage> {
  final ids = WorkRequestIds();
  String? weekStart;
  Json? data;
  List<Json> shared = const [];
  String? error;
  bool loading = false;

  Future<void> _received(bool part) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => MoneyPage(link: widget.api.cloud!, payWeek: '${week['weekStart']}', payPart: part)));
    if (mounted) await _load();
  }

  Json get week => Map<String, dynamic>.from(data!['week'] as Map);
  String get today => '${data!['today']}';

  Timer? _tick;

  @override
  void initState() {
    super.initState();
    unawaited(_load().then((_) {
      if (!mounted || data == null) return;
      if (widget.add == 'work') WorkForm.open(context, this);
      if (widget.add == 'plan') PlanForm.open(context, this);
    }));
    // Owner 2026-12-21: an open Mesai (only Başlangıç) counts up live.
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && data != null && rows(week['work']).any(WorkFormat.isOpen)) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { loading = true; error = null; });
    try {
      final q = weekStart == null ? null : {'weekStart': weekStart!};
      final (st, b) = await widget.api.work('GET', 'week', query: q);
      if (st != 200) throw FormatException('${b['message'] ?? 'Mesai yüklenemedi.'}');
      final (st2, b2) = await widget.api.work('GET', 'schedule', query: {'weekStart': '${(b['week'] as Map)['weekStart']}'});
      if (!mounted) return;
      setState(() {
        data = b;
        weekStart = '${(b['week'] as Map)['weekStart']}';
        shared = st2 == 200 ? rows(b2['plans']) : const [];
      });
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = widget.api.cloudMode ? 'İnternet yok. Bu sayfa bu telefonda henüz yok.' : 'Laptop bağlantısı kurulamadı. Restoran Wi-Fi ağında olduğunuzu kontrol edin.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// Set when Nohut POS has not saved the last write yet; its text replaces
  /// the "✓ kaydedildi" one, which would not be true.
  String? _waiting;

  void _toast(String text) => ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text.startsWith('✓') ? _waiting ?? text : text), behavior: SnackBarBehavior.floating));

  /// The own record the last refused Mesai overlaps, to correct it instead.
  Json? clash;

  /// Giriş / Çıkış written here switch Varım like the card on Ana Sayfa.
  Future<void> _varim(Json body) async {
    if (body['action'] != 'work_save' || body['date'] != today || widget.api.cloud == null) return;
    final entering = '${body['end'] ?? ''}'.isEmpty;
    final wasOpen = rows(week['work']).any((x) => x['id'] == body['id'] && WorkFormat.isOpen(x));
    if (!entering && !wasOpen) return;
    try { await widget.api.cloud!.syncPresence(entering); } catch (_) {/* the switch on Ana Sayfa stays */}
  }

  /// Sends one write. Returns null on success, otherwise the message to show.
  Future<String?> _write(Json body) async {
    try {
      final rid = ids.forPayload(body);
      final (st, b) = await widget.api.work('POST', 'write', body: {'requestId': rid, ...body});
      clash = b['existing'] is Map ? Map<String, dynamic>.from(b['existing'] as Map) : null;
      if (st == 200) {
        ids.done(body);
        HapticFeedback.lightImpact();
        await _varim(body);
        await _load();
        // Cloud: the Nohut POS saves it within seconds; show it then.
        _waiting = b['queued'] == true ? '${b['message']}' : null;
        if (b['queued'] == true) {
          Future.delayed(const Duration(seconds: 8), () { if (mounted) _load(); });
        }
        return null;
      }
      if (st == 409 && b['error'] == 'overlap' && mounted) {
        final go = await showDialog<bool>(context: context, builder: (d) => AlertDialog(
          title: const Text('Çakışan kayıt'),
          content: Text('${b['message']}\n\nYine de kaydedilsin mi?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Kaydet')),
          ],
        ));
        return go == true ? await _write({...body, 'confirmOverlap': true}) : 'Kaydedilmedi.';
      }
      HapticFeedback.heavyImpact();
      if (st == 409) {
        ids.done(body);
        await _load();
      }
      return '${b['message'] ?? 'Kaydedilemedi.'}';
    } on FormatException catch (e) {
      return e.message;
    } catch (_) {
      // Unknown outcome: keep the request id, so pressing again is safe.
      return 'Bağlantı kesildi. Aynı bilgilerle tekrar deneyin; kayıt iki kez oluşmaz.';
    }
  }

  void _shiftWeek(int days) {
    if (weekStart == null) return;
    setState(() => weekStart = WorkFormat.addDays(weekStart!, days));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: widget.initialTab,
      child: Builder(builder: (context) => _MenuFollows(child: Scaffold(
        // Its own bar, not a floating button: that one covered "Haftalık
        // Mesailerimi Gönder" (owner 2026-12-22).
        bottomNavigationBar: data == null ? null : AnimatedBuilder(
          animation: DefaultTabController.of(context),
          builder: (context, _) => DefaultTabController.of(context).index != 0 ? const SizedBox.shrink() : _AddBar([
            (const ValueKey('add-work'), Icons.more_time, 'Mesai Ekle', () => WorkForm.open(context, this)),
            if (WorkFormat.addDays(weekStart!, 6).compareTo(today) >= 0)
              (const ValueKey('add-plan'), Icons.edit_calendar_outlined, 'Vardiya Ekle', () => PlanForm.open(context, this)),
          ])),
        appBar: AppBar(
          title: const Text('Mesai ve Maaşım'),
          actions: [
            IconButton(tooltip: 'Yenile', onPressed: loading ? null : _load, icon: const Icon(Icons.sync)),
          ],
          bottom: const TabBar(tabs: [
            Tab(icon: Icon(Icons.schedule_outlined), child: FittedBox(fit: BoxFit.scaleDown, child: Text('Mesai & Vardiya', maxLines: 1, softWrap: false))),
            Tab(icon: Icon(Icons.payments_outlined), child: FittedBox(fit: BoxFit.scaleDown, child: Text('Maaş', maxLines: 1, softWrap: false))),
          ]),
        ),
        body: data == null
            ? Center(child: loading
                ? const CircularProgressIndicator()
                : _ErrorState(message: error ?? 'Yüklenemedi.', onRetry: _load))
            : Column(children: [
                _WeekHeader(weekStart: weekStart!, today: today, loading: loading,
                    onPrev: () => _shiftWeek(-7), onNext: () => _shiftWeek(7)),
                if (error != null)
                  MaterialBanner(
                    backgroundColor: context.nohut.warningSoft,
                    content: Text(error!),
                    actions: [TextButton(onPressed: _load, child: const Text('Tekrar dene'))]),
                Expanded(child: TabBarView(children: [
                  _MesaiTab(state: this),
                  _MaasTab(state: this),
                ])),
              ]),
      ))),
    );
  }
}

/// The side menu lights the tab that is open (Mesai & Vardiya, Maaş).
class _MenuFollows extends StatefulWidget {
  const _MenuFollows({required this.child});
  final Widget child;
  @override
  State<_MenuFollows> createState() => _MenuFollowsState();
}

class _MenuFollowsState extends State<_MenuFollows> {
  TabController? _tabs;
  void _moved() {
    if (!_tabs!.indexIsChanging) DeskMenu.moved.value = 'work-${_tabs!.index}';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final now = DefaultTabController.of(context);
    if (now == _tabs) return;
    _tabs?.removeListener(_moved);
    _tabs = now..addListener(_moved);
  }

  @override
  void dispose() { _tabs?.removeListener(_moved); super.dispose(); }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _AddBar extends StatelessWidget {
  const _AddBar(this.buttons);
  final List<(Key, IconData, String, VoidCallback)> buttons;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: context.nohut.card, border: Border(top: BorderSide(color: context.nohut.outline))),
    child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 10), child: SizedBox(height: 50,
      child: Row(spacing: 10, children: [for (final (key, icon, label, onPressed) in buttons) Expanded(child: FilledButton.tonalIcon(key: key,
          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
          onPressed: onPressed, icon: Icon(icon), label: FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1))))])))));
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.cloud_off_outlined, size: 40, color: context.nohut.muted),
      const SizedBox(height: 12),
      Text(message, textAlign: TextAlign.center),
      const SizedBox(height: 12),
      FilledButton.tonal(onPressed: onRetry, child: const Text('Tekrar dene')),
    ]),
  );
}

class _WeekHeader extends StatelessWidget {
  const _WeekHeader({required this.weekStart, required this.today, required this.loading, required this.onPrev, required this.onNext});
  final String weekStart, today;
  final bool loading;
  final VoidCallback onPrev, onNext;
  // Owner 2026-12-21: swipe the week bar left/right to move between weeks
  // (the page body keeps its own swipe for the Mesai/Vardiya/Maaş tabs).
  @override
  Widget build(BuildContext context) => GestureDetector(
    key: const ValueKey('work-week-swipe'),
    behavior: HitTestBehavior.opaque,
    onHorizontalDragEnd: loading ? null : (d) {
      final v = d.primaryVelocity ?? 0;
      if (v > 200) onPrev();
      if (v < -200) onNext();
    },
    child: Material(
    color: context.nohut.card,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(children: [
        IconButton(tooltip: 'Önceki hafta', onPressed: loading ? null : onPrev, icon: const Icon(Icons.chevron_left)),
        Expanded(child: Text([if (weekName(weekStart, WorkFormat.mondayOf(today)) case final n when n.isNotEmpty) n, weekRange(weekStart)].join(' · '),
            textAlign: TextAlign.center, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: context.nohut.heading))),
        IconButton(tooltip: 'Sonraki hafta', onPressed: loading ? null : onNext, icon: const Icon(Icons.chevron_right)),
      ]),
    ),
  ));
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, {this.icon});
  final String label, value;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => NohutMetric(label: label, value: value, icon: icon);
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => NohutPill(text, tone: NohutPill.toneFor(text));
}

// ------------------------------------------------------------------ Mesai

String _planLabel(Json p) => p['dayOff'] == true ? 'İzinli' : ltrText('${p['start']}–${p['end']}${p['endsNextDay'] == true ? ' (+1)' : ''}');

int _planMinutes(Json p) {
  if (p['dayOff'] == true) return 0;
  final (a, b) = planSpan(p);
  return (b.difference(a).inMinutes - ((p['breakMinutes'] as num?)?.toInt() ?? 0)).clamp(0, 2880);
}

/// The own week as bars: what was worked over what is planned.
List<WeekDay> _weekDays(Json w, List<String> days) => [for (final d in days) () {
  final plans = [for (final p in rows(w['plans'])) if (p['date'] == d) p];
  final work = [for (final x in rows(w['work'])) if (x['date'] == d && x['voided'] != true) x];
  final on = plans.where((p) => p['dayOff'] != true);
  return WeekDay(d, planned: plans.fold(0, (n, p) => n + _planMinutes(p)),
    worked: work.fold(0, (n, x) => n + (WorkFormat.isOpen(x) ? WorkFormat.liveMinutes(x) : (x['minutes'] as num?)?.toInt() ?? 0)),
    from: work.isNotEmpty ? '${work.first['from']}' : on.isEmpty ? null : '${on.first['start']}', off: work.isEmpty && on.isEmpty && plans.isNotEmpty);
}()];

class _MesaiTab extends StatelessWidget {
  const _MesaiTab({required this.state});
  final _WorkPageState state;

  @override
  Widget build(BuildContext context) {
    final w = state.week, st = Map<String, dynamic>.from(w['status'] as Map);
    final work = rows(w['work']);
    final status = '${st['status']}';
    final sendable = status != 'Gönderildi' && status != 'Çalışma yok';
    final hasWork = work.any((x) => x['voided'] != true);
    final days = [for (var i = 0; i < 7; i++) WorkFormat.addDays('${w['weekStart']}', i)];
    final planned = (w['plannedMinutes'] as num?)?.toInt() ?? 0;
    final minutes = ((st['closedMinutes'] ?? st['minutes']) as int? ?? 0) + work.where(WorkFormat.isOpen).fold<int>(0, (a, x) => a + WorkFormat.liveMinutes(x));
    final plans = rows(w['plans']), canPlan = days.last.compareTo(state.today) >= 0;
    // Each day once: what was worked with its plan below; ahead, the plan.
    final list = <Widget>[];
    for (final d in days) {
      final done = d.compareTo(state.today) < 0, late = d.compareTo(state.today) > 0;
      final ofDay = [for (final p in plans) if (p['date'] == d) p], first = d == days.first;
      final plan = ofDay.map(_planLabel).join(' · ');
      final add = Padding(padding: const EdgeInsets.all(12), child: Icon(Icons.add_circle_outline, color: context.nohut.muted));
      for (final x in work.where((x) => x['date'] == d)) {
        list.add(_WorkTile(state: state, x: x, first: first, plan: done ? plan : ''));
      }
      if (!late && !work.any((x) => x['date'] == d)) {
        list.add(WeekRow(key: ValueKey('work-day-$d'), date: d, today: d == state.today, first: first, quiet: true,
          title: 'Kayıt yok', sub: done && plan.isNotEmpty ? 'Plan $plan' : null, trailing: add, onTap: () => WorkForm.open(context, state, date: d)));
      }
      if (!done) for (final p in ofDay) { list.add(_PlanTile(state: state, p: p, first: first && late)); }
      if (late && ofDay.isEmpty) {
        list.add(WeekRow(key: ValueKey('plan-day-$d'), date: d, today: false, first: first, quiet: true, title: 'Plan yok',
          trailing: add, onTap: () => PlanForm.open(context, state, newDate: d)));
      }
    }
    final send = <Widget>[
      if (hasWork && !sendable) _SentCard(at: st['submittedAt'] == null ? '' : _stamp('${st['submittedAt']}')),
      if (hasWork && !sendable) OutlinedButton.icon(
          key: const ValueKey('week-update'),
          icon: const Icon(Icons.edit_outlined), label: const Text('Mesaiyi Güncelle'),
          onPressed: () => _pickToEdit(context, work)),
      if (hasWork && status == 'Değişti') Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(
          'Gönderdikten sonra saatleriniz değişti. Yöneticinizin yeni saatleri görmesi için güncelleyin.',
          style: TextStyle(color: context.nohut.warning, fontWeight: FontWeight.w600))),
      if (sendable && hasWork)
        FilledButton.icon(
          key: const ValueKey('week-send'),
          icon: Icon(status == 'Değişti' ? Icons.sync : Icons.send_outlined),
          label: Text(status == 'Değişti' ? 'Mesaiyi Güncelle' : 'Haftalık Mesailerimi Gönder'),
          onPressed: () => _submit(context, noWork: false, update: status == 'Değişti')),
      if (sendable && !hasWork)
        OutlinedButton(onPressed: () => _submit(context, noWork: true), child: const Text('Bu hafta çalışmadım')),
      const SizedBox(height: 8),
      Text('Gönderim bilgilendirmedir, onay beklemez. Gönderdikten sonra da düzeltme yapabilirsiniz.',
          style: TextStyle(color: context.nohut.muted, fontSize: 12)),
    ];
    return RefreshIndicator(
      onRefresh: state._load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 20), children: [
        WeekPanel(key: const ValueKey('mesai-panel'), title: 'Çalışılan', value: WorkFormat.hours(minutes), badge: _StatusChip(status),
          side: ['Plan ${WorkFormat.hours(planned)}', '${st['daysWorked'] ?? 0} gün'],
          progress: planned == 0 ? null : minutes / planned,
          note: st['submittedAt'] == null ? null : 'gönderim: ${_stamp('${st['submittedAt']}')}',
          bars: WeekBars(onDark: true, today: state.today, color: weekBright[0], days: _weekDays(w, days),
            onTap: (d) {
              final x = work.where((x) => x['date'] == d && x['voided'] != true).firstOrNull;
              if (x != null) { _WorkTile(state: state, x: x)._details(context); }
              else if (d.compareTo(state.today) <= 0) { WorkForm.open(context, state, date: d); }
              else {
                final p = plans.where((p) => p['date'] == d).firstOrNull;
                if (p?['locked'] != true) PlanForm.open(context, state, existing: p, newDate: d);
              }
            }),
          footer: !canPlan ? null : InkWell(key: const ValueKey('plan-copy'), onTap: () => _copy(context), child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12), child: Row(children: [
              Icon(Icons.copy_all_outlined, size: 20, color: weekGold), SizedBox(width: 10),
              Expanded(child: Text('Geçen haftayı kopyala', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white))),
              Icon(Icons.chevron_right, color: weekSoft),
            ])))),
        const SizedBox(height: 14),
        // On a phone right under the panel, so it is seen without scrolling.
        if (!isDesk(context)) ...[...send, const SizedBox(height: 14)],
        ...failedWrites(context, w, plans: false, onFix: (f) => WorkForm.open(context, state,
            existing: Map<String, dynamic>.from(f['existing'] as Map), start: '${f['start']}', end: '${f['end'] ?? ''}')),
        ...failedWrites(context, w, plans: true),
        DeskSplit(leftFlex: 3, rightFlex: 2, left: [Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: Column(children: list))], right: [
        if (isDesk(context)) ...send,
        const NohutSection('Ekip programı'),
        if (state.shared.isEmpty) Text('Bu hafta plan yok.', style: TextStyle(color: context.nohut.muted))
        else Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: Column(children: [
          for (final (i, d) in days.where((d) => state.shared.any((p) => p['date'] == d)).indexed) _teamDay(context, d, first: i == 0)])),
        ]),
      ]),
    );
  }

  Future<void> _copy(BuildContext context) async {
    final err = await state._write({'action': 'plan_copy_week',
      'fromWeekStart': WorkFormat.addDays(state.weekStart!, -7), 'toWeekStart': state.weekStart});
    state._toast(err ?? '✓ Geçen haftanın vardiyaları kopyalandı.');
  }

  /// Everybody of one day, each in their own colour.
  Widget _teamDay(BuildContext context, String d, {required bool first}) {
    final nc = context.nohut, dark = Theme.of(context).brightness == Brightness.dark;
    final names = [for (final p in state.shared) '${p['employeeName']}'].toSet().toList();
    return Container(key: ValueKey('plan-team-$d'), padding: const EdgeInsetsDirectional.fromSTEB(13, 7, 12, 7),
      decoration: BoxDecoration(border: Border(top: first ? BorderSide.none : BorderSide(color: nc.outline))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        DateSquare(d, today: d == state.today), const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final p in state.shared.where((p) => p['date'] == d)) () {
            final off = p['dayOff'] == true, i = p['colour'] is int ? p['colour'] as int : names.indexOf('${p['employeeName']}');
            final color = weekSolid[i % weekSolid.length], ink = off ? nc.muted : dark ? Color.lerp(color, Colors.white, .5)! : color;
            return Container(margin: const EdgeInsets.symmetric(vertical: 3), padding: const EdgeInsetsDirectional.fromSTEB(10, 7, 10, 7),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), color: off ? nc.outline.withValues(alpha: .3) : color.withValues(alpha: dark ? .28 : .14)),
              child: Row(children: [
                Container(width: 9, height: 9, decoration: BoxDecoration(shape: BoxShape.circle, color: color)), const SizedBox(width: 9),
                Expanded(child: Text('${'${p['employeeName']}'.replaceAll('¦', '|')}¦', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: nc.ink))),
                const SizedBox(width: 8),
                Text(_planLabel(p), style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: ink)),
              ]));
          }(),
        ])),
      ]));
  }

  static String _stamp(String iso) {
    final t = DateTime.tryParse(iso)?.toUtc().add(const Duration(hours: 3));
    if (t == null) return '';
    return '${t.day.toString().padLeft(2, '0')}.${t.month.toString().padLeft(2, '0')} '
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  /// The week is already sent: correct a day; the button then sends it again.
  Future<void> _pickToEdit(BuildContext context, List<Json> work) async {
    final x = await showModalBottomSheet<Json>(context: context, showDragHandle: true, isScrollControlled: true,
      builder: (sheet) => SafeArea(child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(12, 0, 12, 16), children: [
        Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 8), child: Text('Hangi mesai değişecek?',
            style: Theme.of(sheet).textTheme.titleLarge)),
        for (final x in work.where((x) => x['editable'] == true))
          ListTile(leading: const Icon(Icons.edit_outlined), title: Text(WorkFormat.day('${x['date']}')),
              trailing: Text('${x['from']}–${x['to'] ?? '…'}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              onTap: () => Navigator.pop(sheet, x)),
        ListTile(leading: const Icon(Icons.more_time), title: const Text('Eksik gün ekle'),
            onTap: () => Navigator.pop(sheet, <String, dynamic>{})),
      ])));
    if (x == null || !context.mounted) return;
    await WorkForm.open(context, state, existing: x.isEmpty ? null : x);
  }

  Future<void> _submit(BuildContext context, {required bool noWork, bool update = false}) async {
    final go = await showDialog<bool>(context: context, builder: (d) => AlertDialog(
      title: Text(noWork ? 'Çalışmadığınızı bildirin' : update ? 'Mesaiyi güncelle' : 'Haftalık mesai'),
      content: Text(noWork ? 'Bu hafta çalışmadığınız yöneticinize bildirilsin mi?'
          : update ? 'Değişen saatler yöneticinize yeniden gönderilsin mi?'
          : 'Bu haftanın mesaileri yöneticinize gönderilsin mi?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Vazgeç')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Gönder')),
      ],
    ));
    if (go != true) return;
    final err = await state._write({'action': 'week_submit', 'weekStart': state.weekStart, if (noWork) 'noWork': true});
    state._toast(err ?? (noWork ? '✓ Bildirildi.' : update ? '✓ Mesai güncellendi.' : '✓ Haftalık mesai gönderildi.'));
  }
}

class _WorkTile extends StatelessWidget {
  const _WorkTile({required this.state, required this.x, this.first = false, this.plan = ''});
  final _WorkPageState state;
  final Json x;
  final bool first;
  /// The plan of a day that is over, shown under the hours.
  final String plan;
  @override
  Widget build(BuildContext context) {
    final voided = x['voided'] == true, open = WorkFormat.isOpen(x);
    final details = [
      if ((x['breakMinutes'] ?? 0) != 0) 'Geçmiş kayıt kesintisi ${x['breakMinutes']} dk',
      if (plan.isNotEmpty) 'Plan $plan',
      if (open) 'devam ediyor',
      if (x['local'] == true) 'İnternet bekleniyor' else if (x['waiting'] == true) 'Nohut POS bekleniyor',
      if ('${x['note'] ?? ''}'.isNotEmpty) '${x['note']}',
      if (voided) 'iptal: ${x['voidReason']}',
      if (rows(x['corrections']).isNotEmpty) '${rows(x['corrections']).length} değişiklik',
    ].join(' · ');
    return WeekRow(key: ValueKey('work-row-${x['id']}'), date: '${x['date']}', today: x['date'] == state.today, first: first,
      title: ltrText('${x['from']}–${x['to'] ?? '…'}'), sub: details, struck: voided, quiet: voided,
      value: voided ? null : WorkFormat.hours(open ? WorkFormat.liveMinutes(x) : x['minutes']),
      edge: voided ? null : open ? NohutStyle.gold : weekSolid[0],
      trailing: x['editable'] == true ? PopupMenuButton<String>(
        tooltip: tr('İşlemler'),
        onSelected: (v) => v == 'edit' ? WorkForm.open(context, state, existing: x) : _void(context),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'edit', child: Text('Düzenle')),
          PopupMenuItem(value: 'void', child: Text('İptal et')),
        ]) : null,
      onTap: () => _details(context),
    );
  }

  /// Owner 2026-12-22: tap a Mesai to see it, then change or cancel it.
  Future<void> _details(BuildContext context) async {
    final open = WorkFormat.isOpen(x), can = x['editable'] == true;
    final what = await showModalBottomSheet<String>(context: context, showDragHandle: true, isScrollControlled: true,
      builder: (sheet) {
        Widget line(IconData icon, String label, String value) => Padding(padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 20, color: sheet.nohut.muted), const SizedBox(width: 12),
            SizedBox(width: 104, child: Text(label, style: TextStyle(color: sheet.nohut.muted))),
            Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w700))),
          ]));
        return SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(WorkFormat.day('${x['date']}'), key: const ValueKey('work-details'), style: Theme.of(sheet).textTheme.headlineSmall),
            const SizedBox(height: 8),
            line(Icons.login, 'Başlangıç', '${x['from']}'),
            line(Icons.logout, 'Bitiş', open ? 'Devam ediyor' : '${x['to'] ?? '—'}'),
            line(Icons.timer_outlined, 'Süre', WorkFormat.hours(open ? WorkFormat.liveMinutes(x) : x['minutes'])),
            if ((x['breakMinutes'] ?? 0) != 0) line(Icons.free_breakfast_outlined, 'Kesinti', '${x['breakMinutes']} dk'),
            if ('${x['note'] ?? ''}'.isNotEmpty) line(Icons.notes, 'Not', '${x['note']}'),
            line(Icons.sync, 'Durum', x['voided'] == true ? 'İptal edildi: ${x['voidReason'] ?? ''}'
                : x['local'] == true ? 'Bu telefonda bekliyor, internet gelince gönderilir' : x['waiting'] == true ? 'Alındı, Nohut POS açılınca yazılır' : 'Kaydedildi'),
            if (can) ...[
              const SizedBox(height: 12),
              FilledButton.icon(key: const ValueKey('work-edit'), onPressed: () => Navigator.pop(sheet, 'edit'),
                  icon: const Icon(Icons.edit_outlined), label: const Text('Düzenle')),
              const SizedBox(height: 8),
              OutlinedButton.icon(onPressed: () => Navigator.pop(sheet, 'void'),
                  icon: const Icon(Icons.delete_outline), label: const Text('İptal et')),
            ],
          ])));
      });
    if (!context.mounted) return;
    if (what == 'edit') await WorkForm.open(context, state, existing: x);
    if (what == 'void' && context.mounted) await _void(context);
  }

  Future<void> _void(BuildContext context) async {
    final reason = TextEditingController();
    final go = await showDialog<bool>(context: context, builder: (d) => AlertDialog(
      title: const Text('Mesai kaydını iptal et'),
      content: TextField(controller: reason, autofocus: true, maxLength: 200,
          decoration: const InputDecoration(labelText: 'İptal nedeni')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Vazgeç')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('İptal et')),
      ],
    ));
    final why = reason.text.trim();
    reason.dispose();
    if (go != true) return;
    if (why.isEmpty) return state._toast('İptal nedeni gerekli.');
    final err = await state._write({'action': 'work_void', 'id': x['id'], 'expectedUpdatedAt': x['updatedAt'], 'reason': why});
    state._toast(err ?? '✓ Kayıt iptal edildi.');
  }
}

/// Add or edit one actual-hours record (past or today only).
class WorkForm {
  /// [start] / [end] replace the times of [existing] in the form.
  static Future<void> open(BuildContext context, _WorkPageState state, {Json? existing, String? date, String? start, String? end}) =>
      _open(context, state, existing, date, start, end);

  static Future<void> _open(BuildContext context, _WorkPageState state, Json? existing, String? newDate, String? newStart, String? newEnd) async {
    final today = state.today, ws = state.weekStart!;
    Json? clash;
    final lastDay = WorkFormat.addDays(ws, 6);
    var date = '${existing?['date'] ?? newDate ?? (today.compareTo(lastDay) > 0 ? lastDay : today.compareTo(ws) < 0 ? ws : today)}';
    var start = WorkFormat.parseHm(newStart ?? existing?['from']);
    var end = WorkFormat.parseHm(newEnd ?? existing?['to']);
    final note = TextEditingController(text: '${existing?['note'] ?? ''}');
    String? error;
    var busy = false;
    await showModalBottomSheet<void>(
      context: context, isScrollControlled: true, showDragHandle: true,
      builder: (sheet) => StatefulBuilder(builder: (sheet, set) {
        Future<void> pickTime(bool isStart) async {
          final t = await showTimePicker(context: sheet, initialTime: (isStart ? start : end) ?? const TimeOfDay(hour: 10, minute: 0),
              builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!));
          if (t != null) set(() => isStart ? start = t : end = t);
        }
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(sheet).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(existing == null ? 'Mesai Ekle' : 'Mesaiyi Düzenle', style: Theme.of(sheet).textTheme.headlineSmall),
            if (existing != null) Text('Kayıtlı: ${existing!['from']}–${existing!['to'] ?? '…'}', style: TextStyle(color: sheet.nohut.muted)),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.event_outlined), label: Text(WorkFormat.day(date)),
              onPressed: () async {
                final d = await showDatePicker(context: sheet, initialDate: WorkFormat.parse(date),
                    firstDate: WorkFormat.parse(today).subtract(const Duration(days: 62)), lastDate: WorkFormat.parse(today));
                if (d != null) set(() => date = WorkFormat.iso(d));
              }),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => pickTime(true),
                  child: Text(start == null ? 'Başlangıç' : 'Başlangıç ${WorkFormat.hm(start!)}'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton(onPressed: () => pickTime(false),
                  child: Text(end == null ? (date == today ? 'Bitiş (sonra)' : 'Bitiş') : 'Bitiş ${WorkFormat.hm(end!)}'))),
            ]),
            if (date == today && end == null)
              Padding(padding: const EdgeInsets.only(top: 6), child: Text(
                  'Bugün için yalnızca Başlangıç yeterli; çıkarken Bitiş saatini eklersiniz.',
                  style: TextStyle(fontSize: 12, color: sheet.nohut.muted))),
            const SizedBox(height: 12),
            TextField(controller: note, maxLength: 200, decoration: const InputDecoration(labelText: 'Not (isteğe bağlı)')),
            if (error != null) Text(error!, style: TextStyle(color: Theme.of(sheet).colorScheme.error)),
            if (clash != null) TextButton.icon(
              key: const ValueKey('work-fix-existing'),
              icon: const Icon(Icons.edit_outlined),
              label: Text('Kayıtlı ${clash!['from']}–${clash!['to'] ?? '…'} mesaisini bu saatlere çevir'),
              onPressed: busy ? null : () => set(() { existing = clash; clash = null; error = null; })),
            const SizedBox(height: 8),
            FilledButton(onPressed: busy ? null : () async {
              if (start == null) return set(() => error = 'Başlangıç saatini seçin.');
              if (end == null && date != today) return set(() => error = 'Geçmiş gün için bitiş saatini de seçin.');
              set(() { busy = true; error = null; });
              final err = await state._write({
                'action': 'work_save',
                if (existing != null) ...{'id': existing!['id'], 'expectedUpdatedAt': existing!['updatedAt']},
                'date': date, 'start': WorkFormat.hm(start!), 'end': end == null ? null : WorkFormat.hm(end!),
                'breakMinutes': existing?['breakMinutes'] ?? 0, 'note': note.text.trim(),
              });
              if (err == null) {
                if (sheet.mounted) Navigator.pop(sheet);
                state._toast(end == null ? '✓ Mesai başladı. Çıkarken Bitiş saatini ekleyin.' : '✓ Mesai kaydedildi.');
              } else {
                set(() { busy = false; error = err; clash = existing == null ? state.clash : null; });
              }
            }, child: busy ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Kaydet')),
          ]),
        );
      }),
    );
    note.dispose();
  }
}

class _SentCard extends StatelessWidget {
  const _SentCard({required this.at});
  final String at;
  @override
  Widget build(BuildContext context) => Card(
    key: const ValueKey('week-sent'), margin: const EdgeInsets.only(bottom: 8), color: context.nohut.successSoft,
    child: ListTile(leading: Icon(Icons.check_circle, color: context.nohut.success),
      title: const Text('Haftalık mesai gönderildi', style: TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(at.isEmpty ? 'Yöneticiniz görebilir.' : '$at · Yöneticiniz görebilir.')));
}

/// Writes Nohut POS refused, with its reason, until they are written again.
List<Widget> failedWrites(BuildContext context, Json week, {required bool plans, void Function(Json f)? onFix}) => [
  for (final f in rows(week['failed']).where((f) => '${f['action']}'.startsWith('plan') == plans))
    Card(color: context.nohut.dangerSoft, margin: const EdgeInsets.only(bottom: 8), child: ListTile(
      leading: Icon(Icons.error_outline, color: context.nohut.danger),
      title: Text('${WorkFormat.failedTitle(f)} kaydedilmedi', style: const TextStyle(fontWeight: FontWeight.w600)),
      onTap: f['existing'] is Map && onFix != null ? () => onFix(f) : null,
      trailing: f['existing'] is Map && onFix != null ? const Icon(Icons.edit_outlined) : null,
      subtitle: Text(f['existing'] is Map
          ? 'Bu gün için ${(f['existing'] as Map)['from']}–${(f['existing'] as Map)['to'] ?? '…'} kayıtlı. Düzeltmek için dokunun.'
          : '${WorkFormat.failedWhy(f)} Tekrar girin.'))),
];

// ---------------------------------------------------------------- Vardiya

/// One planned shift ahead, with its own menu.
class _PlanTile extends StatelessWidget {
  const _PlanTile({required this.state, required this.p, required this.first});
  final _WorkPageState state;
  final Json p;
  final bool first;
  @override
  Widget build(BuildContext context) {
    final off = p['dayOff'] == true, can = p['locked'] != true;
    return WeekRow(key: ValueKey('plan-row-${p['id']}'), date: '${p['date']}', today: p['date'] == state.today, first: first,
      title: off ? 'İzinli' : 'Plan ${_planLabel(p)}', quiet: off, edge: off ? null : weekSolid[0].withValues(alpha: .4),
      value: off ? null : WorkFormat.hours(_planMinutes(p)), soft: true,
      sub: [if (p['local'] == true) 'İnternet bekleniyor' else if (p['waiting'] == true) 'Nohut POS bekleniyor', if ('${p['note'] ?? ''}'.isNotEmpty) '${p['note']}'].join(' · '),
      onTap: can ? () => PlanForm.open(context, state, existing: p) : null,
      trailing: can ? PopupMenuButton<String>(
        tooltip: tr('İşlemler'),
        onSelected: (v) => v == 'edit' ? PlanForm.open(context, state, existing: p) : _cancel(context, p),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'edit', child: Text('Düzenle')),
          PopupMenuItem(value: 'cancel', child: Text('Sil')),
        ]) : null);
  }

  Future<void> _cancel(BuildContext context, Json p) async {
    final go = await showDialog<bool>(context: context, builder: (d) => AlertDialog(
      title: const Text('Vardiyayı sil'),
      content: Text('${WorkFormat.day('${p['date']}')} vardiyası silinsin mi?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Vazgeç')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Sil')),
      ],
    ));
    if (go != true) return;
    final err = await state._write({'action': 'plan_cancel', 'id': p['id'], 'expectedUpdatedAt': p['updatedAt']});
    state._toast(err ?? '✓ Vardiya silindi.');
  }
}

class PlanForm {
  static Future<void> open(BuildContext context, _WorkPageState state, {Json? existing, String? newDate}) async {
    final today = state.today, ws = state.weekStart!;
    var date = '${existing?['date'] ?? newDate ?? (today.compareTo(ws) > 0 ? today : ws)}';
    var start = WorkFormat.parseHm(existing?['start']);
    var end = WorkFormat.parseHm(existing?['end']);
    var dayOff = existing?['dayOff'] == true;
    var repeat = 0;
    final note = TextEditingController(text: '${existing?['note'] ?? ''}');
    String? error;
    var busy = false;
    final cloud = state.widget.api.cloud;
    await showModalBottomSheet<void>(
      context: context, isScrollControlled: true, showDragHandle: true,
      builder: (sheet) => StatefulBuilder(builder: (sheet, set) {
        Future<void> pickTime(bool isStart) async {
          final t = await showTimePicker(context: sheet, initialTime: (isStart ? start : end) ?? const TimeOfDay(hour: 10, minute: 0),
              builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!));
          if (t != null) set(() => isStart ? start = t : end = t);
        }
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(sheet).bottom),
          child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(existing == null ? 'Vardiya Ekle' : 'Vardiyayı Düzenle', style: Theme.of(sheet).textTheme.headlineSmall),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.event_outlined), label: Text(WorkFormat.day(date)),
              onPressed: () async {
                final d = await showDatePicker(context: sheet, initialDate: WorkFormat.parse(date),
                    firstDate: WorkFormat.parse(today), lastDate: WorkFormat.parse(today).add(const Duration(days: 120)));
                if (d != null) set(() => date = WorkFormat.iso(d));
              }),
            if (cloud != null) TeamScope(link: cloud, builder: (_, team) => ColleaguesOn(weeks: team, days: [date], others: (p) => !p.me)),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('İzinli'), value: dayOff,
                onChanged: (v) => set(() => dayOff = v)),
            if (!dayOff) Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => pickTime(true),
                  child: Text(start == null ? 'Başlangıç' : 'Başlangıç ${WorkFormat.hm(start!)}'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton(onPressed: () => pickTime(false),
                  child: Text(end == null ? 'Bitiş' : 'Bitiş ${WorkFormat.hm(end!)}'))),
            ]),
            if (existing == null) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: repeat,
                decoration: const InputDecoration(labelText: 'Tekrarla'),
                items: [for (var i = 0; i <= 8; i++)
                  DropdownMenuItem(value: i, child: Text(i == 0 ? 'Tekrarlama' : '$i hafta daha'))],
                onChanged: (v) => set(() => repeat = v ?? 0)),
            ],
            const SizedBox(height: 12),
            TextField(controller: note, maxLength: 200, decoration: const InputDecoration(labelText: 'Not (isteğe bağlı)')),
            if (error != null) Text(error!, style: TextStyle(color: Theme.of(sheet).colorScheme.error)),
            const SizedBox(height: 8),
            FilledButton(onPressed: busy ? null : () async {
              if (!dayOff && (start == null || end == null)) return set(() => error = 'Başlangıç ve bitiş saatini seçin.');
              set(() { busy = true; error = null; });
              final err = await state._write({
                'action': 'plan_save',
                if (existing != null) ...{'id': existing['id'], 'expectedUpdatedAt': existing['updatedAt']}
                else 'repeatWeeks': repeat,
                'date': date, 'dayOff': dayOff,
                'start': dayOff ? '' : WorkFormat.hm(start!), 'end': dayOff ? '' : WorkFormat.hm(end!),
                'breakMinutes': dayOff ? 0 : (existing?['breakMinutes'] ?? 0), 'note': note.text.trim(),
              });
              if (err == null) {
                if (sheet.mounted) Navigator.pop(sheet);
                state._toast('✓ Vardiya kaydedildi.');
              } else {
                set(() { busy = false; error = err; });
              }
            }, child: busy ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Kaydet')),
          ])),
        );
      }),
    );
    note.dispose();
  }
}

// ------------------------------------------------------------------- Maaş

class _MaasTab extends StatelessWidget {
  const _MaasTab({required this.state});
  final _WorkPageState state;
  @override
  Widget build(BuildContext context) {
    final w = state.week;
    final emp = Map<String, dynamic>.from(w['employee'] as Map);
    final pay = w['pay'] is Map ? Map<String, dynamic>.from(w['pay'] as Map) : null;
    final payments = rows(w['payments']);
    if (pay == null) {
      return Center(child: Text('Maaş bilgisi gösterilemiyor.', style: TextStyle(color: context.nohut.muted)));
    }
    if (pay['payrollEligible'] == false) {
      return Padding(padding: EdgeInsets.all(24), child: Text(
          'Haftalık maaş bordrosuna dahil değilsiniz. Mesai kayıtlarınız yine de tutulur.',
          textAlign: TextAlign.center, style: TextStyle(color: context.nohut.muted)));
    }
    String m(Object? c) => c is int ? money(c) : '—';
    final rate = emp['payRateCents'];
    return RefreshIndicator(
      onRefresh: state._load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          _StatusChip('${pay['financialStatus'] ?? '—'}'),
          if (pay['lastPaidOn'] != null)
            Text('son ödeme: ${WorkFormat.day('${pay['lastPaidOn']}')}', style: TextStyle(color: context.nohut.muted)),
        ]),
        const SizedBox(height: 12),
        NohutMetric(label: 'Kalan', value: m(pay['remainingCents']), icon: Icons.account_balance_wallet_outlined,
            emphasis: true, caption: 'Bu hafta için ödenmesi gereken'),
        const SizedBox(height: 10),
        NohutMetricGrid(children: [
          _Stat('Kazanılan', m(pay['earnedCents']), icon: Icons.trending_up),
          _Stat('Ödenen', money(pay['paidCents'] is int ? pay['paidCents'] as int : 0), icon: Icons.check_circle_outline),
          _Stat(emp['payType'] == 'Haftalık Sabit' ? 'Haftalık ücret' : 'Saatlik ücret',
              rate is int ? money(rate) : 'Henüz belirlenmedi', icon: Icons.sell_outlined),
          _Stat('Çalışma süresi', WorkFormat.hours(pay['minutes'] ?? (w['status'] as Map?)?['minutes']),
              icon: Icons.timer_outlined),
        ]),
        if (pay['overdue'] == true) Padding(padding: EdgeInsets.only(top: 10),
            child: Text('Ödeme günü geçti.', style: TextStyle(color: context.nohut.danger))),
        // Also after the payment day (owner 2026-12-22), whole or in part.
        if (state.widget.api.cloudMode && pay['remainingCents'] is int && pay['remainingCents'] as int > 0)
          Padding(padding: const EdgeInsets.only(top: 12), child: Row(children: [
            Expanded(child: OutlinedButton(key: const ValueKey('pay-part'), onPressed: () => state._received(true), child: const Text('Kısmi aldım'))),
            const SizedBox(width: 10),
            Expanded(child: FilledButton(key: const ValueKey('pay-all'), onPressed: () => state._received(false), child: const Text('Maaşımı aldım'))),
          ])),
        if (state.widget.api.cloudMode) Padding(padding: const EdgeInsets.only(top: 12), child: OutlinedButton.icon(key: const ValueKey('open-slip'),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PaySlipPage(link: state.widget.api.cloud!, week: state.weekStart))),
            icon: const Icon(Icons.picture_as_pdf_outlined), label: const Text('Maaş Fişi · PDF indir'))),
        const NohutSection('Ödeme geçmişim'),
        if (payments.isEmpty) Padding(padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('Bu hafta için ödeme kaydı yok.', style: TextStyle(color: context.nohut.muted))),
        for (final p in payments)
          ListTile(contentPadding: EdgeInsets.zero,
            leading: Icon(p['reverses'] != null ? Icons.undo : Icons.payments_outlined, color: context.nohut.heading),
            title: Text('${p['kind']} · ${p['method']}'),
            subtitle: Text([WorkFormat.day('${p['paidOn']}'), if (p['local'] == true) 'İnternet bekleniyor' else if (p['waiting'] == true) 'POS bekleniyor'].join(' · ')),
            trailing: Text(p['amountCents'] is int ? money(p['amountCents'] as int) : '—',
                style: const TextStyle(fontWeight: FontWeight.w700))),
        const SizedBox(height: 12),
        Text('Yalnızca kendi ücret ve ödemelerinizi görürsünüz.',
            style: TextStyle(color: context.nohut.muted, fontSize: 12)),
      ]),
    );
  }
}
