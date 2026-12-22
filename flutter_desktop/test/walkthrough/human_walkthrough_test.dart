// Acts like the owner at the till: opens every section of the Windows POS and
// presses everything that can be pressed, two levels deep, on synthetic data.
// Each press is one case. A case fails when the app throws or nothing happens.
// NOHUT_WALK_OUT=<folder> writes the case lists; NOHUT_WALK_DEPTH changes the depth.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/main.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';

import '../visual/sections_data_render_test.dart' show seedSections, seedPayroll;

class Target {
  Target(this.label, this.rect);
  final String label;
  final Rect rect;
}

Future<void> settle(WidgetTester t, [int rounds = 5]) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
    await t.pump(const Duration(milliseconds: 120));
  }
}

List<String> texts() => [
      for (final e in find.byType(Text).hitTestable().evaluate())
        (e.widget as Text).data ?? (e.widget as Text).textSpan?.toPlainText() ?? '',
    ];

/// Everything a finger could press now, named by what is written on it.
List<Target> targets(WidgetTester t) {
  final out = <Target>[];
  final names = <String, int>{};
  bool live(Widget w) => switch (w) {
        InkResponse(:final onTap) => onTap != null,
        GestureDetector(:final onTap, :final behavior) => onTap != null && behavior != HitTestBehavior.translucent,
        Switch(:final onChanged) => onChanged != null,
        _ => false,
      };
  for (final e in find.byWidgetPredicate(live).hitTestable().evaluate()) {
    final box = e.renderObject;
    if (box is! RenderBox || !box.hasSize) continue;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final screen = Offset.zero & t.view.physicalSize / t.view.devicePixelRatio;
    if (rect.width < 8 || rect.height < 8 || !screen.contains(rect.center)) continue;
    if (rect.width > 1500) continue; // page background or dialog barrier
    final words = <String>[];
    void visit(Element x) {
      final w = x.widget;
      if (w is Text && words.length < 3) words.add(w.data ?? w.textSpan?.toPlainText() ?? '');
      if (w is Tooltip && w.message != null) words.add(w.message!);
      if (w is Icon && words.isEmpty) words.add('ikon-${w.icon?.codePoint.toRadixString(16)}');
      x.visitChildren(visit);
    }
    visit(e);
    if (words.isEmpty || words.first.startsWith('ikon')) {
      e.visitAncestorElements((a) {
        if (a.widget case Tooltip(:final message) when message != null) { words.insert(0, message); return false; }
        if (a.widget.key case ValueKey<String>(:final value)) { words.insert(0, value); return false; }
        return a.widget is! Scaffold;
      });
    }
    var label = words.join(' / ').replaceAll('\n', ' ');
    if (label.length > 70) label = label.substring(0, 70);
    if (out.any((o) => (o.rect.center - rect.center).distance < 2)) continue; // the same button found twice
    final n = names[label] = (names[label] ?? 0) + 1;
    out.add(Target(n == 1 ? label : '$label ($n)', rect));
  }
  return out;
}

/// What the screen looks like, to see whether a tap did anything.
String look(WidgetTester t) {
  final b = StringBuffer(texts().join('|'));
  for (final e in find.byType(EditableText).evaluate()) {
    b.write('[${(e.widget as EditableText).controller.text}${(e.widget as EditableText).focusNode.hasFocus}]');
  }
  for (final e in find.byWidgetPredicate((w) => w is Switch || w is Checkbox || w is ChoiceChip || w is FilterChip || w is SegmentedButton || w is ListTile || w is Icon || w is Ink || w is Container).evaluate()) {
    final w = e.widget;
    b.write(switch (w) {
      Switch(:final value) => value, Checkbox(:final value) => value, ChoiceChip(:final selected) => selected,
      FilterChip(:final selected) => selected, ListTile(:final selected) => selected, Icon(:final icon) => icon?.codePoint,
      Container(:final decoration) => decoration.hashCode, Ink(:final decoration) => decoration.hashCode, _ => ''});
  }
  return b.toString();
}

const sections = ['dashboard', 'tables', 'reservations', 'online', 'platform', 'reviews', 'google', 'qr-menu',
  'open-accounts', 'finance', 'all-orders', 'staff', 'products', 'market-prices', 'settings'];

void main() {
  late Directory dir;
  late String seeded;
  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('nohut-walk-');
    seeded = '${dir.path}/seed.db';
    final db = PosStore(databaseFile: seeded);
    final now = DateTime.now().toUtc().add(const Duration(hours: 3));
    seedSections(db, now);
    seedPayroll(db, now);
    db.dispose();
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  for (final section in sections) {
    testWidgets('$section: every button', (t) async {
      t.view.physicalSize = const Size(1536, 2600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final cases = <Map<String, Object?>>[];
      final errors = <String>[];
      final old = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d.exceptionAsString().split('\n').first);
      var run = 0;

      Future<bool> open(List<String> path) async {
        await t.pumpWidget(const SizedBox());
        final file = '${dir.path}/$section-${run++}.db';
        File(seeded).copySync(file);
        await t.pumpWidget(NohutFalafelApp(key: UniqueKey(), databaseFile: file, startServer: false));
        await settle(t, 3);
        final nav = find.byKey(ValueKey('navigation-$section'));
        if (nav.evaluate().isEmpty) throw StateError('No section $section');
        await t.tap(nav);
        await settle(t, 4);
        for (final step in path) {
          final hit = targets(t).where((x) => x.label == step).firstOrNull;
          if (hit == null) return false;
          await t.tapAt(hit.rect.center);
          await settle(t, 4);
        }
        return true;
      }

      // The sidebar is walked by the other sections.
      Iterable<Target> page() => targets(t).where((x) => x.rect.center.dx > 248);
      final depth = int.parse(Platform.environment['NOHUT_WALK_DEPTH'] ?? '1');
      final queue = <List<String>>[[]];
      final done = <String>{};
      while (queue.isNotEmpty) {
        final path = queue.removeAt(0);
        await open(path);
        for (final x in page().toList()) {
          if (!done.add(x.label)) continue;
          if (!await open(path)) continue;
          final target = page().where((y) => y.label == x.label).firstOrNull;
          if (target == null) continue;
          errors.clear();
          final before = look(t), seen = texts().toSet();
          await t.tapAt(target.rect.center);
          await settle(t, 4);
          final late = t.takeException();
          final after = look(t);
          cases.add({
            'section': section, 'path': path, 'tap': x.label,
            'ok': errors.isEmpty && late == null && before != after,
            if (errors.isNotEmpty || late != null) 'errors': {...errors, if (late != null) '$late'.split('\n').first}.toList(),
            if (before == after) 'nothing': true,
            'new': texts().where((s) => !seen.contains(s)).toSet().take(30).toList(),
          });
          if (path.length + 1 < depth && before != after) queue.add([...path, x.label]);
        }
      }
      await t.pumpWidget(const SizedBox());
      // On Windows the QR menü page asks real programs for their version, one
      // after the other, each with an 8 s limit. Let all of them end.
      for (var i = 0; i < 10; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await t.pump(const Duration(minutes: 2));
      }
      FlutterError.onError = old;
      final out = Platform.environment['NOHUT_WALK_OUT'];
      if (out != null) File('$out/pos-$section.jsonl').writeAsStringSync(cases.map(jsonEncode).join('\n'));
      expect(cases, isNotEmpty);
      expect([for (final c in cases) if (c.containsKey('errors')) '${c['path']} › ${c['tap']}: ${c['errors']}'], isEmpty);
    }, timeout: const Timeout(Duration(minutes: 9)));
  }
}
