/// The app on a computer or a tablet (owner 2026-12-22): the look of the Nohut
/// POS, a dark green menu that stays at the side and pages in columns. Phones,
/// and tablets held upright, keep their layout.
library;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/rendering.dart';

import 'tr.dart';
import 'style.dart';

/// Wide enough for the side menu that stays: a computer, or a tablet held
/// sideways (owner: "in tablet just horizontal").
bool isDesk(BuildContext context) {
  final s = MediaQuery.sizeOf(context);
  return s.width >= 960 && s.height >= 520 && (s.width > s.height || s.width >= 1080);
}

/// Width of the side menu for a window [w] wide.
double menuWidth(double w) => w >= 1180 ? 248 : 216;

/// The browser runs on a computer: "bu bilgisayar", not "bu telefon".
final bool onComputer = kIsWeb && const {TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux}.contains(defaultTargetPlatform);

const double deskPage = 1400;

typedef SideItem = ({String id, IconData icon, String label, int badge, VoidCallback onTap});

/// Same menu as the Nohut POS: every section stays in sight, also on a low
/// screen; the open one is lighter with a gold icon.
class DeskSideBar extends StatelessWidget {
  const DeskSideBar({super.key, required this.groups, required this.selected, required this.person,
    required this.online, required this.status, this.onLogout, this.keyPrefix = 'side-'});
  final List<(String, List<SideItem>)> groups;
  final String selected, person, status, keyPrefix;
  final bool online;
  final VoidCallback? onLogout;

  @override
  Widget build(BuildContext context) {
    const soft = Color(0xffb4cebc), gold = Color(0xffF5D69B);
    final count = groups.fold<int>(0, (n, g) => n + g.$2.length);
    final width = menuWidth(MediaQuery.sizeOf(context).width);
    return Material(
      color: NohutStyle.green,
      child: SafeArea(right: false, child: SizedBox(width: width, child: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(14, 14, 14, 8), child: Row(children: [
          Container(
            padding: const EdgeInsets.all(4),
            decoration: const BoxDecoration(color: Color(0xfff6f2e7), shape: BoxShape.circle),
            child: ClipOval(child: Image.asset('assets/nohut-logo.webp', width: 46, height: 46)),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Nohut Falafel', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], color: Colors.white, fontSize: 18)),
            Text(person, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: soft, fontSize: 13, fontWeight: FontWeight.w600)),
          ])),
        ])),
        Expanded(child: LayoutBuilder(builder: (context, box) {
          const head = 28.0;
          final each = ((box.maxHeight - groups.length * head - 8) / count).clamp(33.0, 46.0);
          return ListView(padding: const EdgeInsets.symmetric(horizontal: 9), children: [
            for (final (label, items) in groups) ...[
              Container(height: head, alignment: AlignmentDirectional.bottomStart, padding: const EdgeInsetsDirectional.only(start: 12, bottom: 4),
                child: Text(upperTr(label), maxLines: 1, style: const TextStyle(color: soft, fontSize: 11, letterSpacing: 1.1, fontWeight: FontWeight.w700))),
              for (final x in items) _item(x, each, gold),
            ],
          ]);
        })),
        Container(
          margin: const EdgeInsets.fromLTRB(14, 4, 8, 0),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0x33ffffff)))),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Icon(online ? Icons.cloud_done_outlined : Icons.cloud_off_outlined, size: 17, color: online ? const Color(0xff8fd0ae) : gold),
            const SizedBox(width: 7),
            Expanded(child: Text(status, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: soft, fontSize: 12.5))),
            if (onLogout != null) TextButton.icon(
              key: const ValueKey('side-logout'),
              style: TextButton.styleFrom(foregroundColor: const Color(0xffffd9d2), visualDensity: VisualDensity.compact),
              onPressed: onLogout, icon: const Icon(Icons.logout, size: 17), label: const Text('Çıkış Yap')),
          ]),
        ),
      ]))),
    );
  }

  Widget _item(SideItem x, double each, Color gold) {
    final on = x.id == selected;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: on ? const Color(0xff225E46) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('$keyPrefix${x.id}'),
          hoverColor: const Color(0x223EB879),
          onTap: x.onTap,
          child: SizedBox(height: each - 2, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Row(children: [
            Icon(x.icon, size: 21, color: on ? gold : const Color(0xffbfd4c4)),
            const SizedBox(width: 12),
            Expanded(child: Text(x.label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: on ? FontWeight.w700 : FontWeight.w500))),
            if (x.badge > 0) Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
              decoration: BoxDecoration(color: gold, borderRadius: BorderRadius.circular(99)),
              child: Text('${x.badge}', style: const TextStyle(color: NohutStyle.greenDeep, fontSize: 12, fontWeight: FontWeight.w800)))
            else if (on) Icon(Icons.chevron_right, size: 16, color: gold),
          ]))),
        ),
      ),
    );
  }
}

/// The white bar on top of a page: its name, then what it can do.
class DeskHead extends StatelessWidget {
  const DeskHead({super.key, required this.title, this.info = const [], this.actions = const []});
  final String title;
  final List<Widget> info, actions;
  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    return Container(
      constraints: const BoxConstraints(minHeight: 72),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      decoration: BoxDecoration(color: nc.card, border: Border(bottom: BorderSide(color: nc.outline))),
      child: Row(children: [
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 320), child: Text(title, key: const ValueKey('desk-title'), maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontFamily: 'Bree', fontFamilyFallback: const ['Marhey'], fontSize: 25, color: nc.heading))),
        const SizedBox(width: 20),
        Expanded(child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: info)),
        ...actions,
      ]),
    );
  }
}

/// Two columns side by side on a computer; on a phone [left], then [right].
class DeskSplit extends StatelessWidget {
  const DeskSplit({super.key, required this.left, required this.right, this.leftFlex = 1, this.rightFlex = 1, this.gap = 20});
  final List<Widget> left, right;
  final int leftFlex, rightFlex;
  final double gap;
  @override
  Widget build(BuildContext context) {
    Widget column(List<Widget> x) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: x);
    if (!isDesk(context)) return column([...left, ...right]);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(flex: leftFlex, child: column(left)),
      SizedBox(width: gap),
      Expanded(flex: rightFlex, child: column(right)),
    ]);
  }
}

/// The buttons of a page: one row on a computer, one under the other on a phone.
class DeskActions extends StatelessWidget {
  const DeskActions(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    if (!isDesk(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, x) in children.indexed) ...[if (i > 0) const SizedBox(height: 8), x],
      ]);
    }
    return Row(children: [
      for (final (i, x) in children.indexed) ...[if (i > 0) const SizedBox(width: 12), Expanded(child: SizedBox(height: 52, child: x))],
    ]);
  }
}

/// Where a page belongs on a computer. An argument, not a route name: a name
/// would end up in the address bar of the browser.
class DeskPlace {
  const DeskPlace(this.id);
  /// The entry of the side menu that is lit.
  final String id;
}

/// A page opened over the shell with these settings keeps the whole window.
const fullWindow = RouteSettings(arguments: DeskPlace('full-window'));

/// The side menu stays when a page opens (owner 2026-12-22): the shell lends
/// it here, and every page opened over the shell is drawn beside it.
class DeskMenu {
  static final _shells = <Object, (Widget Function(String? open), Listenable)>{};
  /// The lit entry when the open page itself moved on, e.g. to another tab.
  static final moved = ValueNotifier<String?>(null);

  static void lend(Object shell, Listenable changes, Widget Function(String? open) menu) => _shells[shell] = (menu, changes);
  static void takeBack(Object shell) => _shells.remove(shell);

  /// Opens [page] from the menu. On a computer it replaces the open one, so
  /// "back" always leads home and pages do not pile up.
  static Future<void> open(BuildContext context, String id, Widget page) {
    moved.value = null;
    final route = MaterialPageRoute<void>(settings: RouteSettings(arguments: DeskPlace(id)), builder: (_) => page);
    return isDesk(context) ? Navigator.of(context).pushAndRemoveUntil(route, (r) => r.isFirst) : Navigator.of(context).push(route);
  }

  /// Back to the shell itself before it shows another section.
  static void home(BuildContext context) => Navigator.of(context).popUntil((r) => r.isFirst);
}

/// On a computer a page opened over the shell fills the space beside the menu.
class DeskPages extends PageTransitionsTheme {
  const DeskPages();

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final at = route.settings.arguments;
    final place = at is DeskPlace ? at.id : null;
    if (route.isFirst || place == 'full-window' || !isDesk(context)) {
      return super.buildTransitions(route, context, animation, secondaryAnimation, child);
    }
    final shell = DeskMenu._shells.values.lastOrNull;
    if (shell == null) return super.buildTransitions(route, context, animation, secondaryAnimation, _sheet(context, child));
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(width: menuWidth(MediaQuery.sizeOf(context).width), child: ListenableBuilder(listenable: Listenable.merge([shell.$2, DeskMenu.moved]),
        builder: (context, _) => shell.$1(DeskMenu.moved.value ?? place))),
      Expanded(child: ClipRect(child: super.buildTransitions(route, context, animation, secondaryAnimation, _beside(context, child)))),
    ]);
  }

  static Widget _beside(BuildContext context, Widget child) {
    final media = MediaQuery.of(context), nc = context.nohut, theme = Theme.of(context);
    final room = media.size.width - menuWidth(media.size.width);
    final width = room > deskPage ? deskPage : room;
    // The same white bar on top as the sections of the shell.
    return Theme(
      data: theme.copyWith(appBarTheme: theme.appBarTheme.copyWith(toolbarHeight: 72, backgroundColor: nc.card,
        titleTextStyle: theme.appBarTheme.titleTextStyle?.copyWith(fontSize: 25),
        shape: Border(bottom: BorderSide(color: nc.outline)))),
      child: ColoredBox(color: nc.background, child: Align(alignment: Alignment.topCenter, child: SizedBox(width: width,
        child: MediaQuery(data: media.copyWith(size: Size(width, media.size.height)), child: child)))),
    );
  }

  static Widget _sheet(BuildContext context, Widget child) {
    final media = MediaQuery.of(context);
    final nc = context.nohut;
    const width = 1040.0;
    return ColoredBox(
      color: nc.brandPanel,
      child: Center(child: Container(
        width: width,
        margin: const EdgeInsets.symmetric(vertical: 20),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: nc.background, borderRadius: BorderRadius.circular(22)),
        child: MediaQuery(data: media.copyWith(size: Size(width, media.size.height - 40)), child: child),
      )),
    );
  }
}

/// Sign-in, PIN and waiting pages on a computer: one card on Nohut green.
class DeskCard extends StatelessWidget {
  const DeskCard({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (!isDesk(context)) return child;
    final media = MediaQuery.of(context);
    final size = Size(500, (media.size.height - 48).clamp(0, 780).toDouble());
    return ColoredBox(color: context.nohut.brandPanel, child: Center(child: Container(
      width: size.width, height: size.height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: context.nohut.background, borderRadius: BorderRadius.circular(26)),
      child: MediaQuery(data: media.copyWith(size: size), child: child))));
  }
}

/// Cards of different heights (owner 2026-12-24: "not fit with tablet and
/// pc"): each goes into the column that is shorter so far, so no side stays
/// empty. One column below [twoFrom]. Cards without content take no gap.
class BalancedCards extends MultiChildRenderObjectWidget {
  const BalancedCards({super.key, required super.children, this.gap = 12, this.columnGap = 20, this.twoFrom = 760});
  final double gap, columnGap, twoFrom;
  @override
  RenderBalancedCards createRenderObject(BuildContext context) =>
      RenderBalancedCards(gap, columnGap, twoFrom, Directionality.of(context) == TextDirection.rtl);
  @override
  void updateRenderObject(BuildContext context, RenderBalancedCards renderObject) =>
      renderObject.set(gap, columnGap, twoFrom, Directionality.of(context) == TextDirection.rtl);
}

class BalancedCardsData extends ContainerBoxParentData<RenderBox> {}

class RenderBalancedCards extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, BalancedCardsData>, RenderBoxContainerDefaultsMixin<RenderBox, BalancedCardsData> {
  RenderBalancedCards(this._gap, this._columnGap, this._twoFrom, this._rtl);
  double _gap, _columnGap, _twoFrom;
  bool _rtl;
  /// True = second column; kept while it still fits, so a new order does not
  /// make the cards below it jump to the other side.
  List<bool>? _second;

  void set(double gap, double columnGap, double twoFrom, bool rtl) {
    if ((gap, columnGap, twoFrom, rtl) == (_gap, _columnGap, _twoFrom, _rtl)) return;
    _gap = gap;
    _columnGap = columnGap;
    _twoFrom = twoFrom;
    _rtl = rtl;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! BalancedCardsData) child.parentData = BalancedCardsData();
  }

  /// The two column heights for [sides].
  (double, double) _heights(List<double> h, List<bool> sides) {
    var a = 0.0, b = 0.0;
    for (var i = 0; i < h.length; i++) {
      if (h[i] == 0) continue;
      sides[i] ? b += h[i] + (b > 0 ? _gap : 0) : a += h[i] + (a > 0 ? _gap : 0);
    }
    return (a, b);
  }

  @override
  void performLayout() {
    final max = constraints.maxWidth, two = max >= _twoFrom, width = two ? (max - _columnGap) / 2 : max;
    final cards = getChildrenAsList(), h = <double>[];
    for (final c in cards) {
      c.layout(BoxConstraints.tightFor(width: width), parentUsesSize: true);
      h.add(c.size.height);
    }
    var sides = List.filled(cards.length, false);
    if (two) {
      var a = 0.0, b = 0.0;
      for (var i = 0; i < h.length; i++) {
        if (h[i] == 0) continue;
        sides[i] = b < a;
        sides[i] ? b += h[i] + (b > 0 ? _gap : 0) : a += h[i] + (a > 0 ? _gap : 0);
      }
      final old = _second;
      if (old != null && old.length == h.length) {
        double tall((double, double) x) => x.$1 > x.$2 ? x.$1 : x.$2;
        if (tall(_heights(h, old)) <= tall((a, b)) + 60) sides = old;
      }
      _second = sides;
    }
    var a = 0.0, b = 0.0;
    for (var i = 0; i < cards.length; i++) {
      final at = cards[i].parentData! as BalancedCardsData, right = sides[i];
      final top = (right ? b : a) + (h[i] > 0 && (right ? b : a) > 0 ? _gap : 0);
      at.offset = Offset(right != (two && _rtl) ? width + _columnGap : 0, top);
      if (h[i] > 0) right ? b = top + h[i] : a = top + h[i];
    }
    size = constraints.constrain(Size(max, a > b ? a : b));
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
}
