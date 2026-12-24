/// Quick choices for a Dürüm (owner 2026-12-22): what to leave out and how
/// hot. The heat is the first part of the line's note, so it is on the
/// kitchen slip, in alerts and on every screen without a new field.
const wrapRemovals = ['Nane', 'Domates', 'Göbek marul', 'Tarator sos', 'Tahinli sos', 'Salatalık', 'Turşu'];
const spiceLevels = ['Acısız', 'Az acılı', 'Çok acılı'];

bool isWrap(Object? name, [Object? category]) =>
    category == 'wrap' || RegExp('d[üÜ]r[üÜ]m', caseSensitive: false).hasMatch('${name ?? ''}');

/// The heat in a note, or null (normal).
String? spiceOf(String note) {
  final first = note.split(' · ').first.trim();
  return spiceLevels.contains(first) ? first : null;
}

String noteWithoutSpice(String note) =>
    spiceOf(note) == null ? note.trim() : note.split(' · ').skip(1).join(' · ').trim();

String noteWithSpice(String note, String? spice) =>
    [?spice, if (noteWithoutSpice(note).isNotEmpty) noteWithoutSpice(note)].join(' · ');

/// Half a portion for half the price, and a discount on one product (owner
/// 2026-12-22). Both are written at the start of the line's note, so the
/// kitchen reads them and Nohut POS can work out the price again.
const halfPortion = 'Yarım porsiyon';
const productCuts = [10, 20, 25, 50, 100];

class PriceNote {
  const PriceNote({this.half = false, this.cut = 0, this.text = ''});

  /// Reads "Yarım porsiyon · İndirim %20 · bol limon" (without the heat).
  factory PriceNote.of(String note) {
    final parts = note.split(' · ').map((p) => p.trim()).toList();
    var half = false, cut = 0;
    if (parts.first == halfPortion) {
      half = true;
      parts.removeAt(0);
    }
    final m = parts.isEmpty ? null : RegExp(r'^İndirim %(\d{1,3})$').firstMatch(parts.first);
    final p = int.tryParse(m?.group(1) ?? '') ?? 0;
    if (p >= 1 && p <= 100) {
      cut = p;
      parts.removeAt(0);
    }
    return PriceNote(half: half, cut: cut, text: parts.join(' · ').trim());
  }

  final bool half;
  final int cut;
  final String text;
  bool get changesPrice => half || cut > 0;
  String get full => [if (half) halfPortion, if (cut > 0) 'İndirim %$cut', if (text.trim().isNotEmpty) text.trim()].join(' · ');

  /// Difference to a price of [cents] for one piece (0 or negative).
  int delta(int cents) {
    final portion = half ? (cents / 2).round() : cents;
    return portion - (portion * cut / 100).round() - cents;
  }
}

/// The same for a whole stored note, with the heat still in front.
PriceNote priceOfNote(String note) => PriceNote.of(noteWithoutSpice(note));

/// What was chosen for one piece of a line.
class UnitChoice {
  UnitChoice({Iterable<String> removed = const [], this.spice, String note = '', this.other = '', bool? half, int? cut})
      : removed = {...removed}, half = half ?? PriceNote.of(note).half, cut = cut ?? PriceNote.of(note).cut,
        note = PriceNote.of(note).text;

  /// From a stored line or menu component.
  factory UnitChoice.ofLine({required String note, Iterable<String> removed = const [], required bool wrap}) =>
      UnitChoice(removed: removed, spice: wrap ? spiceOf(note) : null, note: wrap ? noteWithoutSpice(note) : note);

  final Set<String> removed;
  String? spice;
  String note, other;
  bool half;
  int cut;

  PriceNote get price => PriceNote(half: half, cut: cut, text: note);
  String get fullNote => noteWithSpice(price.full, spice);
  bool get changed => allRemoved.isNotEmpty || fullNote.isNotEmpty;
  List<String> get allRemoved =>
      {...removed, ...other.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty)}.toList();
  bool sameAs(UnitChoice o) {
    final a = allRemoved, b = o.allRemoved;
    return fullNote == o.fullNote && a.length == b.length && a.toSet().containsAll(b);
  }
}

/// "2 dürüm: tap 1 or 2, then what to leave out" (owner 2026-12-22). [at] is
/// the chosen piece, null = all of them together.
class UnitChoices {
  UnitChoices(int count, UnitChoice Function() start) : units = [for (var i = 0; i < count; i++) start()],
      at = count > 1 ? 0 : null;

  /// More pieces than this are only edited together.
  static const maxPieces = 12;
  final List<UnitChoice> units;
  int? at;

  UnitChoice get shown => units[at ?? 0];
  Iterable<UnitChoice> get _targets => at == null ? units : [units[at!]];
  bool removedNow(String name) => _targets.every((u) => u.removed.contains(name));
  String? get spice => _targets.every((u) => u.spice == shown.spice) ? shown.spice : null;
  String get note => _targets.every((u) => u.note == shown.note) ? shown.note : '';
  String get other => _targets.every((u) => u.other == shown.other) ? shown.other : '';
  void setRemoved(String name, bool on) {
    for (final u in _targets) {
      on ? u.removed.add(name) : u.removed.remove(name);
    }
  }

  bool get half => _targets.every((u) => u.half);
  int get cut => _targets.every((u) => u.cut == shown.cut) ? shown.cut : 0;
  void setHalf(bool on) { for (final u in _targets) { u.half = on; } }
  void setCut(int percent) { for (final u in _targets) { u.cut = percent; } }
  void setSpice(String? s) { for (final u in _targets) { u.spice = s; } }
  void setNote(String s) { for (final u in _targets) { u.note = s; } }
  void setOther(String s) { for (final u in _targets) { u.other = s; } }

  /// Equal pieces share one line again, in order.
  List<({int qty, UnitChoice choice})> get groups {
    final out = <({int qty, UnitChoice choice})>[];
    for (final u in units) {
      final i = out.indexWhere((g) => g.choice.sameAs(u));
      i < 0 ? out.add((qty: 1, choice: u)) : out[i] = (qty: out[i].qty + 1, choice: out[i].choice);
    }
    return out;
  }
}

/// A campaign: the menu as a whole and every product in it, each with its own
/// removals, heat, note and discount. Two menus can differ from each other.
class MenuChoices {
  MenuChoices(int count, this.parts, UnitChoice Function(int part) start)
      : menus = [for (var i = 0; i < count; i++) [for (var p = 0; p <= parts; p++) start(p)]];

  /// Products in the menu; choice 0 is the menu itself, 1… its products.
  final int parts;
  final List<List<UnitChoice>> menus;
  int at = 0;
  List<UnitChoice> get shown => menus[at];

  List<({int qty, List<UnitChoice> choices})> get groups {
    final out = <({int qty, List<UnitChoice> choices})>[];
    for (final m in menus) {
      final i = out.indexWhere((g) => [for (var p = 0; p <= parts; p++) g.choices[p].sameAs(m[p])].every((x) => x));
      i < 0 ? out.add((qty: 1, choices: m)) : out[i] = (qty: out[i].qty + 1, choices: out[i].choices);
    }
    return out;
  }
}

/// Short names for the small buttons of the board; the kitchen reads the full ones.
const wrapRemovalShort = {'Göbek marul': 'Marul', 'Tarator sos': 'Tarator', 'Tahinli sos': 'Tahinli'};

/// The next heat after a tap: normal, Acısız, Az acılı, Çok acılı, normal.
String? nextSpice(String? now) => now == null ? spiceLevels.first : now == spiceLevels.last ? null : spiceLevels[spiceLevels.indexOf(now) + 1];

/// One Dürüm of the cart; [times] above 1 when a very large line stays whole.
typedef WrapPiece = ({String name, int times, UnitChoice choice});

/// One cart line on the board (owner 2026-12-24: two double, two with potato,
/// two falafel wraps, "hard to do each one"): every Dürüm of the cart is on
/// one page. Part 0 is the line itself, 1… the products of a campaign.
class WrapBoardLine {
  WrapBoardLine(this.qty, this.parts)
      : _each = qty > 1 && qty <= UnitChoices.maxPieces,
        _choices = MenuChoices(qty > 1 && qty <= UnitChoices.maxPieces ? qty : 1, parts.length - 1,
            (p) => UnitChoice.ofLine(note: parts[p].note, removed: parts[p].removed, wrap: parts[p].wrap));

  final int qty;
  final List<({String name, String note, List<String> removed, bool wrap})> parts;
  final bool _each;
  final MenuChoices _choices;

  List<WrapPiece> get pieces => [for (final m in _choices.menus) for (var p = 0; p < parts.length; p++)
    if (parts[p].wrap) (name: parts[p].name, times: _each ? 1 : qty, choice: m[p])];

  /// The lines that replace this one: equal pieces stay together.
  List<({int qty, List<UnitChoice> choices})> get groups =>
      _each ? _choices.groups : [(qty: qty, choices: _choices.menus.single)];
}

/// "Same as the one above": what is left out and the heat, not note or price.
void copyWrap(UnitChoice from, UnitChoice to) {
  to.removed..clear()..addAll(from.removed);
  to..spice = from.spice..other = from.other;
}
