// Acts like a person: signs in as Personel and as Yönetici, opens every
// screen and taps everything that can be tapped, two levels deep. Each tap is
// one case. A case fails when the app throws or when nothing happens.
// NOHUT_WALK_OUT=<file> writes the case list, NOHUT_WALK_LANG=ar walks in Arabic.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/main.dart';
import 'package:nohut_personel/manager_main.dart';

import 'package:nohut_personel/tr.dart' show AppLang, appLang;

import '../visual/render_harness.dart';
import 'synthetic_cloud.dart';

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
      for (final e in find.byWidgetPredicate((w) => w is Text).hitTestable().evaluate())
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
    if (rect.width > 400 && rect.height > 3000) continue; // page background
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

void main() {
  final cases = <Map<String, Object?>>[];
  setUpAll(loadNohutFonts);
  tearDownAll(() {
    final out = Platform.environment['NOHUT_WALK_OUT'];
    if (out != null) File(out).writeAsStringSync(cases.map(jsonEncode).join('\n'));
  });

  for (final role in ['personel', 'yonetici']) {
    testWidgets('$role: every screen, every button', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      appLang.value = AppLang.values.byName(Platform.environment['NOHUT_WALK_LANG'] ?? 'tr');
      t.view.physicalSize = const Size(412, 3200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      late SyntheticCloud cloud;
      final errors = <String>[];
      final old = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d.exceptionAsString().split('\n').first);

      Future<void> open(List<String> path) async {
        await t.pumpWidget(const SizedBox());
        cloud = SyntheticCloud();
        final link = cloud.link(role)..pollEvery = Duration.zero;
        await t.runAsync(() => link.login('syn-$role', '47302'));
        await t.pumpWidget(role == 'personel'
            ? NohutPersonelApp(key: UniqueKey(), cloud: link, onSignOut: () {})
            : NohutOwnerApp(key: UniqueKey(), cloud: link, onSignOut: () {}));
        await settle(t, 6);
        for (final step in path) {
          final hit = targets(t).where((x) => x.label == step).firstOrNull;
          if (hit == null) return;
          await t.tapAt(hit.rect.center);
          await settle(t);
        }
      }

      final queue = <List<String>>[[]];
      final done = <String>{};
      final maxDepth = int.parse(Platform.environment['NOHUT_WALK_DEPTH'] ?? '2');
      while (queue.isNotEmpty) {
        final path = queue.removeAt(0);
        errors.clear();
        await open(path);
        final here = targets(t);
        for (final x in here) {
          if (!done.add(x.label)) continue;
          errors.clear();
          await open(path);
          final target = targets(t).where((y) => y.label == x.label).firstOrNull;
          if (target == null) continue;
          final before = look(t), sent = cloud.commands.length;
          final seen = texts().toSet();
          await t.tapAt(target.rect.center);
          await settle(t);
          final after = look(t);
          final fresh = texts().where((s) => !seen.contains(s)).toSet().toList();
          cases.add({
            'role': role, 'path': path, 'tap': x.label,
            'ok': errors.isEmpty && (before != after || cloud.commands.length > sent),
            if (errors.isNotEmpty) 'errors': errors.toSet().toList(),
            if (before == after && cloud.commands.length == sent) 'nothing': true,
            'commands': [for (final c in cloud.commands.skip(sent)) c['p_action']],
            'new': fresh.take(40).toList(), if (cloud.unknown.isNotEmpty) 'unknown': cloud.unknown.toList(),
          });
          if (path.length + 1 < maxDepth && before != after) queue.add([...path, x.label]);
        }
      }
      await t.pumpWidget(const SizedBox());
      FlutterError.onError = old;
    }, timeout: const Timeout(Duration(minutes: 9)));
  }
}
