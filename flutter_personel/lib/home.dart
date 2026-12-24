import 'dart:async';
import 'package:flutter/services.dart';
import 'package:nohut_core/dish_options.dart';

import 'app_lang.dart';
import 'tr.dart';
import 'waiting_orders.dart' show refusedOrders;
import 'account_page.dart';
import 'app_prefs.dart';
import 'expense_drafts.dart';
import 'performance_page.dart';
import 'personel_dashboard.dart';
import 'activation_page.dart';
import 'staff_expense_page.dart';
import 'custom_product.dart';
import 'customer_pages.dart';
import 'dish_options_view.dart';
import 'wrap_board.dart';
import 'event_alert.dart';
import 'floor_plan_view.dart';
import 'live_orders.dart';
import 'models.dart';
import 'open_accounts.dart';
import 'app_update.dart';
import 'phone_alerts.dart';
import 'pos_api.dart';
import 'profile_pages.dart' show MyPhoto;
import 'recipes_page.dart';
import 'reservations_page.dart';
import 'desk.dart';
import 'style.dart';
import 'team_week.dart' show TeamPage;
import 'tables_board.dart';
import 'online_board.dart';
import 'order_payments.dart';
import 'menu_admin_page.dart';
import 'work_page.dart';

class StaffHome extends StatefulWidget {
  const StaffHome({
    super.key,
    required this.controller,
    required this.onUnpair,
    this.ownerMode = false,
    this.ownerName,
    this.start,
  });
  /// Opened from "Şu Anki Siparişler" of the Yönetici: go straight to it.
  final (Json, LiveAct)? start;
  final PersonelController controller;
  final VoidCallback onUnpair;
  final bool ownerMode;
  final String? ownerName;

  @override
  State<StaffHome> createState() => _StaffHomeState();
}

class _StaffHomeState extends State<StaffHome> {
  int tab = 0;
  int tableNumber = 1;
  int? targetOrderId;
  int? selectedStaff;
  String source = 'Masa', pickupChannel = 'Tezgahtan', serviceMode = 'Paket';
  String query = '', category = 'Tümü';
  final List<CartEntry> cart = [];
  final name = TextEditingController();
  final phone = TextEditingController();
  final pickupTime = TextEditingController();
  /// Gel-Al for a person who already has an open account.
  OpenAccount? joinAccount;
  Json? _pendingRequest;
  bool _pendingCloudOrder = false;
  bool sending = false;

  PersonelController get c => widget.controller;
  /// Cloud app (app_main.dart): no kasa / laptop / Wi-Fi wording.
  bool get _cloud => c.api.cloud != null;

  @override
  void initState() {
    super.initState();
    if (!widget.ownerMode) DeskMenu.lend(this, c, (open) => _menu?.call(open) ?? const SizedBox.shrink());
    selectedStaff = int.tryParse(c.api.employeeId ?? '');
    // §24.3: Personel opens on Ana Sayfa. Owner mode keeps Masalar.
    if (!widget.ownerMode) tab = _home;
    c.addListener(_checkPopups);
    if (widget.start case (final order, final act)) {
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) unawaited(_live(order, act)); });
    }
  }

  /// The buttons of "Şu Anki Siparişler".
  Future<void> _live(Json order, LiveAct act) async {
    // The row may be a few seconds old: use the bill as it is now.
    final now = c.orders.where((o) => o['id'] == order['id']).firstOrNull;
    if (now == null) return _message('Bu sipariş artık açık değil.');
    switch (act) {
      case LiveAct.open: await _showOrder(now);
      case LiveAct.add: _addTo(now);
      case LiveAct.pay: await _pay(now);
      case LiveAct.cash: await _payCash(now);
      case LiveAct.deliver:
        if (now['deliveredAt'] != null) return;
        final error = await c.orderAction({'requestId': requestId(), 'expectedRevision': c.revision,
          'staffId': _actingStaff, 'orderId': now['id'], 'action': 'status', 'status': 'Teslim Edildi'});
        _message(error ?? 'Teslim Edildi olarak işaretlendi ✓');
      case LiveAct.close:
        final error = await c.orderAction({'requestId': requestId(), 'expectedRevision': c.revision,
          'staffId': _actingStaff, 'orderId': now['id'], 'action': 'close'});
        _message(error ?? (c.waited ? 'Kaydedildi ✓ Kasa açılınca işlenir.' : 'Hesap kapatıldı, masa boşaldı ✓'));
    }
  }

  bool _popupOpen = false;

  /// One pop-up at a time, never over another dialog or page.
  void _checkPopups() {
    if (!mounted || _popupOpen || c.popups.isEmpty) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    final e = c.popups.removeAt(0);
    _popupOpen = true;
    showDialog<String>(
      context: context,
      builder: (d) => EventPopup(event: e, more: c.popups.length),
    ).then((action) {
      _popupOpen = false;
      if (!mounted) return;
      if (action == 'open') {
        final cat = '${e['category']}';
        if (cat == 'reservation') {
          DeskMenu.open(context, 'reservations', ReservationsPage(c: c, staffId: () => _actingStaff));
        } else if (cat == 'review' && _cloud && !widget.ownerMode) {
          DeskMenu.open(context, 'reviews', ReviewsPage(api: c.api));
        } else if (cat.startsWith('order')) {
          setState(() => tab = 3);
        }
      }
      Future<void>.delayed(const Duration(milliseconds: 300), _checkPopups);
    });
  }

  /// Page ids. The staff bottom bar shows Ana Sayfa / Masalar / Sipariş /
  /// Siparişler / Daha Fazla; Ürünler sits under Sipariş and Gider under
  /// Daha Fazla.
  static const _home = 6;

  @override
  void dispose() {
    DeskMenu.takeBack(this);
    c.removeListener(_checkPopups);
    name.dispose();
    phone.dispose();
    pickupTime.dispose();
    super.dispose();
  }

  void _dirty() { if (!_pendingCloudOrder) _pendingRequest = null; }
  int get count => cart.fold(0, (s, e) => s + e.qty);
  int get total => cart.fold(0, (s, e) => s + e.totalCents);

  void _add(Json product) {
    setState(() {
      _dirty();
      final id = product['id'];
      final index = cart.indexWhere((e) => e.productId == id && e.plain);
      if (index >= 0) {
        cart[index].qty++;
      } else {
        cart.add(CartEntry(product));
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(milliseconds: 700),
      content: Text('${product['name']} · sepete eklendi'),
    ));
  }

  int _customId = 0;

  /// "Özel Ürün" as on Nohut POS: own name and price, only for this order.
  Future<void> _addCustom() async {
    final v = await showModalBottomSheet<CartEntry>(context: context, isScrollControlled: true, showDragHandle: true,
        builder: (_) => CustomProductSheet(id: _customId - 1));
    if (v == null || !mounted) return;
    setState(() { _customId--; _dirty(); cart.add(v); });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(duration: const Duration(milliseconds: 700), content: Text('${v.name} · sepete eklendi')));
  }

  /// "−" on a product card: one less of the latest plain line of it.
  void _removeOne(Json product) {
    final i = cart.lastIndexWhere((e) => e.productId == product['id']);
    if (i < 0) return;
    setState(() {
      _dirty();
      if (cart[i].qty > 1) {
        cart[i].qty--;
      } else {
        cart.removeAt(i);
      }
    });
  }

  int _inCart(Json product) =>
      cart.where((e) => e.productId == product['id']).fold(0, (n, e) => n + e.qty);

  void _target(int table, Json? order) {
    setState(() {
      source = 'Masa';
      tableNumber = table;
      targetOrderId = order?['id'] as int?;
      tab = 1;
      _dirty();
    });
  }

  /// "Ürün Ekle" on an open bill, Masa or Gel-Al.
  void _addTo(Json order) {
    if (order['source'] == 'Masa') return _target(order['table'] as int, order);
    setState(() {
      source = 'Gel-Al';
      targetOrderId = order['id'] as int;
      joinAccount = null;
      tab = 1;
      _dirty();
    });
  }

  /// "Gel-Al #12 · Ayşe" of the bill the cart is added to.
  String get _targetName {
    final o = c.orders.where((o) => o['id'] == targetOrderId).firstOrNull;
    if (source == 'Masa') return 'Masa $tableNumber';
    final who = '${o?['customerName'] ?? ''}'.trim();
    return 'Gel-Al #${o?['dailyNumber'] ?? targetOrderId}${who.isEmpty ? '' : ' · $who'}';
  }

  /// A new order of this table still waits for Nohut POS: a second one would
  /// be refused there.
  Json? _waitingAt(int table) => c.orders.where((o) =>
      o['waitingOrder'] == true && o['source'] == 'Masa' && o['table'] == table).firstOrNull;

  Future<void> _chooseTable(int n) async {
    if (_waitingAt(n) case final o?) return _showOrder(o);
    final existing = c.orders.where((o) =>
        o['source'] == 'Masa' && o['table'] == n).firstOrNull;
    if (existing == null) {
      _target(n, null);
      return;
    }
    final selection = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Masa $n · Dolu'),
        content: const Text('Mevcut siparişi inceleyebilir veya yeni ürün ekleyebilirsiniz.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'show'),
            child: const Text('Siparişi Gör')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'add'),
            child: const Text('Ürün Ekle')),
        ],
      ),
    );
    if (!mounted) return;
    if (selection == 'show') _showOrder(existing);
    if (selection == 'add') _target(n, existing);
  }

  /// Edit a cart line. With several units each one is a tab (1, 2, … Hepsi),
  /// so one Dürüm can be without tomato and the other hot, in one go.
  Future<void> _edit(CartEntry line) async {
    if (line.partsEditable) {
      final lines = await editMenuLine(context, line, allowCut: _can('payments.take'));
      final at = cart.indexOf(line);
      if (lines == null || !mounted || at < 0) return;
      setState(() {
        _dirty();
        cart..removeAt(at)..insertAll(at, lines);
      });
      return;
    }
    final wrap = isWrap(line.name, line.product['category']);
    final each = line.qty > 1 && line.qty <= UnitChoices.maxPieces;
    final u = UnitChoices(each ? line.qty : 1, () {
      final c = UnitChoice.ofLine(note: line.note, removed: wrap ? line.removed : const [], wrap: wrap);
      return wrap ? c : (c..other = line.removed.join(', '));
    });
    final note = TextEditingController(text: u.note), removed = TextEditingController(text: u.other);
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, redraw) => SafeArea(child: Padding(
        padding: EdgeInsets.fromLTRB(20, 18, 20, MediaQuery.viewInsetsOf(ctx).bottom + 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Flexible(child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(line.qty > 1 ? '${line.name} · ${line.qty} adet' : line.name, textAlign: TextAlign.center,
            style: const TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 24)),
          if (dishText(line.product['description']).isNotEmpty)
            Text(dishText(line.product['description']), textAlign: TextAlign.center, style: TextStyle(color: ctx.nohut.muted)),
          const SizedBox(height: 10),
          if (each) ...[
            const Text('Hangisi?', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            const SizedBox(height: 6),
            UnitTabs(choices: u, onPick: (i) => redraw(() {
              u.at = i;
              note.text = u.note;
              removed.text = u.other;
            })),
            const SizedBox(height: 8),
          ],
          if (wrap) WrapOptions(
            removed: {for (final r in {for (final c in u.units) ...c.removed}) if (u.removedNow(r)) r}, spice: u.spice,
            onSpice: (s) => redraw(() => u.setSpice(s)), onRemoved: (r, on) => redraw(() => u.setRemoved(r, on))),
          const SizedBox(height: 8),
          PriceOptions(half: u.half, cut: u.cut, allowHalf: line.parts.isEmpty, allowCut: _can('payments.take'),
            onHalf: (v) => redraw(() => u.setHalf(v)), onCut: (v) => redraw(() => u.setCut(v))),
          const SizedBox(height: 10),
          TextField(key: const ValueKey('edit-note'), controller: note, maxLength: 480, onChanged: u.setNote,
            decoration: const InputDecoration(labelText: 'Ürün notu')),
          const SizedBox(height: 8),
          TextField(key: const ValueKey('edit-removed'), controller: removed, onChanged: u.setOther,
            decoration: InputDecoration(
              labelText: wrap ? 'Başka çıkarılacak (virgülle ayırın)' : 'Çıkarılacak malzemeler (virgülle ayırın)')),
          ]))),
          const SizedBox(height: 12),
          FilledButton(key: const ValueKey('edit-save'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Kaydet')),
        ]),
      ))),
    );
    if (result == true && mounted) {
      setState(() {
        _dirty();
        final groups = u.groups, at = cart.indexOf(line);
        if (at < 0) return;
        line.note = groups.first.choice.fullNote;
        line.removed = groups.first.choice.allRemoved;
        if (each) line.qty = groups.first.qty;
        cart.insertAll(at + 1, [for (final g in groups.skip(1))
          CartEntry(line.product, qty: g.qty, note: g.choice.fullNote, removed: g.choice.allRemoved)]);
      });
    }
    // Not disposed here: the sheet is still animating out and would read them.
    // A plain controller with no listeners is released with its widgets.
  }

  /// All Dürüm of the cart on one page.
  Future<void> _wraps() async {
    final lines = await openWrapBoard(context, [...cart]);
    if (lines == null || !mounted) return;
    setState(() {
      _dirty();
      cart..clear()..addAll(lines);
    });
  }

  /// Items already on the open account, one tap each (Ek Sipariş).
  Widget _quickRepeat() {
    final order = c.orders.where((o) => o['id'] == targetOrderId).firstOrNull;
    if (order == null) return const SizedBox.shrink();
    final counts = <String, int>{};
    for (final l in orderLines(order)) {
      final n = '${l['name'] ?? ''}';
      if (n.isEmpty) continue;
      counts[n] = (counts[n] ?? 0) + ((l['qty'] as num?)?.toInt() ?? 1);
    }
    final chips = <Widget>[];
    counts.forEach((n, q) {
      final product = c.products.where((p) => p['name'] == n).firstOrNull;
      if (product == null) return;
      chips.add(ActionChip(
        key: ValueKey('quick-add-${product['id']}'),
        avatar: const Icon(Icons.add, size: 18),
        label: Text('$n · $q'),
        onPressed: () => _add(product)));
    });
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.only(top: 12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Hesaptakiler · bir dokunuşla ekle', style: TextStyle(
          color: context.nohut.heading, fontSize: 13, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 6, children: chips),
      ]));
  }

  /// Çıkış Yap (owner 2026-12-19): asks once; in the cloud app it returns
  /// to the username + PIN sign-in.
  Future<void> _logout() async {
    final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Çıkış yapılsın mı?'),
      content: const Text('Tekrar girmek için kullanıcı adı ve PIN gerekir.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
        FilledButton.icon(key: const ValueKey('logout-confirm'), onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.logout), label: const Text('Çıkış Yap')),
      ]));
    if (yes != true || !mounted) return;
    final cloud = c.api.cloud != null;
    await c.api.logout();
    if (!mounted) return;
    if (cloud) {
      widget.onUnpair();
    } else {
      setState(() {});
    }
  }

  void _openWork([int initialTab = 0, String? add]) => DeskMenu.open(context, 'work-$initialTab', WorkPage(key: UniqueKey(), api: c.api, initialTab: initialTab, add: add));

  /// The menu as the shell last drew it, lent to the pages opened over it.
  Widget Function(String? open)? _menu;

  /// PIN for this phone. Windows checks the password and the PIN rules.
  Future<void> _changePin() async {
    final password = TextEditingController(), pin = TextEditingController();
    String? error;
    var busy = false;
    final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) => Padding(
        padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.viewInsetsOf(ctx).bottom + 22),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('PIN Değiştir', style: Theme.of(ctx).textTheme.headlineSmall),
          const SizedBox(height: 6),
          Text('Güvenlik için mevcut PIN’iniz de istenir.', style: TextStyle(color: ctx.nohut.muted)),
          const SizedBox(height: 14),
          TextField(key: const ValueKey('pin-password'), controller: password, obscureText: true,
            keyboardType: TextInputType.number, maxLength: 5,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: 'Mevcut PIN')),
          const SizedBox(height: 10),
          TextField(key: const ValueKey('pin-new'), controller: pin, obscureText: true, maxLength: 5,
            keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: 'Yeni PIN (5 hane)')),
          if (error != null) Padding(padding: const EdgeInsets.only(bottom: 8),
            child: Text(error!, style: TextStyle(color: ctx.nohut.danger))),
          FilledButton(onPressed: busy ? null : () async {
            if (password.text.isEmpty || pin.text.length != 5) {
              setSheet(() => error = 'Mevcut PIN’inizi ve 5 haneli yeni PIN’i girin.');
              return;
            }
            setSheet(() { busy = true; error = null; });
            try {
              await c.api.setPin(pin.text, password.text);
              if (ctx.mounted) Navigator.pop(ctx, true);
            } on FormatException catch (e) {
              setSheet(() { busy = false; error = e.message; });
            } catch (_) {
              setSheet(() { busy = false; error = _cloud ? 'Sunucuya ulaşılamadı.' : 'Windows POS’a ulaşılamadı.'; });
            }
          }, child: const Text('PIN Kaydet')),
        ]),
      )));
    // Let the sheet finish closing before its fields go away.
    await Future<void>.delayed(const Duration(milliseconds: 350));
    password.dispose();
    pin.dispose();
    if (ok == true && mounted) _message('PIN kaydedildi.');
  }

  Widget _homePage() {
    final busy = {for (final o in c.orders) if (o['source'] == 'Masa') o['table']}.length;
    return PersonelDashboard(
      key: ValueKey('home-${c.api.sessionEmployeeId}'),
      api: c.api,
      name: c.api.signedIn ? _signedInLabel() : null,
      busyTables: busy,
      liveOrders: LiveOrdersCard(
        orders: liveOrders(orders: c.orders, platforms: rows(c.state['trendyolGoOrders']), accounts: c.accounts, now: DateTime.now()),
        refused: refusedOrders(rows(c.state['waitingOrders'])),
        now: DateTime.now(), enabled: c.online, onAct: _live, onPlatform: _showPlatformOrder,
        onAll: () => setState(() => tab = 3)),
      openOrders: c.orders.length,
      onTables: () => setState(() => tab = 0),
      onNewOrder: () => setState(() => tab = 1),
      onOrders: () => setState(() => tab = 3),
      onWork: _openWork,
      onLogin: _login,
      online: c.online,
    );
  }

  String _initial() {
    final label = _signedInLabel().trim();
    return label.isEmpty ? '?' : upperTr(label.characters.first);
  }

  String _signedInLabel() {
    final id = c.api.sessionEmployeeId, own = c.api.cloud?.shownName ?? '';
    if (own.isNotEmpty) return own;
    final name = c.employees.where((e) => (e['localId'] ?? e['id']) == id).map((e) => '${e['name']}').firstOrNull;
    return name ?? c.api.sessionUser ?? 'Hesabım';
  }

  /// Native sign-in sheet (username + password), or PIN unlock when the
  /// session is only locked after idle time.
  Future<void> _login() async {
    final locked = c.api.sessionStatus == 'locked';
    final user = TextEditingController(), pass = TextEditingController();
    String? error;
    var busy = false, activate = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(builder: (sheet, set) => Padding(
        padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + MediaQuery.viewInsetsOf(sheet).bottom),
        child: AutofillGroup(child: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(locked ? 'Kilidi Aç' : 'Giriş Yap', style: Theme.of(sheet).textTheme.headlineSmall),
          const SizedBox(height: 4),
          Text(locked ? 'Oturumunuz kilitlendi. 5 haneli PIN’inizi girin.'
              : 'Kullanıcı adınız ve 5 haneli PIN’iniz ile giriş yapın.',
              style: Theme.of(sheet).textTheme.bodyMedium),
          const SizedBox(height: 16),
          if (!locked) TextField(controller: user, autofocus: true,
            autofillHints: const [AutofillHints.username], textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Kullanıcı adı', prefixIcon: Icon(Icons.person_outline))),
          if (!locked) const SizedBox(height: 12),
          TextField(controller: pass, obscureText: true, autofocus: locked,
                        keyboardType: TextInputType.number,
            maxLength: 5,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(labelText: 'PIN',
              prefixIcon: const Icon(Icons.lock_outline))),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 8),
            child: Text(error!, style: TextStyle(color: Theme.of(sheet).colorScheme.error))),
          const SizedBox(height: 16),
          FilledButton(onPressed: busy ? null : () async {
            set(() { busy = true; error = null; });
            try {
              if (locked) {
                await c.api.unlock(pin: pass.text.trim());
              } else {
                await c.api.login(user.text, pass.text);
              }
              HapticFeedback.lightImpact();
              if (sheet.mounted) Navigator.pop(sheet);
            } on FormatException catch (e) {
              HapticFeedback.heavyImpact();
              set(() { busy = false; error = e.message; });
            } catch (_) {
              set(() { busy = false; error = _cloud ? 'Sunucuya ulaşılamadı.' : 'Laptop bağlantısı kurulamadı.'; });
            }
          }, child: busy ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(locked ? 'Kilidi Aç' : 'Giriş Yap')),
          if (!locked) ...[
            const SizedBox(height: 6),
            TextButton.icon(
              key: const ValueKey('open-activation'),
              onPressed: busy ? null : () { activate = true; Navigator.pop(sheet); },
              icon: const Icon(Icons.key_outlined),
              label: const Text('İlk kez mi? Aktivasyon kodum var')),
          ],
        ])),
      )),
    );
    user.dispose();
    pass.dispose();
    if (activate && mounted) {
      await Navigator.of(context).push(MaterialPageRoute<bool>(
          builder: (_) => ActivationPage(api: c.api)));
    }
    if (mounted) setState(() => _dirty());
  }

  /// Signed in: the session decides who you are. Legacy shared mode only:
  /// the picker (the server ignores it whenever a session exists).
  int? get _actingStaff => c.api.signedIn ? c.api.sessionEmployeeId : selectedStaff;

  /// Gel-Al without a chosen account while people have an open one (owner
  /// 2026-12-22): add it to that person, or not. False: back to the cart.
  Future<bool> _askAccount() async {
    final typed = name.text.trim(), key = accountNameKey(typed);
    final accounts = [for (final a in c.accounts) if (a.named) a];
    if (source != 'Gel-Al' || joinAccount != null || accounts.isEmpty) return true;
    if (typed.isNotEmpty && !accounts.any((a) => accountNameKey(a.name) == key)) return true;
    final pick = await showModalBottomSheet<Object>(context: context, isScrollControlled: true, showDragHandle: true, builder: (ctx) => SafeArea(
      child: ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * .8), child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Açık hesaba eklensin mi?', style: Theme.of(ctx).textTheme.headlineSmall),
          Text(typed.isEmpty ? 'Kişiye dokunun ya da normal Gel-Al olarak gönderin.' : '$typed adında açık bir hesap var.',
              style: TextStyle(color: ctx.nohut.muted)),
          const SizedBox(height: 10),
          Flexible(child: ListView(shrinkWrap: true, children: [
            for (final a in accounts) if (typed.isEmpty || accountNameKey(a.name) == key) OpenAccountRow(account: a, onTap: () => Navigator.pop(ctx, a)),
          ])),
          const SizedBox(height: 8),
          OutlinedButton(key: const ValueKey('account-none'), onPressed: () => Navigator.pop(ctx, 'none'),
              child: Text(typed.isEmpty ? 'Hayır, normal Gel-Al' : 'Hayır, yeni hesap: $typed')),
        ])))));
    if (pick == null || !mounted) return false;
    if (pick is OpenAccount) setState(() { joinAccount = pick; name.clear(); _dirty(); });
    return true;
  }

  Future<void> _send() async {
    if (!_pendingCloudOrder && source == 'Rezervasyon') return _sendReservation();
    if (sending || (!_pendingCloudOrder && cart.isEmpty)) return;
    if (c.api.loginRequired && !c.api.signedIn) {
      _message('Sipariş için giriş yapın.');
      unawaited(_login());
      return;
    }
    if (_actingStaff == null) {
      _message(c.api.signedIn ? (_cloud ? 'Hesabınız bir personele bağlı değil. Yöneticinize başvurun.' : 'Hesabınız bir personele bağlı değil. Windows › Kullanıcılar.')
          : 'Önce giriş yapın veya personel adınızı seçin.');
      return;
    }
    if (!c.online) {
      _message(_cloud ? 'İnternet bağlantısı yok. Sipariş sepeti korundu.' : 'Laptop bağlantısı kesildi. Sipariş sepeti korundu.');
      return;
    }
    if (source == 'Masa' && targetOrderId == null && _pendingRequest == null && _waitingAt(tableNumber) != null) {
      _message('Bu masanın siparişi kasayı bekliyor. Kasa açılınca ürün ekleyebilirsiniz.');
      return;
    }
    if (targetOrderId == null && _pendingRequest == null && !await _askAccount()) return;
    if (!mounted || sending) return;
    _pendingRequest ??= {
      'requestId': requestId(),
      'expectedRevision': c.revision,
      'staffId': _actingStaff,
      'source': source,
      'table': source == 'Masa' ? tableNumber : null,
      if (_cloud && source == 'Masa') 'expectedTableOrderId': targetOrderId,
      if (targetOrderId != null) 'orderId': targetOrderId,
      if (targetOrderId == null || source == 'Masa') 'pickupChannel': pickupChannel,
      if (source == 'Gel-Al' && targetOrderId == null) 'serviceMode': serviceMode,
      if (source == 'Gel-Al' && targetOrderId == null)
        'customer': {
          if (joinAccount case final a?) 'accountOrderId': a.anyOrderId
          else 'name': name.text.trim(),
          if (!_cloud && joinAccount == null) 'phone': phone.text.trim(),
          'time': pickupTime.text.trim(),
        },
      'lines': cart.map((x) => x.asOrderLine(cloud: _cloud)).toList(),
    };
    setState(() { sending = true; if (_cloud) _pendingCloudOrder = true; });
    try {
      final number = await c.sendOrder(_pendingRequest!);
      if (!mounted) return;
      setState(() {
        cart.clear();
        targetOrderId = null;
        joinAccount = null;
        name.clear();
        phone.clear();
        pickupTime.clear();
        _pendingRequest = null;
        _pendingCloudOrder = false;
        tab = 3;
      });
      _message(c.waited ? 'Sipariş kaydedildi ✓ Kasa açılınca işlenir.' : 'Sipariş #$number kaydedildi ✓');
    } catch (e) {
      if (!mounted) return;
      if (_cloud && !('$e'.contains('order_pending'))) {
        setState(() { _pendingCloudOrder = false; _pendingRequest = null; });
      }
      if ('$e'.contains('Başka cihaz')) {
        _pendingRequest = null;
        await c.refresh();
      }
      _message(_pendingCloudOrder
          ? 'Kasa onayı bekleniyor. Aynı isteği kontrol edin; yeni sipariş göndermeyin.'
          : 'Sipariş onayı alınamadı: $e. Sepeti kontrol edin.');
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _sendReservation() async {
    if (sending) return;
    if (c.api.loginRequired && !c.api.signedIn) {
      _message('Rezervasyon için giriş yapın.');
      unawaited(_login());
      return;
    }
    setState(() => sending = true);
    try {
      final saved = await ReservationsPage.openForm(context, c, () => _actingStaff,
          lines: [for (final x in cart) x.asOrderLine()]);
      if (!mounted || !saved) return;
      setState(() {
        cart.clear();
        source = 'Masa';
        _pendingRequest = null;
      });
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message), duration: const Duration(seconds: 4)));
  }

  Future<void> _showAccount(OpenAccount account) => showOpenAccount(context, account,
    onOrder: _showOrder,
    onPrint: () async {
      final error = await c.orderAction({
        'requestId': requestId(), 'expectedRevision': c.revision, 'staffId': _actingStaff, 'action': 'printAccount',
        'orderId': account.anyOrderId, 'expectedDueCents': account.posDueCents});
      _message(error ?? '${account.name} · hesap fişi yazıcıya gönderildi ✓');
    });

  /// A name puts the order in Açık Hesaplar until it is paid. While typing,
  /// people with an open account are offered so both orders are one account.
  Widget _customerFields() {
    final nc = context.nohut;
    final joined = joinAccount;
    if (joined != null) {
      return Card(key: const ValueKey('cart-account'), child: ListTile(
        leading: const Icon(Icons.account_balance_wallet_outlined),
        title: Text(joined.name, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text('Açık hesabına eklenir · şu an ${money(joined.dueCents)}'),
        trailing: IconButton(key: const ValueKey('cart-account-clear'), tooltip: 'Vazgeç', icon: const Icon(Icons.close),
          onPressed: () => setState(() { joinAccount = null; _dirty(); }))));
    }
    final typed = accountNameKey(name.text);
    final matches = [for (final a in c.accounts) if (a.named) if (typed.isEmpty || accountNameKey(a.name).contains(typed)) a].take(6);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(key: const ValueKey('cart-customer'), controller: name, maxLength: 80,
        textCapitalization: TextCapitalization.words,
        onChanged: (_) => setState(_dirty),
        decoration: const InputDecoration(labelText: 'Müşteri adı (isteğe bağlı)', counterText: '',
          helperText: 'İsim yazılırsa ödenene kadar Açık Hesaplar’da durur.')),
      if (matches.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('Açık hesabı olanlar', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: nc.muted)),
        const SizedBox(height: 4),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final a in matches)
            ActionChip(key: ValueKey('cart-account-${a.anyOrderId}'), label: Text('${a.name} · ${money(a.dueCents)}'),
              onPressed: () => setState(() { joinAccount = a; name.clear(); _dirty(); })),
        ]),
      ],
      if (!_cloud) ...[
        const SizedBox(height: 8),
        TextField(controller: phone, keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'Telefon')),
      ],
    ]);
  }

  Future<void> _showOrder(Json order) async {
    final lines = billLines(order);
    final canEdit = _canEditLines && order['waitingOrder'] != true;
    final discounted = billDiscounted(order);
    final total = orderTotal(order);
    final paid = boardPaid(order);
    final due = boardDue(order);
    final local = order['id'] is int && const {'Masa', 'Gel-Al'}.contains(order['source']);
    final masa = order['source'] == 'Masa' && order['id'] is int;
    final settled = local && total > 0 && due == 0;
    final opened = DateTime.tryParse('${order['createdAt'] ?? ''}');
    Future<void> act(BuildContext ctx, Json payload, String ok) async {
      Navigator.pop(ctx);
      final error = await c.orderAction({
        'requestId': requestId(), 'expectedRevision': c.revision, 'staffId': _actingStaff,
        'orderId': order['id'], ...payload});
      _message(error ?? (c.waited ? 'Kaydedildi ✓ Kasa açılınca işlenir.' : ok));
    }
    // − / + (owner 2026-12-23). The taps are collected and sent once with
    // "Değişikliği Kaydet", because every change waits for Nohut POS.
    final counts = <String, int>{};
    var saving = false;
    Future<void> saveCounts(BuildContext ctx) async {
      saving = true;
      Navigator.pop(ctx);
      final done = <String, int>{};
      for (final line in lines) {
        final qty = counts[line.key];
        if (qty == null) continue;
        final error = await c.orderAction({
          'requestId': requestId(), 'expectedRevision': c.revision, 'staffId': _actingStaff, 'orderId': order['id'],
          'action': 'editLine', 'key': line.key, 'qty': qty, 'note': line.note, 'removed': line.removed,
          if (c.api.cloudMode) 'expectedOrder': billSeen(order, done.isEmpty ? total : totalAfter(order, done))});
        if (error != null) return _message('${line.name}: ${tr(error)}');
        done[line.key] = qty;
      }
      _message('Sipariş güncellendi ✓');
    }
    await showModalBottomSheet<void>(
      context: context, isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        final nc = ctx.nohut;
        Widget sumRow(String label, int cents, {Color? color, bool big = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(color: nc.muted, fontSize: big ? 15 : 13.5))),
            Text(money(cents), style: TextStyle(fontWeight: FontWeight.w800, fontSize: big ? 22 : 15, color: color ?? nc.heading)),
          ]));
        Widget secondary(Key key, IconData icon, String label, VoidCallback onTap) => SizedBox(
          height: 52,
          child: OutlinedButton.icon(key: key, onPressed: onTap,
            style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            icon: Icon(icon, size: 19), label: Text(label, overflow: TextOverflow.ellipsis)));
        return SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
          child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Icon(order['source'] == 'Masa' ? Icons.table_restaurant : Icons.shopping_bag_outlined, color: NohutStyle.gold),
                const SizedBox(width: 10),
                Expanded(child: Text(orderLabel(order), overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 22))),
                if (opened != null) Text(boardDuration(DateTime.now().difference(opened).inMinutes.clamp(0, 1 << 30)),
                  style: TextStyle(color: nc.muted, fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 12),
              if (order['waitingOrder'] == true || order['waitingItems'] is int) Padding(
                key: const ValueKey('order-waits'), padding: const EdgeInsets.only(bottom: 10),
                child: NohutPill(order['waitingOrder'] == true ? 'Kasa açılınca kaydedilir' : '+${order['waitingItems']} ürün kasa açılınca eklenir',
                  tone: NohutTone.warning)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(color: nc.card, borderRadius: BorderRadius.circular(14), border: Border.all(color: nc.outline)),
                child: Column(children: [
                  for (final line in lines)
                    InkWell(
                      key: ValueKey('bill-line-${line.key}'),
                      onTap: local && canEdit && line.editable && counts.isEmpty ? () async {
                        final edit = await editBillLine(ctx, line, allowPrice: paid == 0 && _can('payments.take'));
                        if (edit != null && ctx.mounted) await act(ctx, edit, edit['qty'] == 0 ? '${line.name} iptal edildi ✓' : '${line.name} güncellendi ✓');
                      } : null,
                      child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (!(local && canEdit && line.editable)) ...[
                      Container(width: 30, alignment: Alignment.center, padding: const EdgeInsets.symmetric(vertical: 2),
                        decoration: BoxDecoration(color: NohutStyle.goldSoft, borderRadius: BorderRadius.circular(8)),
                        child: Text('${line.qty}×', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xff3d300b)))),
                      const SizedBox(width: 10),
                      ],
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(line.name, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15,
                          decoration: counts[line.key] == 0 ? TextDecoration.lineThrough : null)),
                        for (final p in line.parts)
                          Text('› ${menuPartText(p)}', style: TextStyle(color: nc.muted, fontSize: 12.5)),
                        if (line.parts.isEmpty && _dishOf(line.name).isNotEmpty)
                          Text(_dishOf(line.name), style: TextStyle(color: nc.muted, fontSize: 12.5)),
                        if (line.removed.isNotEmpty)
                          Text('Çıkarılan: ${line.removed.join(', ')}', style: TextStyle(color: nc.muted, fontSize: 12.5)),
                        if (line.note.trim().isNotEmpty)
                          Text(line.note, style: TextStyle(color: nc.muted, fontSize: 12.5)),
                      ])),
                      const SizedBox(width: 8),
                      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          Text(money(line.unit * (counts[line.key] ?? line.qty)), style: const TextStyle(fontWeight: FontWeight.w700)),
                          if (local && canEdit && line.editable)
                            Padding(padding: const EdgeInsetsDirectional.only(start: 8), child: Icon(Icons.edit_outlined, size: 17, color: nc.muted)),
                        ]),
                        if (local && canEdit && line.editable) ...[
                          const SizedBox(height: 6),
                          QtyStepper(id: line.key, qty: counts[line.key] ?? line.qty, onStep: (by) => setSheet(() {
                            final n = ((counts[line.key] ?? line.qty) + by).clamp(0, 1000);
                            n == line.qty ? counts.remove(line.key) : counts[line.key] = n;
                          })),
                        ],
                      ]),
                    ]))),
                ]),
              ),
              const SizedBox(height: 12),
              if (order['discount'] is Map && order['grossCents'] is int)
                Padding(padding: const EdgeInsets.only(bottom: 4), child: NohutPill(
                  'İndirim %${(order['discount'] as Map)['percent']} · −${money((order['grossCents'] as int) - total)}'
                  '${'${(order['discount'] as Map)['reason'] ?? ''}'.isEmpty ? '' : ' · ${(order['discount'] as Map)['reason']}'}',
                  tone: NohutTone.warning)),
              sumRow('Toplam', counts.isEmpty ? total : totalAfter(order, counts), big: true),
              // Nothing else runs on the old amounts while a change is open.
              if (counts.isNotEmpty) ...[
                const SizedBox(height: 12),
                SizedBox(height: 58, child: FilledButton.icon(key: const ValueKey('save-counts'),
                  style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  onPressed: () => saveCounts(ctx), icon: const Icon(Icons.check),
                  label: const Text('Değişikliği Kaydet', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)))),
                TextButton(key: const ValueKey('undo-counts'), onPressed: () => setSheet(counts.clear), child: const Text('Vazgeç')),
              ] else ...[
              if (local) ...[
                sumRow('Ödenen', paid, color: nc.success),
                sumRow('Kalan', due, color: due > 0 ? nc.danger : nc.success),
                for (final w in rows(order['waitingPayments']))
                  Padding(padding: const EdgeInsets.only(top: 4), child: NohutPill(
                    '${money((w['amountCents'] as num).toInt())} ${w['method'] ?? ''} · ${w['by'] ?? ''} · Kasa açılınca işlenir',
                    key: ValueKey('waiting-${w['requestId']}'), tone: NohutTone.warning, maxLines: 3)),
                if (order['refusedPayment'] case final Map w)
                  Padding(padding: const EdgeInsets.only(top: 4), child: NohutPill(
                    '${money((w['amountCents'] as num).toInt())} ${w['method'] ?? ''} · ${w['by'] ?? ''} · Kasa kaydetmedi, tekrar kontrol edin',
                    key: const ValueKey('refused-payment'), tone: NohutTone.danger, maxLines: 3)),
              ],
              const SizedBox(height: 14),
              // Owner 2026-12-22: easy to find; starts the delivery time card.
              if (local && order['deliveredAt'] == null) ...[
                SizedBox(height: 52, child: FilledButton.tonalIcon(
                  key: const ValueKey('deliver-order'),
                  style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  onPressed: () => act(ctx, {'action': 'status', 'status': 'Teslim Edildi'}, 'Teslim Edildi olarak işaretlendi ✓'),
                  icon: const Icon(Icons.room_service_outlined),
                  label: const Text('Teslim Edildi', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
                const SizedBox(height: 10),
              ] else if (local) Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(children: [
                Icon(Icons.check_circle, size: 18, color: nc.success), const SizedBox(width: 6),
                Text('Teslim edildi', style: TextStyle(color: nc.success, fontWeight: FontWeight.w700)),
              ])),
              if (local && due > 0)
                SizedBox(height: 58, child: FilledButton.icon(
                  key: const ValueKey('pay-order'),
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xff1F7A52), foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  onPressed: () async { Navigator.pop(ctx); await _pay(order); },
                  icon: const Icon(Icons.payments_outlined),
                  label: Text('Ödeme Al · ${money(due)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)))),
              if (masa && settled) ...[
                const SizedBox(height: 10),
                SizedBox(height: 56, child: FilledButton.icon(
                  key: const ValueKey('close-order'),
                  style: FilledButton.styleFrom(backgroundColor: NohutStyle.gold, foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  onPressed: () => act(ctx, {'action': 'close'}, 'Hesap kapatıldı, masa boşaldı ✓'),
                  icon: const Icon(Icons.task_alt),
                  label: const Text('Hesabı Kapat · Masayı Boşalt', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
              ],
              const SizedBox(height: 10),
              GridView.count(
                crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: 3.2,
                children: [
                  if (local)
                    secondary(const ValueKey('add-to-table'), Icons.add, 'Ürün Ekle', () {
                      Navigator.pop(ctx);
                      _addTo(order);
                    }),
                  if (local && due > 0 && !discounted)
                    secondary(const ValueKey('pay-products'), Icons.checklist, 'Ürün Seçerek Öde', () async {
                      final shares = await pickProductsToPay(ctx, order);
                      if (shares == null || !ctx.mounted) return;
                      Navigator.pop(ctx);
                      await _pay(order, shares: shares);
                    }),
                  if (local && due > 0 && !discounted)
                    secondary(const ValueKey('split-bill'), Icons.groups_outlined, 'Hesabı Böl',
                      () { Navigator.pop(ctx); unawaited(_split(order)); }),
                  if (masa && order['table'] is int)
                    secondary(const ValueKey('move-table'), Icons.swap_horiz, 'Masa Değiştir', () async {
                      final to = await pickFreeTable(ctx, c.orders, order['table'] as int);
                      if (to != null && ctx.mounted) await act(ctx, {'action': 'move', 'table': to}, 'Hesap Masa $to’e taşındı ✓');
                    }),
                  if (local && paid == 0 && (order['guestChecks'] as List? ?? const []).isEmpty)
                    secondary(const ValueKey('discount-order'), Icons.percent,
                      order['discount'] is Map ? 'İndirim %${(order['discount'] as Map)['percent']}' : 'İndirim %',
                      () async { Navigator.pop(ctx); await _discount(order); }),
                  if (order['id'] is int)
                    secondary(const ValueKey('print-order'), Icons.print_outlined, 'Fiş Yazdır',
                      () => act(ctx, {'action': 'printOrder'}, 'Fiş yazıcıya gönderildi ✓')),
                ],
              ),
              ],
            ],
          )),
        ),
      ));
      }),
    );
    if (counts.isNotEmpty && !saving) _message('Değişiklik kaydedilmedi.');
  }

  /// "Nakit" of Şu Anki Siparişler (owner 2026-12-23): the whole rest in cash,
  /// one question instead of the payment page.
  Future<void> _payCash(Json order) async {
    final due = boardDue(order);
    if (due <= 0) return _message('Bu hesapta kalan ödeme yok.');
    var print = true;
    final ok = await showDialog<bool>(context: context, builder: (d) => StatefulBuilder(builder: (d, set) => AlertDialog(
      icon: const Icon(Icons.payments_outlined, size: 34, color: NohutStyle.gold),
      title: Text('${money(due)} nakit alındı mı?', textAlign: TextAlign.center),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(orderLabel(order), textAlign: TextAlign.center),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: print, onChanged: (v) => set(() => print = v), title: const Text('Fiş yazdır')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('cash-confirm'), onPressed: () => Navigator.pop(d, true), child: const Text('Nakit Aldım')),
      ])));
    if (ok != true || !mounted) return;
    final error = await c.orderAction({'requestId': requestId(), 'expectedRevision': c.revision, 'staffId': _actingStaff,
      'orderId': order['id'], 'action': 'pay', 'method': 'Nakit', 'amountCents': due, 'confirmed': true, 'printReceipt': print});
    _message(error ?? (c.waited ? '${money(due)} Nakit kaydedildi ✓ Kasa açılınca işlenir.'
        : '${money(due)} Nakit ödeme alındı ✓${order['source'] == 'Masa' ? ' · Hesabı kapatabilirsiniz' : ''}'));
  }

  /// Ödeme Al (owner 2026-12-21): Personel with payments.take records a cash
  /// or card payment; Nohut POS confirms it (a card is the physical terminal).
  Future<bool> _pay(Json order, {Map<String, int>? shares, Json? guest}) async {
    // Chosen products are paid exactly; a person pays at most their share.
    final due = shares?.values.fold<int>(0, (n, v) => n + v) ?? (guest == null ? boardDue(order) : guestDue(guest));
    final amount = TextEditingController(text: (due / 100).toStringAsFixed(2).replaceAll('.', ','));
    final received = TextEditingController();
    final cashPart = TextEditingController();
    var method = 'Nakit';
    var print = true;
    int? cents(String t) {
      final v = double.tryParse(t.trim().replaceAll('.', '').replaceAll(',', '.'));
      return v == null ? null : (v * 100).round();
    }
    final ok = await showDialog<bool>(context: context, builder: (dctx) => StatefulBuilder(builder: (dctx, setLocal) {
      final a = cents(amount.text);
      final r = method == 'Nakit' ? cents(received.text) : null;
      final cash = method == 'Karışık' ? cents(cashPart.text) : null;
      final valid = a != null && a > 0 && a <= due && (r == null || r >= a) &&
          (method != 'Karışık' || cash != null && cash > 0 && cash < a);
      return AlertDialog(
        title: Text('Ödeme Al · ${guest == null ? orderLabel(order) : guest['name'] ?? 'Kişi'}'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${shares == null ? 'Kalan' : 'Seçilen ürünler'}: ${money(due)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
          const SizedBox(height: 10),
          SegmentedButton<String>(
            key: const ValueKey('pay-method'),
            segments: const [
              ButtonSegment(value: 'Nakit', icon: Icon(Icons.payments_outlined), label: Text('Nakit')),
              ButtonSegment(value: 'Kart', icon: Icon(Icons.credit_card), label: Text('Kart')),
              ButtonSegment(value: 'Karışık', icon: Icon(Icons.call_split), label: Text('Karışık')),
            ],
            showSelectedIcon: false,
            selected: {method}, onSelectionChanged: (v) => setLocal(() => method = v.first)),
          const SizedBox(height: 10),
          TextField(key: const ValueKey('pay-amount'), controller: amount, readOnly: shares != null,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Tutar (₺)'), onChanged: (_) => setLocal(() {})),
          if (method == 'Nakit') ...[
            const SizedBox(height: 10),
            TextField(key: const ValueKey('pay-received'), controller: received,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Alınan nakit (isteğe bağlı)'), onChanged: (_) => setLocal(() {})),
            if (a != null && r != null && r >= a)
              Padding(padding: const EdgeInsets.only(top: 6), child: Text('Para üstü: ${money(r - a)}',
                key: const ValueKey('pay-change'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          ],
          if (method == 'Karışık') ...[
            const SizedBox(height: 10),
            TextField(key: const ValueKey('pay-cash-part'), controller: cashPart,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Nakit kısmı (₺)'), onChanged: (_) => setLocal(() {})),
            if (valid) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Nakit ${money(cash!)} · Kart ${money(a - cash)}',
              key: const ValueKey('pay-mixed'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          ],
          if (method != 'Nakit')
            const Padding(padding: EdgeInsets.only(top: 6), child: Text('Kartı POS cihazından çekip onaylandıktan sonra kaydedin.')),
          if (a != null && a > due) const Text('Tutar kalan borçtan fazla olamaz.', style: TextStyle(color: Color(0xffB3261E))),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: print, onChanged: (v) => setLocal(() => print = v),
            title: const Text('Fiş yazdır')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dctx, false), child: const Text('Vazgeç')),
          FilledButton(key: const ValueKey('pay-confirm'), onPressed: valid ? () => Navigator.pop(dctx, true) : null,
            child: Text(a == null ? 'Kaydet' : '${money(a)} $method Kaydet')),
        ],
      );
    }));
    if (ok != true) return false;
    final a = cents(amount.text)!;
    final r = method == 'Nakit' ? cents(received.text) : null;
    final cash = method == 'Karışık' ? cents(cashPart.text) : null;
    final id = requestId();
    final error = await c.orderAction({
      'requestId': id, 'expectedRevision': c.revision, 'staffId': _actingStaff,
      'orderId': order['id'], 'amountCents': a, 'confirmed': true,
      if (shares != null) ...{'action': 'payProducts', 'method': method, 'shares': shares}
      else if (cash != null) ...{'action': 'payMixed', 'printReceipt': print}
      else ...{'action': 'pay', 'method': method, 'printReceipt': print},
      if (guest != null) 'guestId': guest['id'],
      if (cash != null) 'cashCents': cash,
      if (r != null) 'receivedCents': r,
    });
    String? printError;
    if (error == null && shares != null && print && !c.waited) {
      // The slip of only these products; the payment itself is already saved.
      printError = await c.orderAction({'requestId': requestId(), 'expectedRevision': c.revision, 'staffId': _actingStaff,
        'action': 'printProductPayment', 'orderId': order['id'], 'paymentId': id});
    }
    _message(error ?? (c.waited ? '${money(a)} $method kaydedildi ✓ Kasa açılınca işlenir.' : null) ?? '${money(a)} $method ödeme alındı ✓${printError != null ? ' · Fiş yazdırılamadı: $printError'
        : a == boardDue(order) && order['source'] == 'Masa' ? ' · Hesabı kapatabilirsiniz' : ''}');
    return error == null;
  }

  /// Correcting a taken order needs "Siparişi düzeltme", as on the server.
  bool get _canEditLines => _can('orders.edit');
  bool _can(String grant) {
    final info = c.api.cloud?.info;
    if (info != null) return info.isOwner || info.grants.contains(grant);
    final session = c.api.sessionInfo['session'];
    if (session is Map && session['grants'] is List) return (session['grants'] as List).contains(grant);
    return !c.api.loginRequired;
  }

  /// Hesabı Böl: stays open after each step, with the bill as the POS has it.
  Future<void> _split(Json first) async {
    Json? order = first;
    while (order != null && mounted && boardDue(order) > 0) {
      final choice = await showSplitBill(context, order);
      if (choice == null || !mounted) return;
      if (choice.guest != null) {
        if (!await _pay(order, guest: choice.guest)) return;
      } else {
        final error = await c.orderAction({'requestId': requestId(), 'expectedRevision': c.revision, 'staffId': _actingStaff,
          'orderId': order['id'], ...choice.payload!});
        _message(error ?? choice.done);
        if (error != null) return;
      }
      order = c.orders.where((o) => o['id'] == first['id']).firstOrNull;
    }
  }

  /// Owner rule 2026-12-18: everyone allowed to take payment may give a %
  /// discount with a reason, before any payment (server checks payments.take).
  Future<void> _discount(Json order) async {
    final current = order['discount'] is Map ? order['discount'] as Map : null;
    final percent = TextEditingController(text: '${current?['percent'] ?? ''}');
    final reason = TextEditingController(text: '${current?['reason'] ?? ''}');
    // One product instead of the whole bill (owner 2026-12-22): written into
    // the line's note, and Nohut POS works out the price.
    final lines = _canEditLines ? billLines(order).where((l) => l.editable).toList() : const <BillLine>[];
    BillLine? only;
    var byProduct = false;
    final result = await showDialog<int>(
      context: context,
      builder: (dctx) => StatefulBuilder(builder: (dctx, setLocal) {
        final p = int.tryParse(percent.text.trim());
        final gross = byProduct ? only?.total ?? 0 : order['grossCents'] is int ? order['grossCents'] as int : orderTotal(order);
        final valid = p != null && p >= 1 && p <= 100 && reason.text.trim().length >= 2 && (!byProduct || only != null);
        return AlertDialog(
          title: const Text('İndirim %'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (lines.isNotEmpty) ...[
              SegmentedButton<bool>(showSelectedIcon: false, segments: const [
                ButtonSegment(value: false, label: Text('Tüm hesap')), ButtonSegment(value: true, label: Text('Yalnız ürün')),
              ], selected: {byProduct}, onSelectionChanged: (v) => setLocal(() => byProduct = v.first)),
              const SizedBox(height: 10),
            ],
            if (byProduct) ...[
              for (final l in lines) ListTile(key: ValueKey('discount-line-${l.key}'), dense: true, contentPadding: EdgeInsets.zero,
                leading: Icon(only?.key == l.key ? Icons.radio_button_checked : Icons.radio_button_off, color: dctx.nohut.heading),
                title: Text('${l.qty} × ${l.name}', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: priceOfNote(l.note).changesPrice ? Text(priceOfNote(l.note).full) : null,
                trailing: Text(money(l.total)), onTap: () => setLocal(() => only = l)),
              const SizedBox(height: 8),
            ],
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final n in const [5, 10, 15, 20, 25, 50, 100])
                ChoiceChip(label: Text('%$n'), selected: p == n,
                    onSelected: (_) => setLocal(() => percent.text = '$n')),
            ]),
            const SizedBox(height: 10),
            TextField(key: const ValueKey('discount-percent'), controller: percent, keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Yüzde'), onChanged: (_) => setLocal(() {})),
            const SizedBox(height: 10),
            TextField(key: const ValueKey('discount-reason'), controller: reason, maxLength: 120,
                decoration: const InputDecoration(labelText: 'Sebep (zorunlu)'), onChanged: (_) => setLocal(() {})),
            if (p != null && p >= 1 && p <= 100 && !(byProduct && (only == null || priceOfNote(only!.note).cut > 0)))
              Text('${money(gross)} − ${money((gross * p / 100).round())} = ${money(gross - (gross * p / 100).round())}'),
          ])),
          actions: [
            if (byProduct ? only != null && priceOfNote(only!.note).cut > 0 : current != null) TextButton(onPressed: () => Navigator.pop(dctx, 0), child: const Text('İndirimi Kaldır')),
            TextButton(onPressed: () => Navigator.pop(dctx), child: const Text('Vazgeç')),
            FilledButton(onPressed: valid ? () => Navigator.pop(dctx, p) : null, child: const Text('Uygula')),
          ],
        );
      }),
    );
    if (result == null) return;
    final line = byProduct ? only : null, why = reason.text.trim();
    final before = line == null ? const PriceNote() : priceOfNote(line.note);
    final error = await c.orderAction({
      'requestId': requestId(),
      'expectedRevision': c.revision,
      'staffId': _actingStaff,
      'orderId': order['id'],
      if (line == null) ...{'action': 'discount', 'percent': result, 'reason': why}
      else ...{'action': 'editLine', 'key': line.key, 'qty': line.qty, 'removed': line.removed,
        'note': noteWithSpice(PriceNote(half: before.half, cut: result, text: result == 0 || before.text.contains(why) ? before.text
            : [why, if (before.text.isNotEmpty) before.text].join(' · ')).full, spiceOf(line.note))},
    });
    _message(error ?? (result == 0 ? 'İndirim kaldırıldı ✓' : 'İndirim %$result uygulandı ✓'));
  }

  Widget _tablePage(double width) {
    final now = DateTime.now();
    return ListView(padding: isDesk(context) ? const EdgeInsets.fromLTRB(24, 16, 24, 28) : const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
      _heading('Masalar', 'Boş masaya dokunun: yeni sipariş. Dolu masaya dokunun: hesap ve ödeme.'),
      const SizedBox(height: 12),
      DeskSplit(leftFlex: 6, rightFlex: 5, left: [
        // The whole room is in sight, whatever the height of the window.
        Align(alignment: AlignmentDirectional.topStart, child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isDesk(context) ? ((MediaQuery.sizeOf(context).height - 260) / .9).clamp(380, 900) : double.infinity),
          child: FloorPlanView(orders: c.orders, plan: c.state['floorPlan'], onTable: _chooseTable))),
      ], right: [
      if (!isDesk(context)) const SizedBox(height: 12),
      TablesSummary(orders: c.orders, now: now),
      const SizedBox(height: 10),
      FilledButton.tonalIcon(
        key: const ValueKey('tables-new-pickup'),
        onPressed: () => setState(() {
          source = 'Gel-Al';
          targetOrderId = null;
          tab = 1;
          _dirty();
        }),
        icon: const Icon(Icons.takeout_dining_outlined),
        label: const Text('Gel-Al Siparişi Oluştur'),
      ),
      OpenOrderLists(orders: c.orders, now: now, onTap: _showOrder, accounts: c.accounts, onAccount: _showAccount),
      ]),
    ]);
  }

  Widget _menuPage(double width) {
    final items = c.products.where((p) {
      final text = '${p['name'] ?? ''}'.toLowerCase();
      final group = '${p['category'] ?? p['group'] ?? 'Diğer'}';
      return text.contains(query.toLowerCase()) &&
          (category == 'Tümü' || group == category);
    }).toList();
    final found = menuCategoriesOf(c.products);
    // Always there, so a missing campaign list is explained, not silent.
    final categories = ['Tümü', if (!found.contains('campaign')) 'campaign', ...found];
    final columns = width >= 1100 ? 4 : width >= 750 ? 3 :
        width >= 480 ? 2 : 1;
    final search = TextField(
      decoration: const InputDecoration(
        hintText: 'Ürün ara…',
        prefixIcon: Icon(Icons.search),
        isDense: true),
      onChanged: (s) => setState(() => query = s),
    );
    final custom = OutlinedButton.icon(key: const ValueKey('custom-product'), onPressed: _addCustom,
        icon: const Icon(Icons.post_add), label: const Text('Özel Ürün Ekle'));
    return ListView(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 3),
        child: Column(crossAxisAlignment: isDesk(context) ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [
          _heading('Ürünler', source == 'Masa'
              ? 'Masa $tableNumber ${targetOrderId == null ? '· Yeni' : '· Ek sipariş'}'
              : source == 'Rezervasyon' ? 'Rezervasyon · ön sipariş'
              : targetOrderId == null ? 'Gel-Al · Yeni sipariş' : '$_targetName · Ek sipariş'),
          // Staff reach Ürünler and Sepet from one Sipariş tab.
          if (!widget.ownerMode && count > 0 && !isDesk(context)) ...[
            const SizedBox(height: 8),
            SizedBox(width: double.infinity, child: FilledButton.tonal(
              key: const ValueKey('go-cart'),
              onPressed: () {
                // "sepete eklendi" notes would cover the send button.
                ScaffoldMessenger.of(context).hideCurrentSnackBar();
                setState(() => tab = 2);
              },
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.shopping_cart_outlined, size: 18),
                const SizedBox(width: 8),
                Flexible(child: Text('Sepete Git · $count ürün · ${money(total)}',
                    overflow: TextOverflow.ellipsis)),
              ]))),
          ],
          const SizedBox(height: 11),
          if (isDesk(context)) Row(children: [Expanded(child: search), const SizedBox(width: 10), custom])
          else ...[search, const SizedBox(height: 8), custom],
          const SizedBox(height: 8),
          SizedBox(height: 48, child: ListView(
            scrollDirection: Axis.horizontal,
            children: [for (final group in categories)
              Padding(padding: const EdgeInsetsDirectional.only(end: 6),
                child: ChoiceChip(
                  label: Text(menuCategoryLabel(group)),
                  selected: group == category,
                  onSelected: (_) => setState(() => category = group))),
            ],
          )),
        ]),
      ),
      if (items.isEmpty)
        Padding(padding: const EdgeInsets.all(16), child: category == 'campaign' && query.isEmpty
          ? const Card(child: NohutEmpty(icon: Icons.local_offer_outlined, message: 'Şu an satışta kampanya yok. '
              'Kampanyalar Nohut POS’taki listeden gelir; tarihi geçen veya kapalı olan burada görünmez.'))
          : const Center(child: Text('Ürün bulunamadı.')))
      else GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.all(13),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisExtent: items.any((p) => cardText(p).isNotEmpty) ? 140 : cart.isEmpty ? 113 : 124,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10),
              itemCount: items.length,
              itemBuilder: (ctx, i) {
                final product = items[i];
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(11),
                    child: Row(children: [
                      Expanded(child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${product['name']}', maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 16)),
                          if (cardText(product).isNotEmpty)
                            GestureDetector(key: ValueKey('dish-${product['id']}'), onTap: () => _showDish(product),
                              child: Text(cardText(product), maxLines: 2, overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12.5, color: context.nohut.muted))),
                          const SizedBox(height: 5),
                          Text(money(asCents(product['price'])),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.secondary,
                              fontWeight: FontWeight.w800)),
                        ],
                      )),
                      const SizedBox(width: 6),
                      if (_inCart(product) > 0) ...[
                        IconButton.outlined(
                          visualDensity: VisualDensity.compact,
                          key: ValueKey('product-minus-${product['id']}'),
                          tooltip: 'Bir azalt',
                          onPressed: () => _removeOne(product),
                          icon: const Icon(Icons.remove),
                        ),
                        SizedBox(width: 26, child: Text('${_inCart(product)}', textAlign: TextAlign.center,
                            key: ValueKey('product-count-${product['id']}'),
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17))),
                      ],
                      IconButton.filled(
                        tooltip: 'Sepete Ekle',
                        key: ValueKey('product-add-${product['id']}'),
                        onPressed: () => _add(product),
                        icon: const Icon(Icons.add),
                      ),
                    ]),
                  ),
                );
              },
            ),
    ]);
  }

  String _dishOf(String name) => dishText(c.products.where((p) => p['name'] == name).firstOrNull?['description']);

  /// The whole description of a dish, with one tap to add it.
  Future<void> _showDish(Json product) => showModalBottomSheet<void>(context: context, builder: (ctx) => SafeArea(child: Padding(
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${product['name']}', style: const TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 24)),
      const SizedBox(height: 8),
      Text(dishText(product['description']), style: const TextStyle(fontSize: 16, height: 1.4)),
      const SizedBox(height: 14),
      FilledButton.icon(onPressed: () { Navigator.pop(ctx); _add(product); }, icon: const Icon(Icons.add),
        label: Text('Sepete Ekle · ${money(asCents(product['price']))}')),
    ]))));

  Widget _cartLine(CartEntry line) {
    final nc = context.nohut;
    final nth = cart.where((e) => e.productId == line.productId).toList().indexOf(line);
    final kid = nth <= 0 ? '${line.productId}' : '${line.productId}-$nth';
    final details = [
      if (line.removed.isNotEmpty) 'Çıkar: ${line.removed.join(', ')}',
      if (line.note.trim().isNotEmpty) line.note.trim(),
    ];
    final dish = line.parts.isEmpty ? dishText(line.product['description']) : '';
    return Card(margin: const EdgeInsets.only(bottom: 8), child: Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 8, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(line.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16.5)),
            const SizedBox(height: 2),
            Text('${line.qty} × ${money(line.unitCents)}',
              style: TextStyle(color: nc.muted, fontSize: 13)),
          ])),
          Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: Text(money(line.totalCents),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
        ]),
        for (final p in line.parts)
          Padding(padding: const EdgeInsets.only(top: 3), child: Text('› ${menuPartText(p)}', style: TextStyle(color: nc.muted, fontSize: 13))),
        if (dish.isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 3), child: Text(dish, style: TextStyle(color: nc.muted, fontSize: 13))),
        if (details.isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text(details.join(' · '),
            key: ValueKey('cart-details-$kid'),
            style: TextStyle(color: nc.heading, fontSize: 13, fontWeight: FontWeight.w600))),
        const SizedBox(height: 6),
        Row(children: [
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(24)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                key: ValueKey('cart-minus-$kid'),
                tooltip: line.qty == 1 ? 'Sepetten çıkar' : 'Bir azalt',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() {
                  _dirty();
                  line.qty--;
                  if (line.qty == 0) cart.remove(line);
                }),
                icon: Icon(line.qty == 1 ? Icons.delete_outline : Icons.remove)),
              SizedBox(width: 28, child: Text('${line.qty}', textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
              IconButton(
                key: ValueKey('cart-plus-$kid'),
                tooltip: 'Bir artır',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() {
                  _dirty();
                  line.qty++;
                }),
                icon: const Icon(Icons.add)),
            ])),
          Expanded(child: Align(alignment: AlignmentDirectional.centerEnd, child: TextButton.icon(
            onPressed: () => _edit(line),
            icon: const Icon(Icons.edit_note_outlined),
            label: Text(details.isNotEmpty ? 'Düzenle' : line.partsEditable ? 'Ürünleri düzenle' : isWrap(line.name, line.product['category']) ? 'Çıkar / Acı / Not' : 'Not / Malzeme', overflow: TextOverflow.ellipsis)))),
        ]),
      ]),
    ));
  }

  Widget _cartPage(double width) {
    final nc = context.nohut;
    final addition = source != 'Rezervasyon' && targetOrderId != null;
    return Column(children: [
      Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(15, 15, 15, 8), children: [
      Row(children: [
        Expanded(child: _heading('Sipariş Sepeti', '$count ürün', always: true)),
        if (!widget.ownerMode && cart.isNotEmpty && !isDesk(context))
          TextButton.icon(key: const ValueKey('add-more'), onPressed: () => setState(() => tab = 1),
            icon: const Icon(Icons.add), label: const Text('Ürün Ekle')),
      ]),
      const SizedBox(height: 14),
      SegmentedButton<String>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: 'Masa', label: Text('Masa')),
          ButtonSegment(value: 'Gel-Al', label: Text('Gel-Al')),
          ButtonSegment(value: 'Rezervasyon', label: Text('Rezervasyon')),
        ],
        selected: {source},
        onSelectionChanged: (x) => setState(() {
          source = x.first;
          targetOrderId = null;
          _dirty();
        }),
      ),
      const SizedBox(height: 14),
      if (source == 'Masa')
        DropdownButtonFormField<int>(
          value: tableNumber,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Masa'),
          items: [for (var n = 1; n <= 5; n++)
            DropdownMenuItem(value: n, child: Text('Masa $n'))],
          onChanged: (n) {
            if (n == null) return;
            final active = c.orders.where((o) =>
                o['source'] == 'Masa' && o['table'] == n).firstOrNull;
            setState(() {
              tableNumber = n;
              targetOrderId = active?['id'] is int ? active!['id'] as int : null;
              _dirty();
            });
          },
        ),
      if (source == 'Gel-Al' && !addition) ...[
        DropdownButtonFormField<String>(
          value: pickupChannel,
          decoration: const InputDecoration(labelText: 'Teslim alma'),
          items: const [
            DropdownMenuItem(value: 'Tezgahtan', child: Text('Tezgahtan')),
            DropdownMenuItem(value: 'Telefon', child: Text('Telefon')),
          ],
          onChanged: (s) => setState(() {
            pickupChannel = s ?? 'Tezgahtan';
            _dirty();
          }),
        ),
        const SizedBox(height: 9),
        DropdownButtonFormField<String>(
          key: const ValueKey('service-mode'),
          value: serviceMode,
          decoration: const InputDecoration(labelText: 'Servis'),
          items: const [
            DropdownMenuItem(value: 'Paket', child: Text('Paket')),
            DropdownMenuItem(value: 'Yerinde', child: Text('Yerinde (ödeme = teslim)')),
          ],
          onChanged: (s) => setState(() {
            serviceMode = s ?? 'Paket';
            _dirty();
          }),
        ),
        const SizedBox(height: 9),
        _customerFields(),
        const SizedBox(height: 8),
        TextField(controller: pickupTime,
          keyboardType: TextInputType.datetime,
          decoration: const InputDecoration(labelText: 'Teslim saati (isteğe bağlı)')),
      ],
      if (source == 'Rezervasyon')
        Card(child: Padding(padding: const EdgeInsets.all(14), child: Row(children: [
          Icon(Icons.event_available_outlined, color: nc.heading),
          const SizedBox(width: 10),
          Expanded(child: Text('Tarih, saat, kişi ve masa bir sonraki adımda girilir. '
              'Sepetteki ürünler ön sipariş olur (isteğe bağlı).',
            key: const ValueKey('cart-reservation-hint'),
            style: TextStyle(color: nc.heading, fontWeight: FontWeight.w600))),
        ]))),
      if (addition)
        Padding(padding: const EdgeInsets.only(top: 10), child: Row(children: [
          Icon(Icons.info_outline, size: 18, color: nc.heading),
          const SizedBox(width: 8),
          Expanded(child: Text('$_targetName açık: ürünler mevcut siparişe ek sipariş olarak eklenir.',
            key: const ValueKey('cart-addition-hint'),
            style: TextStyle(color: nc.heading, fontSize: 13, fontWeight: FontWeight.w600))),
        ])),
      if (addition) _quickRepeat(),
      const SizedBox(height: 14),
      if (cart.isEmpty && source != 'Rezervasyon') Card(child: NohutEmpty(
        icon: Icons.shopping_basket_outlined, message: 'Sepet henüz boş',
        action: isDesk(context) ? null : 'Ürün Ekle', onAction: isDesk(context) ? null : () => setState(() => tab = 1))),
      if (wrapsIn(cart) > 1) Padding(padding: const EdgeInsets.only(bottom: 10), child: FilledButton.tonalIcon(key: const ValueKey('cart-wraps'),
        onPressed: _wraps, icon: const Icon(Icons.checklist_rtl), label: Text('${wrapsIn(cart)} dürüm · malzeme çıkar'))),
      for (final line in cart) _cartLine(line),
      ])),
      DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
        child: SafeArea(top: false, child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 12, 15, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(
                source == 'Masa' ? 'Masa $tableNumber${addition ? ' · Ek sipariş' : ''} · $count ürün'
                    : source == 'Rezervasyon' ? 'Rezervasyon · ${count == 0 ? 'ön sipariş yok' : '$count ürün ön sipariş'}'
                    : addition ? '$_targetName · Ek sipariş · $count ürün' : 'Gel-Al · $pickupChannel · $count ürün',
                style: TextStyle(color: nc.muted, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
              Text(money(total), key: const ValueKey('cart-total'), style: TextStyle(
                fontWeight: FontWeight.w800, fontSize: 22, color: nc.heading)),
            ]),
            const SizedBox(height: 10),
            FilledButton.icon(
              key: const ValueKey('cart-send'),
              onPressed: sending || (cart.isEmpty && source != 'Rezervasyon') || !c.online ? null : _send,
              icon: sending
                  ? const SizedBox(height: 17, width: 17,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.send),
              label: Text(source == 'Rezervasyon' ? 'Rezervasyon Oluştur' : (_cloud ? 'Siparişi Gönder' : 'Siparişi Laptopa Kaydet'))),
            if (MediaQuery.sizeOf(context).height >= 700) ...[const SizedBox(height: 6),
            Text(c.online ? (_cloud ? 'Nohut POS’a iletilir. Bağlantı kesilirse sepet korunur.' : 'Windows POS onaylayınca kaydedilir. Bağlantı kesilirse sepet korunur.')
                : (_cloud ? 'İnternet yok. Sepet korunuyor; bağlanınca gönderebilirsiniz.' : 'Laptop bağlantısı yok. Sepet korunuyor; bağlanınca gönderebilirsiniz.'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: nc.muted))],
          ]),
        )),
      ),
    ]);
  }

  Widget _ordersPage(double width) {
    final platforms = rows(c.state['trendyolGoOrders']);
    return ListView(padding: EdgeInsets.all(isDesk(context) ? 24 : 14), children: [
      _heading('Açık Siparişler', _cloud ? 'Nohut POS ile ortak sipariş listesi' : 'Laptop ile ortak sipariş listesi'),
      const SizedBox(height: 10),
      if (c.orders.isEmpty && platforms.isEmpty)
        const Card(child: NohutEmpty(icon: Icons.receipt_long_outlined, message: 'Açık sipariş yok.')),
      if (c.orders.isNotEmpty) OpenOrderLists(orders: c.orders, now: DateTime.now(), onTap: _showOrder,
        accounts: c.accounts, onAccount: _showAccount),
      if (platforms.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
          child: Text('Online Siparişler', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: context.nohut.heading))),
        OnlineBoard(orders: platforms, now: DateTime.now(), onTap: _showPlatformOrder),
      ],
    ]);
  }

  Future<void> _platformAct(Json order, String action) async {
    final error = await c.platformAction({
      'requestId': requestId(),
      'staffId': _actingStaff,
      'packageId': order['packageId'],
      'action': action,
      if (action == 'accept') 'preparationMinutes': (order['preparationMinutes'] as num?)?.toInt() ?? 20,
    });
    _message(error ?? (action == 'accept'
        ? 'Kabul edildi ✓ Sipariş fişi yazdırılacak.' : 'Hazır olarak işaretlendi ✓'));
  }

  Future<void> _showPlatformOrder(Json order) => showPlatformOrder(context, order,
      canWrite: c.state['tgoCanWrite'] == true, cloud: _cloud, onAct: (action) => _platformAct(order, action));

  Widget _settingsPage({required bool hasDrafts}) {
    final canWork = c.api.signedIn && c.api.sessionEmployeeId != null;
    return ListView(padding: EdgeInsets.all(isDesk(context) ? 24 : 16), children: [
      _heading(widget.ownerMode ? 'Hesap ve Bağlantı' : 'Daha Fazla', c.api.signedIn ? _signedInLabel() : 'Ayarlar ve hesabınız'),
      DeskSplit(left: [
      if (!widget.ownerMode && canWork) ...[
        const NohutSection('Çalışmam'),
        Card(child: Column(children: [
          if (canWork) ...[
            ListTile(leading: const Icon(Icons.timer_outlined), title: const Text('Mesai & Vardiya'),
              trailing: const Icon(Icons.chevron_right), onTap: () => _openWork(0)),
            ListTile(leading: const Icon(Icons.payments_outlined), title: const Text('Maaş & Avans'),
              trailing: const Icon(Icons.chevron_right), onTap: () => _openWork(1)),
            ListTile(key: const ValueKey('open-performance'),
              leading: const Icon(Icons.insights_outlined), title: const Text('Performansım'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => PerformancePage(api: c.api)))),
          ],
          // With the explicit grant the signed-in person submits to Windows
          // (own entries only); otherwise the existing paired outbox stays.
          // Hızlı Gider is written by Windows over the restaurant Wi-Fi only.
          if (canSubmitExpenses(c.api) && !_cloud)
            ListTile(key: const ValueKey('open-staff-expense'),
              leading: const Icon(Icons.account_balance_wallet_outlined), title: const Text('Hızlı Gider'),
              subtitle: const Text('Alışveriş gideri ekle · kendi kayıtlarım'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => StaffExpensePage(api: c.api))))
        ])),
      ],
      if (canWork || widget.ownerMode) ...[
        const NohutSection('Restoran'),
        Card(child: ListTile(
          key: const ValueKey('open-reservations'),
          leading: const Icon(Icons.event_seat_outlined),
          title: const Text('Rezervasyonlar'),
          subtitle: Text('${rows(c.state['reservations']).where((r) => ReservationsPage.live(r)).length} aktif · Misafir Geldi, WhatsApp onayı, yeni rezervasyon'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => ReservationsPage(c: c, staffId: () => _actingStaff))))),
        if (_cloud && canWork && !widget.ownerMode) Card(child: ListTile(
          key: const ValueKey('open-team'),
          leading: const Icon(Icons.groups_2_outlined),
          title: const Text('Ekip'),
          subtitle: const Text('Kim çalışıyor · herkesin planı ve saatleri'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TeamPage(link: c.api.cloud!))))),
        if (_cloud && !widget.ownerMode) Card(child: ListTile(
          key: const ValueKey('open-recipes'),
          leading: const Icon(Icons.soup_kitchen_outlined),
          title: const Text('Tarifler'),
          subtitle: const Text('Harç ve soslar nasıl yapılır · işaretleyerek hazırla'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RecipesPage(link: c.api.cloud!))))),
      ],
      // Owner 2026-12-22: Personel reads the Trendyol Go feedback too.
      if (!widget.ownerMode && _cloud) ...[
        const NohutSection('Müşteri'),
        Card(child: ListTile(
          key: const ValueKey('more-reviews'),
          leading: const Icon(Icons.star_outline),
          title: const Text('Geri Bildirimler'),
          subtitle: const Text('Trendyol Go, Yemeksepeti ve Migros yorumları'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReviewsPage(api: c.api))),
        )),
      ],
      if (!widget.ownerMode && _cloud) ...[
        const NohutSection('Hesabım'),
        AccountCard(link: c.api.cloud!, name: _signedInLabel(), onChanged: () => c.refresh()),
        Card(child: ListTile(key: const ValueKey('more-logout'),
          leading: Icon(Icons.logout, color: context.nohut.danger),
          title: Text('Çıkış Yap', style: TextStyle(color: context.nohut.danger, fontWeight: FontWeight.w700)),
          onTap: _logout)),
        AlertSettings(link: c.api.cloud),
      ],
      ], right: [
      const NohutSection('Görünüm'),
      const LanguageCard(),
      const Card(child: ThemePicker()),
      if (!widget.ownerMode && _cloud) const AppUpdateSettings(),
      if (!widget.ownerMode && !_cloud) ...[
        const NohutSection('Müşteri'),
        Card(child: Column(children: [
          ListTile(
            key: const ValueKey('more-reviews'),
            leading: const Icon(Icons.star_outline),
            title: const Text('Geri Bildirimler'),
            subtitle: Text(c.api.signedIn ? 'Platform yorumları · yetkinize göre' : 'Kendi hesabınızla giriş yapın'),
            trailing: const Icon(Icons.chevron_right),
            onTap: c.api.signedIn ? () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => ReviewsPage(api: c.api))) : _login),
          const Divider(height: 1),
          ListTile(
            key: const ValueKey('more-google'),
            leading: const Icon(Icons.place_outlined),
            title: const Text('Google İşletme Profili'),
            subtitle: Text(c.api.signedIn ? 'Google yorumları ve puan · yetkinize göre' : 'Kendi hesabınızla giriş yapın'),
            trailing: const Icon(Icons.chevron_right),
            onTap: c.api.signedIn ? () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => GooglePage(api: c.api))) : _login),
          const Divider(height: 1),
          ListTile(
            key: const ValueKey('more-menu-admin'),
            leading: const Icon(Icons.restaurant_menu_outlined),
            title: const Text('QR Menü Yönetimi'),
            subtitle: Text(c.api.signedIn ? 'Stok, fiyat ve QR görünürlüğü · yetkinize göre'
                : 'Kendi hesabınızla giriş yapın'),
            trailing: const Icon(Icons.chevron_right),
            onTap: c.api.signedIn ? () => Navigator.of(context).push(menuAdminRoute(c.api)) : _login),
        ])),
        const NohutSection('Hesabım'),
        Card(child: Column(children: [
          ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(c.api.signedIn ? _signedInLabel() : 'Giriş yapılmadı'),
            subtitle: Text(c.api.signedIn ? 'Kimliğiniz oturumdan gelir · ${c.api.sessionUser}'
                : 'Mesai ve maaş için kendi hesabınızla giriş yapın.'),
          ),
          if (c.api.signedIn) ...[
            const Divider(),
            ListTile(key: const ValueKey('change-pin'), leading: const Icon(Icons.pin_outlined),
              title: const Text('PIN Değiştir'), subtitle: const Text('Kilit açmak için 5 haneli PIN · şifreniz istenir'),
              trailing: const Icon(Icons.chevron_right), onTap: _changePin),
          ],
          const Divider(),
          if (c.api.signedIn)
            ListTile(leading: const Icon(Icons.logout), title: const Text('Çıkış Yap'),
              onTap: _logout)
          else
            ListTile(leading: const Icon(Icons.login), title: const Text('Giriş Yap'), onTap: _login),
        ])),
      ],
      const NohutSection('Bağlantı'),
      Card(child: Column(children: [
        ListTile(
          leading: Icon(_cloud ? (c.online ? Icons.cloud_done_outlined : Icons.cloud_off_outlined) : (c.online ? Icons.wifi : Icons.wifi_off),
            color: c.online ? context.nohut.success : context.nohut.warning),
          title: Text(c.online ? (_cloud ? 'Bulut bağlı' : 'Laptop bağlı') : 'Bağlantı yok'),
          subtitle: Text(_cloud ? 'İnternet olan her yerden çalışır' : (c.api.host ?? 'Sunucu bulunamadı')),
          trailing: NohutPill(c.online ? 'Bağlı' : 'Bağlantı yok',
            tone: c.online ? NohutTone.success : NohutTone.danger),
        ),
        if (c.error != null)
          ListTile(title: Text(c.error!,
            style: TextStyle(color: context.nohut.danger))),
        const Divider(height: 1),
        ListTile(leading: const Icon(Icons.refresh),
          title: const Text('Bağlantıyı Yenile'),
          onTap: () => c.refresh()),
        if (!_cloud) ListTile(
          leading: Icon(Icons.phonelink_erase_outlined,
            color: context.nohut.danger),
          title: const Text('Bu Cihazın Bağlantısını Unut'),
          onTap: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Cihaz eşleştirmesi silinsin mi?'),
                content: const Text('Tekrar bağlanmak için QR ve yeni PIN gerekecek.'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Vazgeç')),
                  FilledButton(onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Eşleştirmeyi Sil')),
                ],
              ));
            if (ok == true) {
              await c.api.forget();
              widget.onUnpair();
            }
          },
        ),
      ])),
      const SizedBox(height: 10),
      Text(_cloud ? 'Siparişler internet üzerinden Nohut POS’a iletilir; Nohut POS kaydedince listede görünür.'
        : 'Siparişler restoran Wi-Fi ağında Windows POS’a '
        'kaydedilir. Uygulama kapalıyken bulut push bildirimi yoktur; '
        'Android açıkken yeni personel siparişleri bildirilir.',
        style: TextStyle(fontSize: 12, color: context.nohut.muted)),
      ]),
    ]);
  }

  /// Side menu on a computer: the tabs, and one tap to one's own work.
  Widget _sideBar(List<(int, NavigationDestination)> nav, int shown, void Function(int) go, [String? open]) {
    SideItem tabItem(int i, IconData icon, {int badge = 0}) =>
        (id: 'tab-${nav[i].$1}', icon: icon, label: nav[i].$2.label, badge: badge, onTap: () { DeskMenu.home(context); go(i); });
    final canWork = c.api.signedIn && c.api.sessionEmployeeId != null;
    return DeskSideBar(selected: open ?? 'tab-$shown', person: _signedInLabel(), online: c.online,
      status: c.online ? (_cloud ? 'Bulut bağlı' : 'Laptop bağlı') : 'Bağlantı bekleniyor',
      onLogout: c.api.signedIn ? _logout : null,
      groups: [
        ('Operasyon', [
          tabItem(0, Icons.home_outlined), tabItem(1, Icons.table_restaurant_outlined),
          tabItem(2, Icons.shopping_cart_outlined, badge: count), tabItem(3, Icons.receipt_long_outlined),
          if (canWork) (id: 'reservations', icon: Icons.event_seat_outlined, label: 'Rezervasyonlar', badge: 0,
            onTap: () => DeskMenu.open(context, 'reservations', ReservationsPage(c: c, staffId: () => _actingStaff))),
          if (canWork && _cloud) (id: 'recipes', icon: Icons.soup_kitchen_outlined, label: 'Tarifler', badge: 0,
            onTap: () => DeskMenu.open(context, 'recipes', RecipesPage(link: c.api.cloud!))),
          if (_cloud) (id: 'reviews', icon: Icons.star_outline, label: 'Geri Bildirimler', badge: 0, onTap: () => DeskMenu.open(context, 'reviews', ReviewsPage(api: c.api))),
        ]),
        if (canWork) ('Çalışmam', [
          (id: 'work-0', icon: Icons.timer_outlined, label: 'Mesai & Vardiya', badge: 0, onTap: () => _openWork(0)),
          (id: 'work-1', icon: Icons.payments_outlined, label: 'Maaş & Avans', badge: 0, onTap: () => _openWork(1)),
          if (_cloud) (id: 'team', icon: Icons.groups_2_outlined, label: 'Ekip', badge: 0, onTap: () => DeskMenu.open(context, 'team', TeamPage(link: c.api.cloud!))),
          (id: 'performance', icon: Icons.insights_outlined, label: 'Performansım', badge: 0, onTap: () => DeskMenu.open(context, 'performance', PerformancePage(api: c.api))),
        ]),
        ('Hesabım', [tabItem(4, Icons.settings_outlined)]),
      ]);
  }

  /// On a computer the bar on top already names the page.
  Widget _heading(String title, String subtitle, {bool always = false}) => isDesk(context) && !widget.ownerMode && !always
    ? Text(subtitle, style: TextStyle(fontSize: 14, color: context.nohut.muted)) : Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: Theme.of(context).textTheme.headlineSmall),
      Text(subtitle, style:
        TextStyle(fontSize: 13.5, color: context.nohut.muted)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([c, c.api.cloud?.card]),
      builder: (context, _) {
        final width = MediaQuery.sizeOf(context).width;
        final height = MediaQuery.sizeOf(context).height;
        final wide = width >= 720 && height >= 600 || isDesk(context);
        final contentWidth = isDesk(context) ? width - (widget.ownerMode ? 96 : menuWidth(width)) : wide ? width - 96 : width;
        final desk = isDesk(context);
        // Dishes left, order right: like the order screen of the Nohut POS.
        final ordering = desk && (tab == 1 || tab == 2);
        final cartWidth = width < 1180 ? 340.0 : 410.0;
        final hasDrafts = !widget.ownerMode && c.api.serverId != null;
        final selected = c.employees.any((e) => e['id'] == selectedStaff)
            ? selectedStaff : null;
        final cartIcon = Badge(isLabelVisible: count > 0, label: Text('$count'),
            child: const Icon(Icons.shopping_cart_outlined));
        // Each entry: (page id, destination). Owner mode keeps the old bar.
        final nav = <(int, NavigationDestination)>[
          if (!widget.ownerMode)
            (_home, const NavigationDestination(icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home), label: 'Ana Sayfa')),
          (0, const NavigationDestination(icon: Icon(Icons.table_restaurant_outlined),
            selectedIcon: Icon(Icons.table_restaurant), label: 'Masalar')),
          if (widget.ownerMode) ...[
            (1, const NavigationDestination(icon: Icon(Icons.restaurant_menu), label: 'Ürünler')),
            (2, NavigationDestination(icon: cartIcon, label: 'Sepet')),
          ] else
            (2, NavigationDestination(icon: cartIcon, label: 'Sipariş¦sepet')),
          (3, const NavigationDestination(icon: Icon(Icons.receipt_long_outlined), label: 'Siparişler')),
          if (!widget.ownerMode)
            (4, const NavigationDestination(icon: Icon(Icons.more_horiz), label: 'Daha Fazla')),
        ];
        final destinations = [for (final n in nav) n.$2];
        // Ürünler belongs to Sipariş and Gider to Daha Fazla on the staff bar.
        final shown = widget.ownerMode ? tab
            : tab == 1 ? 2 : tab == 5 ? 4 : tab;
        final selectedIndex = nav.indexWhere((n) => n.$1 == shown).clamp(0, nav.length - 1);
        void go(int i) {
          if (nav[i].$1 == 2) ScaffoldMessenger.of(context).hideCurrentSnackBar();
          setState(() => tab = nav[i].$1);
        }
        final screen = switch (tab) {
          _home when !widget.ownerMode => _homePage(),
          0 => _tablePage(contentWidth),
          1 || 2 when ordering => Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: _menuPage(contentWidth - cartWidth)),
            Container(width: cartWidth, decoration: BoxDecoration(color: context.nohut.card,
              border: BorderDirectional(start: BorderSide(color: context.nohut.outline))), child: _cartPage(cartWidth)),
          ]),
          1 => _menuPage(contentWidth),
          2 => _cartPage(contentWidth),
          3 => _ordersPage(contentWidth),
          5 when hasDrafts => ExpenseDraftPage(
            key: ValueKey(c.api.serverId),
            store: ExpenseDraftStore.forServer(c.api.serverId!)),
          _ => _settingsPage(hasDrafts: hasDrafts),
        };
        final side = isDesk(context) && !widget.ownerMode;
        final page = Scaffold(
          appBar: AppBar(
            toolbarHeight: height < 500 ? 56 : side ? 72 : 64,
            titleSpacing: side ? 24 : null,
            backgroundColor: side ? context.nohut.card : null,
            shape: side ? Border(bottom: BorderSide(color: context.nohut.outline)) : null,
            title: side ? Text(nav[selectedIndex].$2.label, key: const ValueKey('desk-title'), style: const TextStyle(fontSize: 25))
              : NohutBrandHeader(online: c.online,
              subtitle: c.online ? (_cloud ? 'Bulut bağlı' : 'Laptop bağlı') : 'Bağlantı bekleniyor'),
            actions: [
              if (widget.ownerMode)
                Padding(padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Center(child: Text(widget.ownerName ?? 'İşletme sahibi', overflow: TextOverflow.ellipsis)))
              else if (c.api.signedIn) ...[
                PopupMenuButton<String>(
                  key: const ValueKey('account-menu'),
                  tooltip: tr('Hesabım'),
                  onSelected: (v) async {
                    if (v == 'work') _openWork();
                    if (v == 'performance') {
                      DeskMenu.open(context, 'performance', PerformancePage(api: c.api));
                    }
                    if (v == 'logout') await _logout();
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(enabled: false, child: Text(_signedInLabel(),
                      style: const TextStyle(fontWeight: FontWeight.w800))),
                    if (c.api.sessionEmployeeId != null) ...const [
                      PopupMenuItem(value: 'work', child: Text('Mesai ve Maaşım')),
                      PopupMenuItem(value: 'performance', child: Text('Performansım')),
                    ],
                    const PopupMenuItem(value: 'logout', child: Text('Çıkış Yap')),
                  ],
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: c.api.cloud != null ? MyPhoto(link: c.api.cloud!, name: _signedInLabel()) : CircleAvatar(radius: 18,
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      child: Text(_initial(), style: TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 16,
                        color: Theme.of(context).colorScheme.onPrimary)))),
                ),
              ]
              else if (c.api.loginRequired)
                Padding(padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: FilledButton.tonal(onPressed: _login, child: const Text('Giriş Yap')))
              else if (selected != null || c.employees.isNotEmpty)
                SizedBox(width: wide ? 170 : width < 360 ? 88 : 110,
                  child: DropdownButton<int>(
                    isExpanded: true,
                    value: selected,
                    hint: const Text('Personel', overflow: TextOverflow.ellipsis),
                    underline: const SizedBox.shrink(),
                    items: [
                      for (final e in c.employees)
                        DropdownMenuItem(value: e['id'] as int,
                          child: Text('${e['name']}',
                            overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (id) {
                      if (id == null) return;
                      setState(() {
                        selectedStaff = id;
                        _dirty();
                      });
                      c.api.saveEmployee(id);
                    },
                  ),
                ),
              if (!widget.ownerMode && !c.api.signedIn && !c.api.loginRequired && c.api.paired)
                IconButton(tooltip: 'Giriş Yap', onPressed: _login, icon: const Icon(Icons.login)),
              IconButton(
                tooltip: 'Yenile',
                onPressed: c.refresh,
                icon: const Icon(Icons.sync),
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: Row(children: [
            if (wide && !side)
              NavigationRail(
                key: const ValueKey('side-nav'),
                selectedIndex: selectedIndex,
                onDestinationSelected: go,
                labelType: height < 760 ? NavigationRailLabelType.selected : NavigationRailLabelType.all,
                destinations: [
                  for (final d in destinations)
                    NavigationRailDestination(
                      icon: d.icon,
                      selectedIcon: d.selectedIcon,
                      label: Text(d.label)),
                ],
              ),
            Expanded(child: Column(children: [
              if (!c.online && tab != 5)
                MaterialBanner(
                  content: Text(_cloud ? 'İnternet yok · Sepet korunuyor' : 'Laptop çevrimdışı · Sepet korunuyor',
                    style: TextStyle(fontFamily: 'Barlow', fontWeight: FontWeight.w700)),
                  actions: [TextButton(
                    onPressed: c.refresh, child: const Text('Yenile'))],
                ),
              // Keyed so each tab starts at its own top instead of inheriting
              // the previous tab's scroll offset.
              Expanded(child: _pendingCloudOrder
                ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(
                    mainAxisSize: MainAxisSize.min, children: [
                      const Text('Sipariş kasa onayı bekliyor. Sepet korunuyor.'),
                      const SizedBox(height: 16),
                      FilledButton(onPressed: sending || !c.online ? null : _send,
                        child: Text(sending ? 'Onay kontrol ediliyor…' : 'Aynı isteği kontrol et')),
                    ])))
                : KeyedSubtree(key: ValueKey(ordering ? 'page-order' : 'page-$tab'), child: screen)),
            ])),
          ]),
          // Large system text: labels scale at most 1.15× so they never wrap.
          // Labels always visible (owner, relay 7226986975); narrow phones use a
          // smaller label so five fit at 320 dp. NavigationBar keeps the
          // system gesture area clear (bottom safe area).
          bottomNavigationBar: wide ? null : MediaQuery.withClampedTextScaling(maxScaleFactor: 1.15, child: NavigationBarTheme(
            data: NavigationBarTheme.of(context).copyWith(labelTextStyle: WidgetStateProperty.resolveWith((st) =>
                TextStyle(fontFamily: 'Barlow', fontSize: width < 360 ? 11 : 12.5,
                  fontWeight: st.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w600))),
            child: NavigationBar(
            height: height < 500 ? 56 : 68,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            selectedIndex: selectedIndex,
            onDestinationSelected: go,
            destinations: destinations,
          ))),
        );
        _menu = (open) => _sideBar(nav, shown, go, open);
        return side ? Row(children: [_sideBar(nav, shown, go), Expanded(child: page)]) : page;
      },
    );
  }
}


