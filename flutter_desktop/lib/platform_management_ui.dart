/// Platform Yönetimi (owner decision #7236316817): a standalone page, apart
/// from Online Siparişler, plus the compact Ana Sayfa quick widget
/// (#7236345438). Both read the same [PlatformControl] and use the same
/// confirmation and the same enable rule from `PlatformCard`.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nohut_core/platform_status.dart';

import 'brand.dart';
import 'operations_ui.dart' show confirmAction;
import 'platform_management.dart';

Color _pillColor(String label, ColorScheme s) => switch (label) {
  'Açık' => const Color(0xff2E7D4F),
  'Kapalı' => const Color(0xffB3261E),
  'İşleniyor' || 'Doğrulanıyor' => const Color(0xffA66A00),
  _ => s.outline,
};

class PlatformStatusPill extends StatelessWidget {
  const PlatformStatusPill(this.label, {super.key});
  final String label;
  @override
  Widget build(BuildContext context) {
    final c = _pillColor(label, Theme.of(context).colorScheme);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(99), border: Border.all(color: c.withValues(alpha: 0.35))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 7, height: 7, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 12.5)),
      ]),
    );
  }
}

/// Shared confirm + command for both surfaces.
Future<String?> confirmStoreToggle(BuildContext context, PlatformControl control, PlatformCard card) async {
  final target = card.toggleTarget;
  if (target == null) return null;
  final open = target == PlatformWorking.open;
  final ok = await confirmAction(context,
      '${card.displayName}: restoranı ${open ? 'aç' : 'kapat'}?',
      open
          ? 'Restoran ${card.displayName} üzerinde yeniden sipariş almaya başlar.'
          : 'Yeni sipariş gelmez. Mevcut ve hazırlanan siparişler etkilenmez, iptal edilmez.',
      confirm: open ? 'Evet, aç' : 'Evet, kapat');
  if (!ok) return null;
  try {
    await control.setStoreStatus(card.provider, target, expected: card.working);
    return 'İstek gönderildi. Sonuç platformdan doğrulanınca görünecek.';
  } on PlatformUnavailable catch (e) {
    return e.message;
  }
}

mixin _PlatformLoader<T extends StatefulWidget> on State<T> {
  PlatformControl get control;
  List<PlatformCard> cards = PlatformCard.completeSet(const []);
  bool loading = true;
  String message = '';
  Timer? _poll;
  bool _reloading = false, _mutating = false;
  bool get busy => _reloading || _mutating;

  void startAutoRefresh() {
    unawaited(reload(verify: true));
    _poll = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(reload(verify: true));
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> reload({bool verify = false, String? provider}) async {
    if (!mounted || _reloading || _mutating) return;
    _reloading = true;
    setState(() => loading = true);
    try {
      var next = PlatformCard.completeSet(await control.load());
      if (!mounted) return;
      if (verify || provider != null) {
        String? error;
        for (final card in next) {
          if (!mounted) return;
          if (card.connection != PlatformConnection.connected ||
              card.pending != null || (provider != null && card.provider != provider)) continue;
          try {
            await control.refresh(card.provider);
          } catch (_) {
            error = 'Platform durumu okunamadı. Otomatik yeniden denenecek.';
          }
        }
        if (!mounted) return;
        next = PlatformCard.completeSet(await control.load());
        final failure = error;
        if (mounted && failure != null) setState(() => message = failure);
        // A recovered automatic read clears only the previous read error.
        if (mounted && error == null && message.startsWith('Platform durumu okunamadı.')) {
          setState(() => message = '');
        }
      }
      if (mounted) setState(() => cards = next);
    } catch (_) {
      if (mounted) setState(() => message = 'Platform durumu okunamadı. Otomatik yeniden denenecek.');
    } finally {
      _reloading = false;
      if (mounted) setState(() => loading = false);
      if (mounted) onLoaded();
    }
  }

  /// Called after every load; the page uses it to read the menu once.
  void onLoaded() {}

  Future<void> toggle(PlatformCard card) async {
    if (busy) return;
    setState(() => _mutating = true);
    try {
      final result = await confirmStoreToggle(context, control, card);
      if (result != null && mounted) setState(() => message = result);
    } finally {
      _mutating = false;
      if (mounted) await reload();
    }
  }

}

const _tgoOrange = Color(0xffF27A1A);
const _ok = Color(0xff2E7D4F);
const _bad = Color(0xffB3261E);
const _warn = Color(0xffA66A00);

String _money(int cents) {
  final whole = (cents ~/ 100).toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');
  return '$whole,${(cents % 100).toString().padLeft(2, '0')} ₺';
}

/// Platform Yönetimi: Trendyol GO first (store, menu, hours, history),
/// the not-yet-integrated platforms compact underneath. Every write is
/// confirmed, sent once and shown only after the platform read it back.
class PlatformManagementPage extends StatefulWidget {
  const PlatformManagementPage({super.key, required this.control, this.granted = true, DateTime Function()? now})
      : now = now ?? DateTime.now;
  final PlatformControl control;

  /// `platform.store.toggle` for the signed-in person (Windows: owner).
  final bool granted;
  final DateTime Function() now;
  @override
  State<PlatformManagementPage> createState() => _PlatformManagementPageState();
}

class _PlatformManagementPageState extends State<PlatformManagementPage>
    with _PlatformLoader<PlatformManagementPage> {
  @override
  PlatformControl get control => widget.control;

  bool _menuTried = false, _menuBusy = false;
  String _query = '';
  String _filter = 'all';
  final Set<String> _open = {};

  @override
  void initState() {
    super.initState();
    startAutoRefresh();
  }

  PlatformCard get _tgo => cards.firstWhere((c) => c.provider == 'trendyol_go');

  @override
  void onLoaded() {
    if (_menuTried) return;
    final c = _tgo;
    if (c.connection != PlatformConnection.connected || c.verifiedStoreId == null) return;
    _menuTried = true;
    unawaited(_readMenu(quiet: true));
  }

  Future<void> _readMenu({bool quiet = false}) async {
    if (_menuBusy) return;
    setState(() => _menuBusy = true);
    try {
      await control.refreshMenu('trendyol_go');
      if (!quiet && mounted) setState(() => message = 'Menü platformdan okundu.');
    } on PlatformUnavailable catch (e) {
      if (!quiet && mounted) setState(() => message = e.message);
    } catch (_) {
      if (!quiet && mounted) setState(() => message = 'Menü okunamadı.');
    } finally {
      if (mounted) setState(() => _menuBusy = false);
      await reload();
    }
  }

  Future<void> _write(String title, String detail, String confirm, Future<void> Function() run,
      {required String done}) async {
    if (busy) return;
    final ok = await confirmAction(context, title, detail, confirm: confirm);
    if (!ok || !mounted) return;
    setState(() => _mutating = true);
    try {
      await run();
      if (mounted) setState(() => message = done);
    } on PlatformUnavailable catch (e) {
      if (mounted) setState(() => message = e.message);
    } catch (_) {
      if (mounted) setState(() => message = 'İstek doğrulanamadı. Yenile ile kontrol edin; tekrar göndermeyin.');
    } finally {
      _mutating = false;
      if (mounted) await reload();
    }
  }

  Future<void> _product(PlatformCard c, PlatformMenuProduct p, bool active) => _write(
    '${p.name}: Trendyol GO’da ${active ? 'satışa aç' : 'satışa kapat'}?',
    active
        ? 'Ürün Trendyol GO menüsünde yeniden sipariş alır.'
        : 'Ürün Trendyol GO menüsünde sipariş alınamaz olur. POS, QR menü ve mevcut siparişler etkilenmez.',
    active ? 'Evet, aç' : 'Evet, kapat',
    () => control.setProductActive(c.provider, p.id, active, expected: p.active),
    done: '${p.name} ${active ? 'satışa açıldı' : 'satışa kapatıldı'}; platform doğruladı.');

  Future<void> _section(PlatformCard c, PlatformMenuSection s, bool active) => _write(
    '${s.name} kategorisini ${active ? 'aç' : 'kapat'}?',
    active
        ? 'Kategori ve içindeki satıştaki ürünler Trendyol GO’da yeniden görünür.'
        : 'Kategorideki ${s.products.length} ürün Trendyol GO’da sipariş alınamaz olur. POS ve QR menü etkilenmez.',
    active ? 'Evet, aç' : 'Evet, kapat',
    () => control.setSectionActive(c.provider, s.id, active, expected: s.active),
    done: '${s.name} ${active ? 'açıldı' : 'kapatıldı'}; platform doğruladı.');

  Future<void> _editHours(PlatformCard c) async {
    final next = await showDialog<List<PlatformHours>>(context: context,
        builder: (_) => _HoursDialog(current: c.workingHours));
    if (next == null || !mounted) return;
    final summary = [
      for (final d in platformWeekdays)
        '${platformDayName(d)}: ${next.where((h) => h.dayOfWeek == d).map((h) => '${h.opening}–${h.closing}').firstOrNull ?? 'Kapalı'}',
    ].join('\n');
    await _write('Trendyol GO çalışma saatleri güncellensin mi?',
        'Yeni haftalık saatler:\n$summary\n\nKapalı günlerde Trendyol GO sipariş almaz.', 'Evet, kaydet',
        () => control.setWorkingHours(c.provider, next), done: 'Çalışma saatleri kaydedildi; platform doğruladı.');
  }

  // ---------- pieces ----------

  Widget _muted(String text, {double size = 12.5}) =>
      Text(text, style: TextStyle(color: NohutBrand.muted, fontSize: size));

  Widget _panel({required Key key, required IconData icon, required String title, String? subtitle,
      Widget? action, required List<Widget> children}) => Card(
    key: key,
    child: Padding(padding: const EdgeInsets.fromLTRB(18, 16, 18, 16), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Container(width: 34, height: 34, decoration: BoxDecoration(
            color: NohutBrand.green.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, size: 19, color: NohutBrand.green)),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: NohutBrand.ink)),
          if (subtitle != null) _muted(subtitle, size: 12),
        ])),
        ?action,
      ]),
      const SizedBox(height: 12),
      ...children,
    ])),
  );

  Widget _heroTile(String label, String value, {Key? key}) => Container(
    key: key,
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.white.withValues(alpha: 0.12))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(label.toUpperCase(), style: TextStyle(color: Colors.white.withValues(alpha: 0.65),
          fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.6)),
      const SizedBox(height: 3),
      Text(value, style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w800)),
    ]),
  );

  String _todayHours(PlatformCard c, DateTime now) {
    if (c.workingHours.isEmpty) return 'Okunmadı';
    final day = platformWeekdays[now.toLocal().weekday - 1];
    final today = c.workingHours.where((h) => h.dayOfWeek == day).toList();
    return today.isEmpty ? 'Kapalı' : today.map((h) => '${h.opening}–${h.closing}').join(', ');
  }

  Widget _hero(PlatformCard c, DateTime now) {
    final label = c.statusLabel(now);
    final blocked = c.toggleBlockedReason(now, granted: widget.granted);
    final target = c.toggleTarget;
    final connected = c.connection == PlatformConnection.connected;
    final menu = c.menu;
    final closing = target == PlatformWorking.closed;
    final statusColor = _pillColor(label, Theme.of(context).colorScheme);
    final actions = Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
      FilledButton.icon(
        key: const ValueKey('platform-toggle-trendyol_go'),
        style: FilledButton.styleFrom(foregroundColor: Colors.white, backgroundColor: closing ? _bad : const Color(0xff3FA66B),
            disabledBackgroundColor: Colors.white.withValues(alpha: 0.14),
            disabledForegroundColor: Colors.white.withValues(alpha: 0.55),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16)),
        onPressed: blocked == null && !busy ? () => toggle(c) : null,
        icon: Icon(closing ? Icons.store_mall_directory_outlined : Icons.storefront),
        label: Text(target == PlatformWorking.open ? 'Restoranı Aç' : closing ? 'Restoranı Kapat' : 'Aç / Kapat',
            style: const TextStyle(fontWeight: FontWeight.w800))),
      OutlinedButton.icon(
        key: const ValueKey('platform-refresh-trendyol_go'),
        style: OutlinedButton.styleFrom(foregroundColor: Colors.white,
            side: BorderSide(color: Colors.white.withValues(alpha: 0.45)),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16)),
        onPressed: connected && !busy ? () => reload(provider: c.provider) : null,
        icon: const Icon(Icons.refresh, size: 18),
        label: const Text('Yenile')),
    ]);
    return Container(
      key: const ValueKey('platform-card-trendyol_go'),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(colors: [NohutBrand.green, Color(0xff1D5541)],
            begin: Alignment.topLeft, end: Alignment.bottomRight),
      ),
      child: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 900;
        final title = Row(children: [
          Container(width: 54, height: 54, alignment: Alignment.center,
              decoration: BoxDecoration(color: _tgoOrange, borderRadius: BorderRadius.circular(14)),
              child: const Text('TGO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16))),
          const SizedBox(width: 14),
          Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 12, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              const Text('Trendyol GO', style: TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 25, color: Colors.white)),
              Container(
                key: const ValueKey('platform-status-trendyol_go'),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(99)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(width: 8, height: 8, decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle)),
                  const SizedBox(width: 6),
                  Text(label, style: TextStyle(color: statusColor, fontWeight: FontWeight.w900, fontSize: 13)),
                ])),
            ]),
            const SizedBox(height: 4),
            Text(connected
                ? '${c.verifiedStoreName ?? 'Mağaza doğrulanmadı'}${c.verifiedStoreId == null ? '' : ' · ${c.verifiedStoreId}'} · ${platformVerifiedText(c.lastVerifiedAt)}'
                : (c.note ?? 'Bu platformun resmî entegrasyonu henüz bağlı değil.'),
                style: TextStyle(color: Colors.white.withValues(alpha: 0.72), fontSize: 13)),
          ])),
        ]);
        final tiles = Wrap(spacing: 10, runSpacing: 10, children: [
          _heroTile('Bugün', _todayHours(c, now), key: const ValueKey('platform-hero-today')),
          _heroTile('Satıştaki ürün', menu == null ? '—' : '${menu.activeProducts} / ${menu.productCount}',
              key: const ValueKey('platform-hero-products')),
          _heroTile('Açık kategori', menu == null ? '—' : '${menu.activeSections} / ${menu.sectionCount}'),
          _heroTile('Son işlem', c.audit.isEmpty ? '—' : platformStamp(c.audit.first.at)),
        ]);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (wide) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: title), const SizedBox(width: 16), actions])
          else ...[title, const SizedBox(height: 14), actions],
          const SizedBox(height: 16),
          tiles,
          if (blocked != null && connected) Padding(padding: const EdgeInsets.only(top: 12),
              child: Row(children: [
                Icon(Icons.info_outline, size: 16, color: Colors.white.withValues(alpha: 0.7)),
                const SizedBox(width: 6),
                Expanded(child: Text(blocked, style: TextStyle(color: Colors.white.withValues(alpha: 0.78), fontSize: 12.5))),
              ])),
        ]);
      }),
    );
  }

  Widget _menuPanel(PlatformCard c) {
    final menu = c.menu;
    final blocked = c.catalogBlockedReason(granted: widget.granted);
    final q = _query.trim().toLowerCase();
    bool show(PlatformMenuProduct p) =>
        (q.isEmpty || p.name.toLowerCase().contains(q)) &&
        (_filter == 'all' || (_filter == 'on' ? p.active : !p.active));
    return _panel(
      key: const ValueKey('platform-menu'),
      icon: Icons.restaurant_menu, title: 'Trendyol GO Menüsü',
      subtitle: menu == null ? 'Platformda müşterinin gördüğü menü' : 'Okundu ${platformStamp(menu.readAt.toIso8601String())} · POS ve QR menü etkilenmez',
      action: OutlinedButton.icon(
        key: const ValueKey('platform-menu-refresh'),
        onPressed: c.connection == PlatformConnection.connected && !_menuBusy && !busy ? () => _readMenu() : null,
        icon: _menuBusy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.sync, size: 18),
        label: Text(menu == null ? 'Menüyü Oku' : 'Menüyü Yenile')),
      children: [
        if (menu == null)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
            decoration: BoxDecoration(color: NohutBrand.cream, borderRadius: BorderRadius.circular(12)),
            child: Column(children: [
              const Icon(Icons.inventory_2_outlined, size: 30, color: NohutBrand.muted),
              const SizedBox(height: 8),
              Text(c.connection != PlatformConnection.connected
                  ? 'Trendyol GO bağlanınca ürün ve kategoriler burada açılıp kapatılır.'
                  : (c.menuNote ?? 'Menü henüz okunmadı. “Menüyü Oku” ile platformdan alın.'),
                  key: const ValueKey('platform-menu-empty'), textAlign: TextAlign.center,
                  style: const TextStyle(color: NohutBrand.muted)),
            ]),
          )
        else ...[
          Row(children: [
            Expanded(child: TextField(
              key: const ValueKey('platform-menu-search'),
              decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search, size: 20),
                  hintText: 'Ürün ara', border: OutlineInputBorder()),
              onChanged: (v) => setState(() => _query = v))),
            const SizedBox(width: 10),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: 'all', label: Text('Tümü · ${menu.productCount}')),
                ButtonSegment(value: 'on', label: Text('Satışta · ${menu.activeProducts}')),
                ButtonSegment(value: 'off', label: Text('Kapalı · ${menu.productCount - menu.activeProducts}')),
              ],
              selected: {_filter},
              onSelectionChanged: (v) => setState(() => _filter = v.first)),
          ]),
          if (blocked != null) Padding(padding: const EdgeInsets.only(top: 8), child: _muted(blocked)),
          const SizedBox(height: 10),
          for (final sec in menu.sections)
            if (sec.products.any(show) || (q.isEmpty && _filter == 'all')) _sectionBlock(c, sec, show, blocked, expand: q.isNotEmpty || _filter != 'all'),
        ],
      ]);
  }

  Widget _sectionBlock(PlatformCard c, PlatformMenuSection sec, bool Function(PlatformMenuProduct) show,
      String? blocked, {required bool expand}) {
    final open = expand || _open.contains(sec.id);
    final on = sec.products.where((p) => p.active).length;
    return Container(
      key: ValueKey('platform-section-block-${sec.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(border: Border.all(color: const Color(0xffE4E7E1)), borderRadius: BorderRadius.circular(12)),
      child: Column(children: [
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _open.contains(sec.id) ? _open.remove(sec.id) : _open.add(sec.id)),
          child: Padding(padding: const EdgeInsets.fromLTRB(12, 6, 6, 6), child: Row(children: [
            Icon(open ? Icons.expand_less : Icons.expand_more, color: NohutBrand.muted),
            const SizedBox(width: 6),
            Expanded(child: Text(sec.name, style: TextStyle(fontWeight: FontWeight.w800,
                color: sec.active ? NohutBrand.ink : NohutBrand.muted))),
            Text(sec.active ? '$on / ${sec.products.length} satışta' : 'Kategori kapalı',
                style: TextStyle(color: sec.active ? NohutBrand.muted : _bad, fontSize: 12.5,
                    fontWeight: sec.active ? FontWeight.w400 : FontWeight.w800)),
            const SizedBox(width: 8),
            if (!sec.isLoose)
              Switch(
                key: ValueKey('platform-section-${sec.id}'),
                value: sec.active,
                onChanged: blocked == null && !busy ? (v) => _section(c, sec, v) : null),
          ])),
        ),
        if (open)
          for (final p in sec.products.where(show))
            Container(
              key: ValueKey('platform-product-row-${p.id}'),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xffEEF0EC)))),
              padding: const EdgeInsets.fromLTRB(42, 2, 6, 2),
              child: Row(children: [
                Expanded(child: Text(p.name, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w600, color: p.active ? NohutBrand.ink : NohutBrand.muted,
                        decoration: p.active ? null : TextDecoration.lineThrough))),
                if (p.priceCents != null)
                  Padding(padding: const EdgeInsets.only(right: 12),
                      child: Text(_money(p.priceCents!), style: const TextStyle(fontWeight: FontWeight.w700))),
                SizedBox(width: 64, child: Text(p.active ? 'Satışta' : 'Kapalı', textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.active ? _ok : _bad))),
                Switch(
                  key: ValueKey('platform-product-${p.id}'),
                  value: p.active,
                  onChanged: blocked == null && !busy ? (v) => _product(c, p, v) : null),
              ]),
            ),
      ]),
    );
  }

  Widget _hoursPanel(PlatformCard c, DateTime now) {
    final blocked = c.hoursBlockedReason(now, granted: widget.granted);
    final today = platformWeekdays[now.toLocal().weekday - 1];
    return _panel(
      key: const ValueKey('platform-hours'),
      icon: Icons.schedule, title: 'Çalışma Saatleri', subtitle: 'Trendyol GO’nun sipariş aldığı saatler',
      action: FilledButton.tonalIcon(
        key: const ValueKey('platform-hours-edit'),
        onPressed: blocked == null && !busy ? () => _editHours(c) : null,
        icon: const Icon(Icons.edit_calendar_outlined, size: 18), label: const Text('Düzenle')),
      children: [
        if (c.workingHours.isEmpty)
          _muted(c.connection == PlatformConnection.connected
              ? 'Platformdan çalışma saati okunmadı. Yenile ile tekrar deneyin.'
              : 'Entegrasyon bağlanınca saatler burada görünür.')
        else
          for (final d in platformWeekdays)
            Container(
              key: ValueKey('platform-hours-$d'),
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                  color: d == today ? NohutBrand.gold.withValues(alpha: 0.14) : null,
                  borderRadius: BorderRadius.circular(8)),
              child: Row(children: [
                SizedBox(width: 92, child: Text(platformDayName(d), style: TextStyle(
                    fontWeight: d == today ? FontWeight.w900 : FontWeight.w600))),
                if (d == today) Padding(padding: const EdgeInsets.only(right: 8),
                    child: Text('Bugün', style: TextStyle(fontSize: 11, color: NohutBrand.gold.withValues(alpha: 1), fontWeight: FontWeight.w800))),
                const Spacer(),
                Builder(builder: (_) {
                  final rows = c.workingHours.where((h) => h.dayOfWeek == d).toList();
                  return Text(rows.isEmpty ? 'Kapalı' : rows.map((h) => '${h.opening} – ${h.closing}').join(', '),
                      style: TextStyle(fontWeight: FontWeight.w700, color: rows.isEmpty ? _bad : NohutBrand.ink));
                }),
              ]),
            ),
        if (blocked != null && c.connection == PlatformConnection.connected)
          Padding(padding: const EdgeInsets.only(top: 6), child: _muted(blocked)),
      ]);
  }

  Widget _historyPanel(PlatformCard c) => _panel(
    key: const ValueKey('platform-history'),
    icon: Icons.history, title: 'İşlem Geçmişi', subtitle: 'Bu bilgisayardan yapılan platform işlemleri',
    children: [
      if (c.audit.isEmpty) _muted('Henüz işlem yok. Aç/Kapat, saat ve ürün işlemleri burada listelenir.')
      else for (final a in c.audit.take(10))
        Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(margin: const EdgeInsets.only(top: 5), width: 9, height: 9, decoration: BoxDecoration(shape: BoxShape.circle,
              color: switch (a.outcome) { 'confirmed' => _ok, 'failed' || 'rejected' => _bad, _ => _warn })),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(platformAuditText(a), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            _muted('${platformStamp(a.at)} · ${a.actor}', size: 11.5),
          ])),
        ])),
    ]);

  Widget _other(PlatformCard c, DateTime now) {
    final label = c.statusLabel(now);
    return Card(
      key: ValueKey('platform-card-${c.provider}'),
      child: Padding(padding: const EdgeInsets.fromLTRB(16, 12, 12, 12), child: Row(children: [
        Container(width: 40, height: 40, alignment: Alignment.center,
            decoration: BoxDecoration(color: NohutBrand.cream, borderRadius: BorderRadius.circular(10)),
            child: Text(c.displayName.substring(0, 1), style: const TextStyle(fontWeight: FontWeight.w900, color: NohutBrand.muted, fontSize: 17))),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Flexible(child: Text(c.displayName, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
            const SizedBox(width: 8),
            Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: PlatformStatusPill(label, key: ValueKey('platform-status-${c.provider}')))),
          ]),
          const SizedBox(height: 2),
          Text(c.note ?? 'Resmî entegrasyon bekleniyor.', maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: NohutBrand.muted, fontSize: 12)),
        ])),
        const SizedBox(width: 8),
        FilledButton.tonal(
          key: ValueKey('platform-toggle-${c.provider}'),
          onPressed: c.toggleBlockedReason(now, granted: widget.granted) == null && !busy ? () => toggle(c) : null,
          child: const Text('Aç / Kapat')),
      ])),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now();
    final tgo = _tgo;
    final others = [for (final c in cards) if (c.provider != 'trendyol_go') c];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const Expanded(child: Text('Online platformlarda mağaza durumu, menü ve çalışma saatleri. '
            'Durum her dakika doğrulanır; siparişler Online Siparişler sayfasındadır.', style: TextStyle(color: NohutBrand.muted))),
        if (loading) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
      ]),
      if (message.isNotEmpty)
        Container(
          margin: const EdgeInsets.only(top: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: NohutBrand.gold.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            const Icon(Icons.info_outline, size: 18, color: NohutBrand.ink),
            const SizedBox(width: 8),
            Expanded(child: Text(message, key: const ValueKey('platform-message'),
                style: const TextStyle(fontWeight: FontWeight.w700))),
            IconButton(visualDensity: VisualDensity.compact, tooltip: 'Kapat',
                onPressed: () => setState(() => message = ''), icon: const Icon(Icons.close, size: 18)),
          ])),
      const SizedBox(height: 14),
      _hero(tgo, now),
      const SizedBox(height: 16),
      LayoutBuilder(builder: (context, box) {
        final side = [_hoursPanel(tgo, now), const SizedBox(height: 16), _historyPanel(tgo)];
        if (box.maxWidth < 1000) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [_menuPanel(tgo), const SizedBox(height: 16), ...side]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 3, child: _menuPanel(tgo)),
          const SizedBox(width: 16),
          Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: side)),
        ]);
      }),
      const SizedBox(height: 20),
      const Text('DİĞER PLATFORMLAR', style: TextStyle(color: NohutBrand.muted, fontWeight: FontWeight.w800,
          fontSize: 12, letterSpacing: 0.8)),
      const SizedBox(height: 8),
      LayoutBuilder(builder: (context, box) {
        final cols = box.maxWidth >= 760 ? 2 : 1;
        final w = (box.maxWidth - 12 * (cols - 1)) / cols;
        return Wrap(spacing: 12, runSpacing: 12, children: [
          for (final c in others) SizedBox(width: w, child: _other(c, now)),
        ]);
      }),
    ]);
  }
}

/// Weekly hours editor: one interval per day, a day switched off is closed.
class _HoursDialog extends StatefulWidget {
  const _HoursDialog({required this.current});
  final List<PlatformHours> current;
  @override
  State<_HoursDialog> createState() => _HoursDialogState();
}

class _HoursDialogState extends State<_HoursDialog> {
  late final Map<String, (bool, String, String)> days = {
    for (final d in platformWeekdays)
      d: () {
        final h = widget.current.where((h) => h.dayOfWeek == d).firstOrNull;
        return h == null
            ? (widget.current.isEmpty, '11:00', '23:00')
            : (true, platformClock(h.opening), platformClock(h.closing));
      }(),
  };
  late final bool multi = platformWeekdays.any((d) => widget.current.where((h) => h.dayOfWeek == d).length > 1);

  Future<void> _pick(String day, bool opening) async {
    final (on, o, c) = days[day]!;
    final parts = (opening ? o : c).split(':');
    final t = await showTimePicker(context: context,
        initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])),
        builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true), child: child!));
    if (t == null) return;
    final v = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    setState(() => days[day] = opening ? (on, v, c) : (on, o, v));
  }

  @override
  Widget build(BuildContext context) {
    final invalid = days.values.any((d) => d.$1 && d.$2 == d.$3) || !days.values.any((d) => d.$1);
    return AlertDialog(
      title: const Text('Trendyol GO çalışma saatleri'),
      content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (multi) const Padding(padding: EdgeInsets.only(bottom: 8), child: Text(
            'Bazı günlerde birden fazla aralık var; kaydedince her gün tek aralık olur.',
            style: TextStyle(color: _warn, fontSize: 12.5))),
        for (final d in platformWeekdays)
          Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [
            SizedBox(width: 100, child: Text(platformDayName(d), style: const TextStyle(fontWeight: FontWeight.w700))),
            Switch(key: ValueKey('hours-on-$d'), value: days[d]!.$1,
                onChanged: (v) => setState(() => days[d] = (v, days[d]!.$2, days[d]!.$3))),
            const SizedBox(width: 8),
            if (days[d]!.$1) ...[
              OutlinedButton(key: ValueKey('hours-open-$d'), onPressed: () => _pick(d, true), child: Text(days[d]!.$2)),
              const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Text('–')),
              OutlinedButton(key: ValueKey('hours-close-$d'), onPressed: () => _pick(d, false), child: Text(days[d]!.$3)),
            ] else const Text('Kapalı', style: TextStyle(color: _bad, fontWeight: FontWeight.w700)),
          ])),
        if (invalid) const Padding(padding: EdgeInsets.only(top: 8), child: Text(
            'En az bir gün açık olmalı; açılış ve kapanış aynı olamaz.', style: TextStyle(color: _bad, fontSize: 12.5))),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('hours-save'), onPressed: invalid ? null : () => Navigator.pop(context, [
          for (final d in platformWeekdays)
            if (days[d]!.$1) PlatformHours(d, days[d]!.$2, days[d]!.$3),
        ]), child: const Text('Devam')),
      ],
    );
  }
}

/// Top of Genel Bakış (owner 2026-12-22): three big platform buttons, same rule
/// and command as the page, plus an optional extra button (Personel QR).
class PlatformQuickPanel extends StatefulWidget {
  const PlatformQuickPanel({super.key, required this.control, required this.onOpenPage,
      this.granted = true, this.extra, DateTime Function()? now})
      : now = now ?? DateTime.now;
  final PlatformControl control;
  final VoidCallback onOpenPage;
  final bool granted;
  final Widget? extra;
  final DateTime Function() now;
  @override
  State<PlatformQuickPanel> createState() => _PlatformQuickPanelState();
}

class _PlatformQuickPanelState extends State<PlatformQuickPanel> with _PlatformLoader<PlatformQuickPanel> {
  @override
  PlatformControl get control => widget.control;

  @override
  void initState() {
    super.initState();
    startAutoRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now();
    final buttons = [for (final c in cards) _button(c, now), ?widget.extra];
    return Column(key: const ValueKey('platform-quick'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (context, box) {
        final columns = box.maxWidth >= 900 ? buttons.length : 2;
        final width = (box.maxWidth - 12 * (columns - 1)) / columns;
        return Wrap(spacing: 12, runSpacing: 12, children: [
          for (final b in buttons) SizedBox(width: width, height: 68, child: b)]);
      }),
      if (message.isNotEmpty)
        Padding(padding: const EdgeInsets.only(top: 6), child: Text(message,
            style: const TextStyle(fontSize: 12.5, color: NohutBrand.muted))),
    ]);
  }

  Widget _button(PlatformCard c, DateTime now) {
    final blocked = c.toggleBlockedReason(now, granted: widget.granted);
    final can = blocked == null && !busy;
    final open = c.toggleTarget == PlatformWorking.closed, closed = c.toggleTarget == PlatformWorking.open;
    final color = blocked != null ? NohutBrand.muted : open ? _ok : closed ? _bad : _warn;
    return Tooltip(
      message: blocked ?? (closed ? 'Dokunun: mağazayı aç' : 'Dokunun: mağazayı kapat'),
      child: PlatformQuickButton(
        buttonKey: ValueKey('platform-quick-toggle-${c.provider}'),
        icon: closed ? Icons.power_settings_new : open ? Icons.storefront : Icons.storefront_outlined,
        color: color,
        title: c.displayName,
        subtitle: c.statusLabel(now),
        action: can ? (closed ? 'Aç' : 'Kapat') : null,
        // A platform that cannot be switched here still opens its page.
        onPressed: can ? () => toggle(c) : c.connection == PlatformConnection.connected ? null : widget.onOpenPage,
      ),
    );
  }
}

/// One big button of the quick row.
class PlatformQuickButton extends StatelessWidget {
  const PlatformQuickButton({super.key, this.buttonKey, required this.icon, required this.color, required this.title,
    required this.subtitle, required this.onPressed, this.action});
  final Key? buttonKey;
  final IconData icon;
  final Color color;
  final String title, subtitle;
  final String? action;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    key: buttonKey,
    onPressed: onPressed,
    style: OutlinedButton.styleFrom(
      backgroundColor: Colors.white,
      disabledForegroundColor: NohutBrand.muted,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      side: BorderSide(color: color.withValues(alpha: .45), width: 1.4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    child: Row(children: [
      Icon(icon, color: color, size: 24),
      const SizedBox(width: 12),
      Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: NohutBrand.ink)),
        Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
      ])),
      if (action != null) Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)),
        child: Text(action!, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
      ),
    ]),
  );
}
