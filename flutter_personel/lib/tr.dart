/// The phone app in Turkish, English, French and Arabic (owner 2026-12-22).
///
/// The code keeps its Turkish texts: they are the keys, and what is stored,
/// sent and compared stays Turkish. The widgets below translate when they are
/// drawn, so a screen imports this file instead of material.dart and needs
/// nothing else. A text that is not a widget goes through [tr].
library;

import 'package:flutter/material.dart' as m;

import 'l10n.dart';

export 'package:flutter/material.dart' hide Text, SelectableText, InputDecoration, IconButton, Tooltip, NavigationDestination;

enum AppLang {
  tr('Türkçe'), en('English'), fr('Français'), ar('العربية');
  const AppLang(this.label);
  /// Its own name, never translated.
  final String label;
}

/// Turkish until the app reads the phone or the person's choice.
final appLang = m.ValueNotifier<AppLang>(AppLang.tr);

bool get rtl => appLang.value == AppLang.ar;

const _calendar = <String, (String, String, String)>{
  'Pzt': ('Mon', 'lun.', 'الاثنين'), 'Sal': ('Tue', 'mar.', 'الثلاثاء'), 'Çar': ('Wed', 'mer.', 'الأربعاء'), 'Per': ('Thu', 'jeu.', 'الخميس'),
  'Cum': ('Fri', 'ven.', 'الجمعة'), 'Cmt': ('Sat', 'sam.', 'السبت'), 'Paz': ('Sun', 'dim.', 'الأحد'),
  'Oca': ('Jan', 'janv.', 'يناير'), 'Şub': ('Feb', 'févr.', 'فبراير'), 'Mar': ('Mar', 'mars', 'مارس'), 'Nis': ('Apr', 'avr.', 'أبريل'),
  'May': ('May', 'mai', 'مايو'), 'Haz': ('Jun', 'juin', 'يونيو'), 'Tem': ('Jul', 'juil.', 'يوليو'), 'Ağu': ('Aug', 'août', 'أغسطس'),
  'Eyl': ('Sep', 'sept.', 'سبتمبر'), 'Eki': ('Oct', 'oct.', 'أكتوبر'), 'Kas': ('Nov', 'nov.', 'نوفمبر'), 'Ara': ('Dec', 'déc.', 'ديسمبر'),
  'Pazartesi': ('Monday', 'lundi', 'الاثنين'), 'Salı': ('Tuesday', 'mardi', 'الثلاثاء'), 'Çarşamba': ('Wednesday', 'mercredi', 'الأربعاء'),
  'Perşembe': ('Thursday', 'jeudi', 'الخميس'), 'Cuma': ('Friday', 'vendredi', 'الجمعة'), 'Cumartesi': ('Saturday', 'samedi', 'السبت'),
  'Pazar': ('Sunday', 'dimanche', 'الأحد'),
  'Ocak': ('January', 'janvier', 'يناير'), 'Şubat': ('February', 'février', 'فبراير'), 'Mart': ('March', 'mars', 'مارس'),
  'Nisan': ('April', 'avril', 'أبريل'), 'Mayıs': ('May', 'mai', 'مايو'), 'Haziran': ('June', 'juin', 'يونيو'), 'Temmuz': ('July', 'juillet', 'يوليو'),
  'Ağustos': ('August', 'août', 'أغسطس'), 'Eylül': ('September', 'septembre', 'سبتمبر'), 'Ekim': ('October', 'octobre', 'أكتوبر'),
  'Kasım': ('November', 'novembre', 'نوفمبر'), 'Aralık': ('December', 'décembre', 'ديسمبر'),
};

final _letters = RegExp('[A-Za-zÇĞİÖŞÜçğıöşü]');
final _hole = RegExp(r'\{(\d+)\}');
final _words = RegExp('[A-Za-zÇĞİÖŞÜçğıöşü]+');

String _pick((String, String, String) t, AppLang l) => switch (l) { AppLang.en => t.$1, AppLang.fr => t.$2, _ => t.$3 };

String upperTr(String s) => s.replaceAll('i', 'İ').replaceAll('ı', 'I').toUpperCase();

/// Rows with values in them, the most specific first.
final List<(RegExp, List<int>, int, (String, String, String))> _templates = [
  for (final e in l10n.entries)
    if (_hole.hasMatch(e.key) && _letters.hasMatch(e.key.replaceAll(_hole, '')))
      (RegExp('^${_split(e.key)}\$', dotAll: true), [for (final h in _hole.allMatches(e.key)) int.parse(h[1]!)],
        e.key.replaceAll(_hole, '').length, e.value),
]..sort((a, b) => b.$3.compareTo(a.$3));

String _split(String key) {
  final out = StringBuffer();
  var at = 0;
  for (final h in _hole.allMatches(key)) {
    out..write(RegExp.escape(key.substring(at, h.start)))..write('(.*?)');
    at = h.end;
  }
  out.write(RegExp.escape(key.substring(at)));
  return '$out';
}

final Map<String, (String, String, String)> _upper = {
  for (final e in l10n.entries) if (!_hole.hasMatch(e.key)) upperTr(e.key): e.value};

final _cache = <String, String>{};
AppLang _cacheLang = AppLang.tr;

/// Tests collect here what a screen shows without a translation.
Set<String>? untranslated;

/// [text] in the chosen language; names, notes and dishes stay as they are.
///
/// "Açık¦tema" is the word "Açık" with its meaning, for a word that needs
/// another translation there; "English¦" is never translated.
String tr(String text, [AppLang? lang]) {
  final l = lang ?? appLang.value;
  final mark = text.indexOf('¦');
  if (mark >= 0) {
    final row = l10n[text];
    return l == AppLang.tr || row == null ? text.substring(0, mark) : _pick(row, l);
  }
  if (untranslated != null && _find(text, AppLang.fr, 0) == null) untranslated!.add(text);
  if (l == AppLang.tr) return text;
  if (!_letters.hasMatch(text)) return _percent(text, l);
  if (_cacheLang != l || _cache.length > 4000) { _cache.clear(); _cacheLang = l; }
  final hit = _cache[text];
  if (hit != null) return hit;
  final out = _find(text, l, 0);
  return _cache[text] = _percent(out == null ? text : l == AppLang.ar ? _few(out) : _one(out), l);
}

final _oneMany = RegExp(r'(?<![\d.,:/])1 (orders|bills|reviews|changes|people|products|days|hours|tables|pieces|dishes|items|shifts|weeks|receipts|notifications|commandes|additions|personnes|modifications|produits|jours|heures|pièces|semaines|services|tickets)\b');

/// "1 orders" → "1 order". Turkish uses one form with every number.
String _one(String s) => s.replaceAllMapped(_oneMany, (m) => '1 ${switch (m[1]!) {
      'people' => 'person', 'dishes' => 'dish', final w => w.substring(0, w.length - 1)}}');

const _plural = {'طلب': 'طلبات', 'منتج': 'منتجات', 'يوم': 'أيام', 'ساعة': 'ساعات', 'دقيقة': 'دقائق', 'تقييم': 'تقييمات', 'فاتورة': 'فواتير',
  'طاولة': 'طاولات', 'قطعة': 'قطع', 'سجل': 'سجلات', 'حساب': 'حسابات', 'تغيير': 'تغييرات', 'إشعار': 'إشعارات', 'حجز': 'حجوزات', 'شخص': 'أشخاص'};
final _counted = RegExp('(?<![\\d.,:/#])(\\d+) (${[..._plural.keys, 'أشخاص'].join('|')})(?![\u0600-\u06ff])');

/// Arabic counts 3 to 10 with the plural: "6 طلبات", but "24 طلب".
String _few(String s) => s.replaceAllMapped(_counted, (m) {
  final n = int.parse(m[1]!), word = m[2] == 'أشخاص' ? 'شخص' : m[2]!;
  return '$n ${n >= 3 && n <= 10 ? _plural[word] : word}';
});

/// Turkish writes %20, the others 20%.
String _percent(String s, AppLang l) => s.replaceAllMapped(RegExp(r'%(\d+(?:[.,]\d+)?)'), (m) => l == AppLang.fr ? '${m[1]} %' : '${m[1]}%');

String? _find(String text, AppLang l, int depth) {
  if (!_letters.hasMatch(text)) return text;
  final exact = l10n[text];
  if (exact != null) return _pick(exact, l);
  final trimmed = text.trim();
  if (trimmed != text) {
    final t = _find(trimmed, l, depth);
    return t == null ? null : text.replaceFirst(trimmed, t);
  }
  if (depth > 6) return null;
  // Lists: every part by itself, a name or a dish in between stays.
  for (final sep in const ['\n', ' · ']) {
    if (!text.contains(sep)) continue;
    // A sentence that has the separator inside it goes first.
    final whole = _template(text, l, depth, atLeast: 12);
    if (whole != null) return whole;
    var found = false;
    final parts = [for (final p in text.split(sep)) () {
      final t = _find(p, l, depth + 1);
      if (t != null) found = true;
      return t ?? _inside(p, l);
    }()];
    return found ? parts.join(sep) : null;
  }
  final date = _dates(text, l);
  if (date != null) return date;
  final t = _template(text, l, depth);
  if (t != null) return t;
  final up = _upper[text];
  if (up != null) return _pick(up, l).toUpperCase();
  if (text.contains(', ')) {
    final parts = [for (final p in text.split(', ')) _find(p, l, depth + 1)];
    if (parts.every((p) => p != null)) return parts.join(l == AppLang.ar ? '، ' : ', ');
  }
  return null;
}

/// "Pzt 21 Ara – Paz 27 Ara": only calendar words and digits.
String? _dates(String text, AppLang l) {
  final words = _words.allMatches(text).map((w) => w[0]!);
  if (words.isEmpty || !words.every(_calendar.containsKey)) return null;
  return text.replaceAllMapped(_words, (w) => _pick(_calendar[w[0]]!, l));
}

String? _template(String text, AppLang l, int depth, {int atLeast = 1}) {
  for (final (re, holes, length, value) in _templates) {
    if (length < atLeast) return null;
    if (length > text.length) continue;
    final hit = re.firstMatch(text);
    if (hit == null) continue;
    final args = {for (var i = 0; i < holes.length; i++) holes[i]: hit[i + 1]!};
    return _pick(value, l).replaceAllMapped(_hole, (h) {
      final a = args[int.parse(h[1]!)] ?? '';
      return _find(a, l, depth + 1) ?? _inside(a, l);
    });
  }
  return null;
}

String? _tr(String? s) => s == null ? null : tr(s);

/// Draws every screen again in the new language, open sheets too.
void redrawAll() {
  void visit(m.Element e) { e.markNeedsBuild(); e.visitChildren(visit); }
  m.WidgetsBinding.instance.rootElement?.visitChildren(visit);
}

class Text extends m.Text {
  const Text(super.data, {super.key, super.style, super.strutStyle, super.textAlign, super.textDirection, super.softWrap,
    super.overflow, super.textScaler, super.maxLines, super.semanticsLabel});
  const Text.rich(super.textSpan, {super.key, super.style, super.textAlign, super.overflow, super.maxLines}) : super.rich();
  @override
  String? get data => _tr(super.data);
  // Arabic screen: a name or a dish in Latin letters reads from left to right
  // and still stands on the right side.
  bool get _latin => rtl && super.textSpan == null && isLatin(data ?? '');
  @override
  m.TextDirection? get textDirection => super.textDirection ?? (_latin ? m.TextDirection.ltr : null);
  @override
  m.TextAlign? get textAlign => !_latin ? super.textAlign : switch (super.textAlign) {
    null || m.TextAlign.start => m.TextAlign.right, m.TextAlign.end => m.TextAlign.left, final a => a };
}

final _arabic = RegExp('[\u0600-\u06ff]');
bool isLatin(String s) => _letters.hasMatch(s) && !_arabic.hasMatch(s);

/// A Latin name or number inside an Arabic sentence keeps its own order.
String _inside(String s, AppLang l) => l == AppLang.ar && s.trim().contains(RegExp(r'[\s×–]')) && isLatin(s) ? '\u2068$s\u2069' : s;

class SelectableText extends m.SelectableText {
  const SelectableText(super.data, {super.key, super.style, super.textAlign, super.maxLines});
  @override
  String? get data => _tr(super.data);
}

class Tooltip extends m.Tooltip {
  const Tooltip({super.key, super.message, super.child});
  @override
  String? get message => _tr(super.message);
}

class InputDecoration extends m.InputDecoration {
  const InputDecoration({super.icon, super.label, super.labelText, super.labelStyle, super.helperText, super.helperMaxLines, super.hintText,
    super.hintStyle, super.errorText, super.errorMaxLines, super.floatingLabelBehavior, super.isDense, super.contentPadding, super.prefixIcon,
    super.prefixText, super.prefix, super.suffixIcon, super.suffixText, super.suffix, super.counterText, super.counter, super.filled,
    super.fillColor, super.border, super.enabledBorder, super.focusedBorder, super.enabled, super.constraints, super.alignLabelWithHint,
    super.prefixIconConstraints, super.suffixIconConstraints});
  @override
  String? get labelText => _tr(super.labelText);
  @override
  String? get helperText => _tr(super.helperText);
  @override
  String? get hintText => _tr(super.hintText);
  @override
  String? get errorText => _tr(super.errorText);
}

class NavigationDestination extends m.NavigationDestination {
  const NavigationDestination({super.key, required super.icon, super.selectedIcon, required super.label, super.tooltip, super.enabled});
  @override
  String get label => tr(super.label);
}

class IconButton extends m.IconButton {
  const IconButton({super.key, super.iconSize, super.visualDensity, super.padding, super.alignment, super.color, super.disabledColor,
    required super.onPressed, super.tooltip, super.constraints, super.style, super.isSelected, super.selectedIcon, required super.icon});
  const IconButton.filled({super.key, super.iconSize, super.visualDensity, super.padding, super.color, super.disabledColor,
    required super.onPressed, super.tooltip, super.constraints, super.style, super.isSelected, super.selectedIcon, required super.icon}) : super.filled();
  const IconButton.filledTonal({super.key, super.iconSize, super.visualDensity, super.padding, super.color, super.disabledColor,
    required super.onPressed, super.tooltip, super.constraints, super.style, super.isSelected, super.selectedIcon, required super.icon}) : super.filledTonal();
  const IconButton.outlined({super.key, super.iconSize, super.visualDensity, super.padding, super.color, super.disabledColor,
    required super.onPressed, super.tooltip, super.constraints, super.style, super.isSelected, super.selectedIcon, required super.icon}) : super.outlined();
  @override
  String? get tooltip => _tr(super.tooltip);
}
