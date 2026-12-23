/// Platform Yönetimi on the native Yönetici app (Daha Fazla) and its Ana
/// Sayfa quick card. The cards come from Windows (`ownerPlatforms`), built
/// by the same [PlatformCard] model the Windows page uses, so labels and the
/// enabled/disabled decision are identical. One confirmed command per tap;
/// the answer is shown, never retried.
library;

import 'package:nohut_core/platform_status.dart';

import 'tr.dart';
import 'style.dart';

typedef PlatformRequest = Future<Map<String, dynamic>> Function(Map<String, dynamic> payload);

class PlatformSnapshot {
  const PlatformSnapshot(this.cards, {required this.canToggle, this.toggleNote});
  final List<PlatformCard> cards;

  /// `platform.store.toggle` for the signed-in person, decided by Windows.
  final bool canToggle;
  /// Why Aç/Kapat is not offered here (cloud: only Windows writes to providers).
  final String? toggleNote;
}

/// Where the phone reads and sends. Windows checks permission again.
abstract class PlatformSource {
  Future<PlatformSnapshot> load();

  /// Null on success, otherwise the reason shown.
  Future<String?> command(Map<String, dynamic> body);
}

/// The paired owner channel to Windows.
class OwnerPlatformSource implements PlatformSource {
  OwnerPlatformSource(this.request);
  final PlatformRequest request;

  @override
  Future<PlatformSnapshot> load() async {
    final r = await request({'operation': 'ownerPlatforms'});
    final raw = r['cards'] is List ? r['cards'] as List : const [];
    return PlatformSnapshot(
      PlatformCard.completeSet([for (final c in raw) if (c is Map) PlatformCard.fromJson(c)]),
      canToggle: r['canToggle'] == true,
      toggleNote: r['toggleNote'] is String ? r['toggleNote'] as String : null,
    );
  }

  @override
  Future<String?> command(Map<String, dynamic> body) async {
    final r = await request({'operation': 'ownerPlatform', 'data': body});
    return r['ok'] == true ? null : '${r['message'] ?? 'İstek doğrulanamadı.'}';
  }
}

Color _tone(String label, BuildContext context) => switch (label) {
  'Açık' => context.nohut.success,
  'Kapalı' => context.nohut.danger,
  'İşleniyor' || 'Doğrulanıyor' => context.nohut.warning,
  _ => context.nohut.muted,
};

class PlatformStatusChip extends StatelessWidget {
  const PlatformStatusChip(this.label, {super.key});
  final String label;
  @override
  Widget build(BuildContext context) {
    final c = _tone(label, context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99),
          border: Border.all(color: c.withValues(alpha: 0.35))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 7, height: 7, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 12.5)),
      ]),
    );
  }
}

String _toggleText(PlatformCard c) => switch (c.toggleTarget) {
  PlatformWorking.open => 'Aç',
  PlatformWorking.closed => 'Kapat',
  _ => 'Aç / Kapat',
};

mixin _Loader<T extends StatefulWidget> on State<T> {
  PlatformSource get source;
  bool get offline;
  PlatformSnapshot snap = PlatformSnapshot(PlatformCard.completeSet(const []), canToggle: false);
  bool loading = true;
  String message = '';

  Future<void> reload() async {
    setState(() => loading = true);
    try {
      final next = await source.load();
      if (mounted) setState(() => snap = next);
    } catch (_) {
      if (mounted) setState(() => message = 'Platform durumu Windows’tan okunamadı.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  String? blocked(PlatformCard c, DateTime now) =>
      offline ? 'Bağlantı yok.' : !snap.canToggle && snap.toggleNote != null ? snap.toggleNote : c.toggleBlockedReason(now, granted: snap.canToggle);

  Future<void> toggle(PlatformCard card) async {
    final target = card.toggleTarget;
    if (target == null) return;
    final open = target == PlatformWorking.open;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text('${card.displayName}: restoranı ${open ? 'aç' : 'kapat'}?'),
      content: Text(open
          ? 'Restoran ${card.displayName} üzerinde yeniden sipariş almaya başlar.'
          : 'Yeni sipariş gelmez. Mevcut ve hazırlanan siparişler etkilenmez, iptal edilmez.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('platform-confirm'), onPressed: () => Navigator.pop(ctx, true),
            child: Text(open ? 'Evet, aç' : 'Evet, kapat')),
      ]));
    if (ok != true || !mounted) return;
    String? error;
    try {
      error = await source.command({'action': 'store', 'provider': card.provider,
        'target': PlatformCard.workingWire(target), 'expected': PlatformCard.workingWire(card.working),
        'confirmed': true});
    } catch (_) {
      error = 'İstek doğrulanamadı. Durumu Yenile ile kontrol edin; tekrar göndermeyin.';
    }
    if (!mounted) return;
    setState(() => message = error ?? 'İstek gönderildi. Sonuç platformdan doğrulanınca görünecek.');
    await reload();
  }

  /// Product / category switch on the platform menu; Windows sends it.
  Future<void> catalog(PlatformCard card, {required String kind, required String id,
      required String name, required bool active}) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(kind == 'product'
          ? '$name: ${card.displayName}’da ${active ? 'satışa aç' : 'satışa kapat'}?'
          : '$name kategorisini ${active ? 'aç' : 'kapat'}?'),
      content: Text(active
          ? 'Yeniden ${card.displayName} menüsünde sipariş alır.'
          : '${card.displayName} menüsünde sipariş alınamaz olur. POS, QR menü ve mevcut siparişler etkilenmez.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('platform-confirm'), onPressed: () => Navigator.pop(ctx, true),
            child: Text(active ? 'Evet, aç' : 'Evet, kapat')),
      ]));
    if (ok != true || !mounted) return;
    String? error;
    try {
      error = await source.command({'action': kind, 'provider': card.provider, 'id': id,
        'active': active, 'expected': !active, 'confirmed': true});
    } catch (_) {
      error = 'İstek doğrulanamadı. Durumu Yenile ile kontrol edin; tekrar göndermeyin.';
    }
    if (!mounted) return;
    setState(() => message = error ?? '$name ${active ? 'açıldı' : 'kapatıldı'}; platform doğruladı.');
    await reload();
  }

  Future<void> readMenu(PlatformCard c) async {
    try {
      final error = await source.command({'action': 'menu', 'provider': c.provider});
      if (mounted) setState(() => message = error ?? 'Menü platformdan okundu.');
    } catch (_) {
      if (mounted) setState(() => message = 'Menü okunamadı.');
    }
    await reload();
  }

  Future<void> refresh(PlatformCard c) async {
    try {
      final error = await source.command({'action': 'refresh', 'provider': c.provider});
      if (error != null && mounted) setState(() => message = error);
    } catch (_) {
      if (mounted) setState(() => message = 'Yenilenemedi.');
    }
    await reload();
  }
}

class PlatformPage extends StatefulWidget {
  const PlatformPage({super.key, required this.source, this.offline = false, DateTime Function()? now})
      : now = now ?? DateTime.now;
  final PlatformSource source;
  final bool offline;
  final DateTime Function() now;
  @override
  State<PlatformPage> createState() => _PlatformPageState();
}

class _PlatformPageState extends State<PlatformPage> with _Loader<PlatformPage> {
  @override
  PlatformSource get source => widget.source;
  @override
  bool get offline => widget.offline;

  final Set<String> _open = {};
  String _query = '';

  @override
  void initState() {
    super.initState();
    reload();
  }

  Widget _muted(String t, {double size = 13}) => Text(t, style: TextStyle(color: context.nohut.muted, fontSize: size));

  Widget _panel(Key key, IconData icon, String title, String? subtitle, List<Widget> children, {Widget? action}) => Card(
    key: key,
    child: Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 14), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Container(width: 32, height: 32, decoration: BoxDecoration(
            color: context.nohut.successSoft, borderRadius: BorderRadius.circular(9)),
            child: Icon(icon, size: 18, color: context.nohut.success)),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          if (subtitle != null) _muted(subtitle, size: 12),
        ])),
        ?action,
      ]),
      const SizedBox(height: 10),
      ...children,
    ])),
  );

  Widget _tile(String label, String value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.09), borderRadius: BorderRadius.circular(11),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(upperTr(label), style: TextStyle(color: Colors.white.withValues(alpha: 0.65), fontSize: 10,
          fontWeight: FontWeight.w700, letterSpacing: 0.5)),
      const SizedBox(height: 2),
      Text(value, style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w800)),
    ]),
  );

  String _today(PlatformCard c, DateTime now) {
    if (c.workingHours.isEmpty) return 'Okunmadı';
    final day = platformWeekdays[now.toLocal().weekday - 1];
    final rows = c.workingHours.where((h) => h.dayOfWeek == day);
    return rows.isEmpty ? 'Kapalı' : rows.map((h) => '${platformClock(h.opening)}–${platformClock(h.closing)}').join(', ');
  }

  Widget _hero(PlatformCard c, DateTime now) {
    final reason = blocked(c, now);
    final connected = c.connection == PlatformConnection.connected;
    final label = c.statusLabel(now);
    final closing = c.toggleTarget == PlatformWorking.closed;
    final menu = c.menu;
    return Container(
      key: ValueKey('platform-card-${c.provider}'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(18),
          gradient: const LinearGradient(colors: [Color(0xff123B2D), Color(0xff1D5541)],
              begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(width: 46, height: 46, alignment: Alignment.center,
              decoration: BoxDecoration(color: const Color(0xffF27A1A), borderRadius: BorderRadius.circular(12)),
              child: const Text('TGO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900))),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(c.displayName, style: const TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 21, color: Colors.white)),
              Container(
                key: ValueKey('platform-status-${c.provider}'),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(99)),
                child: Text(label, style: TextStyle(color: switch (label) {
                  'Açık' => const Color(0xff2E7D4F), 'Kapalı' => const Color(0xffB3261E),
                  'İşleniyor' || 'Doğrulanıyor' => const Color(0xffA66A00), _ => const Color(0xff65736C) },
                    fontWeight: FontWeight.w900, fontSize: 12.5))),
            ]),
            const SizedBox(height: 3),
            Text(connected
                ? '${c.verifiedStoreName ?? 'Mağaza doğrulanmadı'} · ${platformVerifiedText(c.lastVerifiedAt)}'
                : (c.note ?? 'Bu platformun resmî entegrasyonu henüz bağlı değil.'),
                style: TextStyle(color: Colors.white.withValues(alpha: 0.72), fontSize: 12.5)),
          ])),
        ]),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _tile('Bugün', _today(c, now)),
          _tile('Satıştaki ürün', menu == null ? '—' : '${menu.activeProducts} / ${menu.productCount}'),
          _tile('Son işlem', c.audit.isEmpty ? '—' : platformStamp(c.audit.first.at)),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Flexible(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 380), child: SizedBox(width: double.infinity, child: FilledButton.icon(
            key: ValueKey('platform-toggle-${c.provider}'),
            style: FilledButton.styleFrom(foregroundColor: Colors.white, backgroundColor: closing ? const Color(0xffB3261E) : const Color(0xff3FA66B),
                disabledBackgroundColor: Colors.white.withValues(alpha: 0.14),
                disabledForegroundColor: Colors.white.withValues(alpha: 0.55),
                padding: const EdgeInsets.symmetric(vertical: 14)),
            onPressed: reason == null && !loading ? () => toggle(c) : null,
            icon: Icon(closing ? Icons.store_mall_directory_outlined : Icons.storefront, size: 19),
            label: Text(c.toggleTarget == PlatformWorking.open ? 'Restoranı Aç' : closing ? 'Restoranı Kapat' : 'Aç / Kapat'))))),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            key: ValueKey('platform-refresh-${c.provider}'),
            style: OutlinedButton.styleFrom(foregroundColor: Colors.white,
                side: BorderSide(color: Colors.white.withValues(alpha: 0.45)),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14)),
            onPressed: connected && !loading && !offline ? () => refresh(c) : null,
            icon: const Icon(Icons.refresh, size: 18), label: const Text('Yenile')),
        ]),
        if (reason != null && connected)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(reason,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.78), fontSize: 12.5))),
      ]),
    );
  }

  Widget _menu(PlatformCard c) {
    final menu = c.menu;
    final reason = offline ? 'Bağlantı yok.' : c.catalogBlockedReason(granted: snap.canToggle);
    final q = _query.trim().toLowerCase();
    return _panel(const ValueKey('platform-menu'), Icons.restaurant_menu, appLang.value == AppLang.tr ? '${c.displayName} Menüsü' : '${tr('Menü')} · ${c.displayName}',
      menu == null ? 'Platformda müşterinin gördüğü menü' : 'Okundu ${platformStamp(menu.readAt.toIso8601String())} · POS ve QR menü etkilenmez',
      action: snap.canToggle && c.connection == PlatformConnection.connected && !offline
          ? IconButton(key: const ValueKey('platform-menu-refresh'), tooltip: 'Menüyü Yenile',
              onPressed: loading ? null : () => readMenu(c), icon: const Icon(Icons.sync)) : null,
      [
        if (menu == null)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(color: context.nohut.field, borderRadius: BorderRadius.circular(12)),
            child: Text(c.connection != PlatformConnection.connected
                ? 'Trendyol GO bağlanınca ürün ve kategoriler burada görünür.'
                : (c.menuNote ?? (snap.canToggle
                    ? 'Menü henüz okunmadı. Sağ üstteki düğmeyle platformdan alın.'
                    : 'Menü Nohut POS’ta okunur; bulutta yalnızca durum görünür.')),
                key: const ValueKey('platform-menu-empty'), textAlign: TextAlign.center,
                style: TextStyle(color: context.nohut.muted)))
        else ...[
          TextField(
            decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search, size: 20), hintText: 'Ürün ara'),
            onChanged: (v) => setState(() => _query = v)),
          if (reason != null) Padding(padding: const EdgeInsets.only(top: 8), child: _muted(reason, size: 12)),
          const SizedBox(height: 8),
          for (final sec in menu.sections)
            if (q.isEmpty || sec.products.any((p) => p.name.toLowerCase().contains(q)))
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(border: Border.all(color: context.nohut.outline), borderRadius: BorderRadius.circular(12)),
                child: Column(children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() => _open.contains(sec.id) ? _open.remove(sec.id) : _open.add(sec.id)),
                    child: Padding(padding: const EdgeInsetsDirectional.fromSTEB(10, 4, 4, 4), child: Row(children: [
                      Icon(q.isNotEmpty || _open.contains(sec.id) ? Icons.expand_less : Icons.expand_more, color: context.nohut.muted),
                      const SizedBox(width: 4),
                      Expanded(child: Text(sec.name, style: const TextStyle(fontWeight: FontWeight.w800))),
                      Text(sec.active ? '${sec.products.where((p) => p.active).length}/${sec.products.length}' : 'Kapalı',
                          style: TextStyle(fontSize: 12, color: sec.active ? context.nohut.muted : context.nohut.danger,
                              fontWeight: FontWeight.w700)),
                      if (!sec.isLoose) Switch(
                        key: ValueKey('platform-section-${sec.id}'),
                        value: sec.active,
                        onChanged: reason == null && !loading
                            ? (v) => catalog(c, kind: 'section', id: sec.id, name: sec.name, active: v) : null),
                    ])),
                  ),
                  if (q.isNotEmpty || _open.contains(sec.id))
                    for (final p in sec.products.where((p) => q.isEmpty || p.name.toLowerCase().contains(q)))
                      Container(
                        decoration: BoxDecoration(border: Border(top: BorderSide(color: context.nohut.outline))),
                        padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 4, 0),
                        child: Row(children: [
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(p.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600,
                                color: p.active ? null : context.nohut.muted,
                                decoration: p.active ? null : TextDecoration.lineThrough)),
                            if (p.priceCents != null) _muted('${(p.priceCents! / 100).toStringAsFixed(2).replaceAll('.', ',')} ₺', size: 12),
                          ])),
                          Switch(
                            key: ValueKey('platform-product-${p.id}'),
                            value: p.active,
                            onChanged: reason == null && !loading
                                ? (v) => catalog(c, kind: 'product', id: p.id, name: p.name, active: v) : null),
                        ]),
                      ),
                ]),
              ),
        ],
      ]);
  }

  Widget _hours(PlatformCard c, DateTime now) {
    final today = platformWeekdays[now.toLocal().weekday - 1];
    return _panel(const ValueKey('platform-hours'), Icons.schedule, 'Çalışma Saatleri',
        'Değişiklik Nohut POS › Platform Yönetimi’nden yapılır', [
      if (c.workingHours.isEmpty) _muted('Platformdan çalışma saati okunmadı.')
      else for (final d in platformWeekdays)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(color: d == today ? context.nohut.warningSoft : null, borderRadius: BorderRadius.circular(8)),
          child: Row(children: [
            Expanded(child: Text(platformDayName(d) + (d == today ? ' · Bugün' : ''),
                style: TextStyle(fontWeight: d == today ? FontWeight.w900 : FontWeight.w600))),
            Builder(builder: (_) {
              final rows = c.workingHours.where((h) => h.dayOfWeek == d);
              return Text(rows.isEmpty ? 'Kapalı' : rows.map((h) => '${platformClock(h.opening)} – ${platformClock(h.closing)}').join(', '),
                  style: TextStyle(fontWeight: FontWeight.w700, color: rows.isEmpty ? context.nohut.danger : null));
            }),
          ])),
    ]);
  }

  Widget _history(PlatformCard c) => _panel(const ValueKey('platform-history'), Icons.history, 'İşlem Geçmişi', null, [
    if (c.audit.isEmpty) _muted('Henüz işlem yok.')
    else for (final a in c.audit.take(10))
      Padding(padding: const EdgeInsets.only(bottom: 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(margin: const EdgeInsets.only(top: 5), width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle,
            color: switch (a.outcome) { 'confirmed' => context.nohut.success, 'failed' || 'rejected' => context.nohut.danger,
              _ => context.nohut.warning })),
        const SizedBox(width: 8),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(platformAuditText(a), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          _muted('${platformStamp(a.at)} · ${a.actor}', size: 11.5),
        ])),
      ])),
  ]);

  Widget _other(PlatformCard c, DateTime now) => Card(
    key: ValueKey('platform-card-${c.provider}'),
    child: Padding(padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 10, 10), child: Row(children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Flexible(child: Text(c.displayName, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
          const SizedBox(width: 8),
          Flexible(child: FittedBox(fit: BoxFit.scaleDown,
              child: PlatformStatusChip(c.statusLabel(now), key: ValueKey('platform-status-${c.provider}')))),
        ]),
        const SizedBox(height: 2),
        Text(c.note ?? 'Resmî entegrasyon bekleniyor.', maxLines: 2, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: context.nohut.muted, fontSize: 12)),
      ])),
      const SizedBox(width: 8),
      FilledButton.tonal(
        key: ValueKey('platform-toggle-${c.provider}'),
        onPressed: blocked(c, now) == null && !loading ? () => toggle(c) : null,
        child: Text(_toggleText(c))),
    ])),
  );

  @override
  Widget build(BuildContext context) {
    final now = widget.now().toUtc();
    final tgo = snap.cards.firstWhere((c) => c.provider == 'trendyol_go');
    final others = [for (final c in snap.cards) if (c.provider != 'trendyol_go') c];
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 900;
      final side = [_hours(tgo, now), const SizedBox(height: 12), _history(tgo)];
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (loading) const LinearProgressIndicator(),
        if (message.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 8, bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: context.nohut.warningSoft, borderRadius: BorderRadius.circular(10)),
            child: Text(message, key: const ValueKey('platform-message'), style: const TextStyle(fontWeight: FontWeight.w700))),
        const SizedBox(height: 8),
        _hero(tgo, now),
        const SizedBox(height: 12),
        if (wide) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 3, child: _menu(tgo)),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: side)),
        ]) else ...[_menu(tgo), const SizedBox(height: 12), ...side],
        const SizedBox(height: 14),
        Padding(padding: const EdgeInsetsDirectional.only(start: 4, bottom: 6), child: Text('DİĞER PLATFORMLAR',
            style: TextStyle(color: context.nohut.muted, fontWeight: FontWeight.w800, fontSize: 11.5, letterSpacing: 0.8))),
        for (final c in others) _other(c, now),
      ]);
    });
  }
}

/// Ana Sayfa: three rows, same rule, same confirmation, same command.
class PlatformQuickCard extends StatefulWidget {
  const PlatformQuickCard({super.key, required this.source, required this.onOpen,
      this.offline = false, DateTime Function()? now})
      : now = now ?? DateTime.now;
  final PlatformSource source;
  final VoidCallback onOpen;
  final bool offline;
  final DateTime Function() now;
  @override
  State<PlatformQuickCard> createState() => _PlatformQuickCardState();
}

class _PlatformQuickCardState extends State<PlatformQuickCard> with _Loader<PlatformQuickCard> {
  @override
  PlatformSource get source => widget.source;
  @override
  bool get offline => widget.offline;

  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now().toUtc();
    return Card(
      key: const ValueKey('platform-quick'),
      child: Padding(padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 6, 8), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: Text('Platformlar', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
          TextButton(key: const ValueKey('platform-quick-open'), onPressed: widget.onOpen,
              child: const Row(mainAxisSize: MainAxisSize.min, children: [
                Text('Tümü'), Icon(Icons.chevron_right, size: 18)])),
        ]),
        for (final c in snap.cards)
          Padding(
            key: ValueKey('platform-quick-${c.provider}'),
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              Expanded(child: Text(c.displayName, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600))),
              Expanded(flex: 2, child: Align(alignment: AlignmentDirectional.centerEnd, child: FittedBox(
                  fit: BoxFit.scaleDown, child: PlatformStatusChip(c.statusLabel(now))))),
              SizedBox(width: 86, child: TextButton(
                key: ValueKey('platform-quick-toggle-${c.provider}'),
                onPressed: blocked(c, now) == null && !loading ? () => toggle(c) : null,
                child: Text(_toggleText(c) == 'Aç / Kapat' ? 'Aç/Kapat' : _toggleText(c)))),
            ]),
          ),
        if (message.isNotEmpty)
          Padding(padding: const EdgeInsetsDirectional.only(top: 4, end: 8), child: Text(message,
              style: TextStyle(fontSize: 12.5, color: context.nohut.muted))),
      ])),
    );
  }
}
