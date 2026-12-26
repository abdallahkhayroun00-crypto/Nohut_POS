/// The warnings of the APK without internet (owner 2026-12-26 "but do
/// warning"): how old the page is, what still waits on this phone, and what
/// was refused after it was sent.
library;

import 'dart:async';

import 'tr.dart';
import 'cloud_link.dart' show CloudLink;
import 'cloud_work.dart' show cloudWork;
import 'offline.dart';
import 'owner_api.dart' show OwnerApi;
import 'pos_api.dart' show money;
import 'style.dart';
import 'work_page.dart' show WorkFormat;

/// "12:05", or with the day when it is not from today.
String copyTime(DateTime at, [DateTime? now]) {
  final i = at.toUtc().add(const Duration(hours: 3)).toIso8601String(), day = i.substring(0, 10), hm = i.substring(11, 16);
  return day == istanbulToday(now) ? hm : '${WorkFormat.day(day)} $hm';
}

/// What one kept record is, in the person's words.
(String, String) outTitle(OutItem x) {
  final p = x.payload;
  if (x.kind == OutItem.claim) return ('Dükkan için', '${p['p_what']} · ${money((p['p_amount'] as num).toInt())}');
  if (x.action == 'pay_received') return ('${p['kind'] == 'Avans' ? 'Avans' : 'Maaş'} aldım', '${WorkFormat.day('${p['paidOn']}')} · ${money((p['amountCents'] as num).toInt())}');
  return (WorkFormat.failedTitle(p), '');
}

class WithOffline extends StatefulWidget {
  const WithOffline({super.key, required this.link, required this.child});
  final CloudLink link;
  final Widget child;
  @override
  State<WithOffline> createState() => _WithOfflineState();
}

class _WithOfflineState extends State<WithOffline> {
  CloudLink get link => widget.link;
  late final _all = Listenable.merge([link.offline, link.copyAt, link.outboxChanged]);
  bool _open = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: _all, builder: (context, _) {
    final box = link.outbox, offline = link.offline.value, wait = box.waitingCount, failed = box.failed;
    final bar = link.copies != null && (offline || wait > 0 || failed.isNotEmpty);
    final at = link.copyAt.value, red = failed.isNotEmpty;
    final colors = NohutStyle.theme.colorScheme;
    final back = red ? colors.errorContainer : const Color(0xffFFE9B8), ink = red ? colors.onErrorContainer : const Color(0xff4A3300);
    TextStyle text(FontWeight w, double size) => TextStyle(color: ink, fontWeight: w, fontSize: size, height: 1.25);
    final rows = [...failed, ...box.waiting.where((x) => x.kind != OutItem.presence)];
    if (rows.isEmpty) _open = false;
    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Column(children: [
        // Always the same tree, so the app below is never rebuilt from zero.
        if (bar) Theme(data: NohutStyle.theme, child: Material(color: back, child: SafeArea(bottom: false, child: InkWell(
          key: const ValueKey('offline-bar'),
          onTap: rows.isEmpty ? null : () => setState(() => _open = !_open),
          child: Padding(padding: const EdgeInsetsDirectional.fromSTEB(14, 7, 12, 8), child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Icon(red ? Icons.error_outline : offline ? Icons.cloud_off_outlined : Icons.cloud_upload_outlined, color: ink, size: 21),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (offline) Text(at == null ? 'İnternet yok' : 'İnternet yok · ${copyTime(at)} bilgileri',
                    key: const ValueKey('offline-title'), style: text(FontWeight.w700, 14)),
                if (offline) Text('Bilgiler eski olabilir. Sipariş ve ödeme için internet gerekir.', style: text(FontWeight.w500, 12.5)),
                if (wait > 0) Text(offline ? '$wait kayıt gönderilmedi, internet bekliyor' : '$wait kayıt gönderiliyor…',
                    key: const ValueKey('offline-waiting'), style: text(FontWeight.w700, 13)),
                if (red) Text('${failed.length} kayıt kabul edilmedi. Görmek için dokunun.',
                    key: const ValueKey('offline-failed'), style: text(FontWeight.w700, 13)),
              ])),
              if (rows.isNotEmpty) Icon(_open ? Icons.expand_less : Icons.expand_more, color: ink),
            ]),
            if (_open) ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .4),
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(top: 6), children: [
                for (final x in rows) _row(x, ink, text)])),
          ])))))),
        Expanded(key: const ValueKey('offline-app'), child: MediaQuery.removePadding(context: context, removeTop: bar, child: widget.child)),
      ]),
    );
  });

  Widget _row(OutItem x, Color ink, TextStyle Function(FontWeight, double) text) {
    final (title, more) = outTitle(x);
    final failed = x.state == OutItem.failed;
    return Padding(key: ValueKey('out-${x.id}'), padding: const EdgeInsets.symmetric(vertical: 5), child: Row(children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: text(FontWeight.w700, 13.5)),
        if (more.isNotEmpty) Text(more, style: text(FontWeight.w500, 12.5)),
        Text(failed ? x.message ?? 'Nohut POS kabul etmedi.' : 'Henüz gönderilmedi', style: text(FontWeight.w500, 12.5)),
        if (failed) Text('Tekrar girin.', style: text(FontWeight.w500, 12.5)),
      ])),
      // Once it may have reached the server it can only be corrected there.
      if (failed || !x.tried) TextButton(key: ValueKey('out-drop-${x.id}'), style: TextButton.styleFrom(foregroundColor: ink),
          onPressed: () => unawaited(link.dropOut(x)), child: Text(failed ? 'Tamam' : 'Sil')),
    ]));
  }
}

/// Reads the pages people need without internet, one after the other, so they
/// are on the phone before anybody opened them.
Future<void> fillCopies(CloudLink link, String role) async {
  if (link.copies == null) return;
  final today = istanbulToday(), monday = WorkFormat.mondayOf(today), month = today.substring(0, 7);
  final weeks = [for (final n in [0, 1, -1, 2]) WorkFormat.addDays(monday, 7 * n)];
  Json projection(String kind) => {'p_kind': kind};
  final reads = <Future<Object?> Function()>[
    link.staffBootstrap,
    if (link.info?.employeeId != null) ...[
      for (final w in weeks) () => cloudWork(link, 'GET', 'schedule', query: {'weekStart': w}),
      for (final r in ['day', 'week', 'month']) () => cloudWork(link, 'GET', 'performance', query: {'range': r}),
    ],
    () => link.read('nohut_staff_money_view', const {}),
    () => link.read('nohut_recipes_view', const {}),
    () => link.read('nohut_staff_profile_view', const {}),
    () => link.read('nohut_owner_projection_view', projection('platform_reviews')),
  ];
  if (role == 'yonetici') {
    final api = OwnerApi()..cloud = link;
    Future<Json> Function() ask(Json p) => () => api.request(p);
    reads.addAll([
      () => api.overview(today),
      () => api.overview(WorkFormat.addDays(today, -1)),
      for (final w in weeks.take(3)) () => link.read('nohut_team_week_view', {'p_week_start': w}),
      ask({'operation': 'ownerPayroll'}),
      for (final n in [0, -1]) ask({'operation': 'ownerPayroll', 'weekStart': WorkFormat.addDays(monday, 7 * n)}),
      for (final r in ['week', 'last4', 'month']) ask({'operation': 'ownerSales', 'range': r}),
      for (final r in ['week', 'last4', 'month']) ask({'operation': 'ownerDemand', 'range': r}),
      for (final r in ['day', 'week', 'month']) ask({'operation': 'ownerTeamPerformance', 'range': r}),
      ask({'operation': 'ownerPlatforms'}),
      ask({'operation': 'ownerGoogle'}),
      ask({'operation': 'ownerMarket'}),
      () => link.read('nohut_finance_month_view', {'p_month': month}),
      () => link.read('nohut_owner_orders_view', {'p_from': '$month-01', 'p_to': today}),
    ]);
  }
  for (final read in reads) {
    if (link.offline.value || !link.signedIn) return;
    try { await read(); } catch (_) {/* not allowed for this person, or not there */}
  }
}
