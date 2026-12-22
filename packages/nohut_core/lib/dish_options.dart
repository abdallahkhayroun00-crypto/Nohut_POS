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

/// What was chosen for one piece of a line.
class UnitChoice {
  UnitChoice({Iterable<String> removed = const [], this.spice, this.note = '', this.other = ''}) : removed = {...removed};
  final Set<String> removed;
  String? spice;
  String note, other;

  String get fullNote => noteWithSpice(note, spice);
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
