/// Tarifler (owner 2026-12-23): how the shop makes its mixes and sauces. Any
/// Personel or Yönetici reads and edits them; while preparing, every
/// ingredient is ticked off so none is forgotten. The recipes live in the
/// cloud only, never in the source code.
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'tr.dart';
import 'cloud_link.dart';
import 'pos_api.dart' show requestId, rows;
import 'recipe_amount.dart';
import 'recipe_words.dart';
import 'week_look.dart' show weekGold, weekSoft;
import 'style.dart';
import 'work_page.dart' show WorkFormat;

const _storage = FlutterSecureStorage();
const _offline = 'Bağlantı kurulamadı. Tekrar deneyin.';

String _s(Object? v) => '${v ?? ''}'.trim();
/// What people typed stays as it is in every language.
String _own(Object? v) => '${_s(v).replaceAll('¦', '|')}¦';
/// The usual kitchen words in the person's language (owner 2026-12-24).
String _word(Object? v) => _own(recipeWord(_s(v)));

String _when(Object? iso) {
  final t = DateTime.tryParse('$iso')?.toLocal();
  if (t == null) return '';
  String two(int v) => '$v'.padLeft(2, '0');
  return '${WorkFormat.day('${t.year}-${two(t.month)}-${two(t.day)}')} ${two(t.hour)}:${two(t.minute)}';
}

void _say(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..clearSnackBars()
  ..showSnackBar(SnackBar(content: Text(text)));

/// The ticks of a started checklist, kept on this phone until it is finished.
/// They belong to one text of the recipe and are forgotten after a day.
abstract final class RecipeTicks {
  static String _key(String id) => 'recipe_ticks_$id';

  static Future<Set<int>> load(String id, int version) async {
    try {
      final m = jsonDecode(await _storage.read(key: _key(id)) ?? 'null');
      if (m is! Map || m['v'] != version) return {};
      final at = DateTime.tryParse('${m['at']}');
      if (at == null || DateTime.now().difference(at).inHours >= 24) return {};
      return {...(m['t'] as List).cast<int>()};
    } catch (_) { return {}; }
  }

  static Future<void> save(String id, int version, Set<int> ticks) async {
    try {
      ticks.isEmpty ? await _storage.delete(key: _key(id))
          : await _storage.write(key: _key(id), value: jsonEncode({'v': version, 'at': DateTime.now().toIso8601String(), 't': [...ticks]}));
    } catch (_) {/* the ticks stay on the screen */}
  }
}

class RecipesPage extends StatelessWidget {
  const RecipesPage({super.key, required this.link});
  final CloudLink link;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Tarifler')),
    body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [RecipeList(link: link)]));
}

/// On the home page of both apps (owner 2026-12-24): one tap to a recipe.
class RecipesCard extends StatefulWidget {
  const RecipesCard({super.key, required this.link, this.onAll});
  final CloudLink link;
  /// Opens the whole list; null pushes [RecipesPage].
  final VoidCallback? onAll;
  @override
  State<RecipesCard> createState() => _RecipesCardState();
}

class _RecipesCardState extends State<RecipesCard> {
  List<Json> recipes = const [];

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final r = await widget.link.read('nohut_recipes_view', const {});
      if (mounted && r['status'] == 'ok') setState(() => recipes = rows(r['recipes']));
    } catch (_) {/* the card still opens the list */}
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    return Card(key: const ValueKey('home-recipes'), clipBehavior: Clip.antiAlias, color: nc.brandPanel, child: InkWell(
      onTap: widget.onAll ?? () => _open(RecipesPage(link: widget.link)),
      child: Padding(padding: const EdgeInsets.symmetric(vertical: 13), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsetsDirectional.only(start: 16, end: 12), child: Row(children: [
          const Icon(Icons.soup_kitchen_outlined, color: weekGold),
          const SizedBox(width: 10),
          const Expanded(child: Text('Tarifler', style: TextStyle(color: weekGold, fontWeight: FontWeight.w800, fontSize: 15.5))),
          if (recipes.isNotEmpty) Text('${recipes.length} tarif', style: const TextStyle(color: weekSoft, fontSize: 13, fontWeight: FontWeight.w600)),
          const Icon(Icons.chevron_right, color: weekSoft),
        ])),
        if (recipes.isEmpty) const Padding(padding: EdgeInsetsDirectional.fromSTEB(16, 6, 16, 0), child: Text('Harç ve soslar nasıl yapılır · işaretleyerek hazırla',
            style: TextStyle(color: weekSoft, fontSize: 13)))
        else Padding(padding: const EdgeInsets.only(top: 11), child: SizedBox(height: 46, child: ListView.separated(
          scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 14), itemCount: recipes.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (_, i) => Material(color: Colors.white.withValues(alpha: .1),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: Color(0x66e2c47e))),
            clipBehavior: Clip.antiAlias,
            child: InkWell(key: ValueKey('home-recipe-${recipes[i]['id']}'), onTap: () => _open(RecipePage(link: widget.link, recipe: recipes[i])),
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Center(widthFactor: 1,
                child: Text(_word(recipes[i]['name']), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15.5)))))),
        ))),
      ]))));
  }
}

/// The list itself, also a section of Yönetici.
class RecipeList extends StatefulWidget {
  const RecipeList({super.key, required this.link});
  final CloudLink link;
  @override
  State<RecipeList> createState() => _RecipeListState();
}

class _RecipeListState extends State<RecipeList> {
  List<Json>? recipes;
  bool failed = false;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (failed) setState(() => failed = false);
    try {
      final r = await widget.link.read('nohut_recipes_view', const {});
      if (r['status'] != 'ok') throw const FormatException('recipes');
      if (mounted) setState(() => recipes = rows(r['recipes']));
    } catch (_) {
      if (!mounted) return;
      if (recipes != null) _say(context, _offline);
      setState(() => failed = true);
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    if (mounted) await _load();
  }

  Future<void> _new() async {
    final made = await Navigator.of(context).push(MaterialPageRoute<Json>(builder: (_) => RecipeEditPage(link: widget.link)));
    if (!mounted) return;
    await _load();
    if (made != null && mounted) _say(context, 'Tarif kaydedildi ✓');
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, list = recipes;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Dokunun, malzemeleri tek tek işaretleyerek hazırlayın.', style: TextStyle(color: nc.muted)),
      const SizedBox(height: 12),
      FilledButton.icon(key: const ValueKey('recipe-new'), onPressed: list == null ? null : _new,
          icon: const Icon(Icons.add), label: const Text('Yeni Tarif')),
      const SizedBox(height: 12),
      if (list == null && !failed) const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
      if (list == null && failed) Card(child: NohutEmpty(icon: Icons.cloud_off_outlined, message: _offline, action: 'Tekrar dene', onAction: _load)),
      if (list != null && list.isEmpty) const Card(child: NohutEmpty(icon: Icons.menu_book_outlined, message: 'Henüz tarif yok.')),
      for (final r in list ?? const <Json>[]) Card(clipBehavior: Clip.antiAlias, child: ListTile(
        key: ValueKey('recipe-${r['id']}'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: CircleAvatar(backgroundColor: nc.brandPanel, foregroundColor: Colors.white, child: const Icon(Icons.soup_kitchen_outlined)),
        title: Text(_word(r['name']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16.5)),
        subtitle: Text(['${rows(r['items']).length} malzeme',
          if (r['madeAt'] != null) 'son: ${_when(r['madeAt'])}'].join(' · ')),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _open(RecipePage(link: widget.link, recipe: r)))),
    ]);
  }
}

/// One recipe as a checklist.
class RecipePage extends StatefulWidget {
  const RecipePage({super.key, required this.link, required this.recipe});
  final CloudLink link;
  final Json recipe;
  @override
  State<RecipePage> createState() => _RecipePageState();
}

class _RecipePageState extends State<RecipePage> {
  late Json r = widget.recipe;
  Set<int> ticks = {};
  bool busy = false;

  String get id => '${r['id']}';
  int get version => (r['version'] as num?)?.toInt() ?? 1;
  List<Json> get items => rows(r['items']);

  @override
  void initState() { super.initState(); _ticks(); }

  Future<void> _ticks() async {
    final t = await RecipeTicks.load(id, version);
    if (mounted) setState(() => ticks = t.where((i) => i < items.length).toSet());
  }

  void _set(Set<int> t) {
    setState(() => ticks = t);
    RecipeTicks.save(id, version, t);
  }

  Future<void> _made() async {
    setState(() => busy = true);
    try {
      final a = await widget.link.read('nohut_recipe_made', {'p_id': id});
      if (!mounted) return;
      if (a['status'] != 'ok') { _say(context, 'Bu tarif silinmiş.'); return; }
      _set({});
      setState(() => r = {...r, 'madeAt': (a['recipe'] as Map)['madeAt'], 'madeBy': (a['recipe'] as Map)['madeBy']});
      _say(context, 'Hazırlandı olarak kaydedildi ✓');
    } catch (_) {
      if (mounted) _say(context, _offline);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// A tap on the amount changes just that; the ticks stay.
  Future<void> _amount(int i) async {
    final was = _s(items[i]['amount']);
    final a = await pickRecipeAmount(context, ingredient: _s(items[i]['text']), amount: was);
    if (a == null || a == was || !mounted) return;
    setState(() => busy = true);
    try {
      final all = [for (final (j, x) in items.indexed) j != i ? x : <String, dynamic>{for (final e in x.entries) if (e.key != 'amount') e.key: e.value, if (a.isNotEmpty) 'amount': a}];
      final re = await widget.link.read('nohut_recipe_save', {'p_id': id, 'p_version': version, 'p_name': _s(r['name']),
        'p_items': all, 'p_note': _s(r['note']), 'p_deleted': false});
      if (!mounted) return;
      final now = re['recipe'];
      if (now is Map && now['deleted'] == true) { _say(context, 'Bu tarif silinmiş.'); return; }
      if (re['status'] == 'ok') {
        final keep = ticks;
        setState(() => r = Json.from(now as Map));
        _set(keep);
        _say(context, 'Miktar kaydedildi ✓');
      } else if (re['status'] == 'changed') {
        setState(() { r = Json.from(now as Map); ticks = {}; });
        await _ticks();
        if (mounted) _say(context, 'Tarif az önce değişti. Yeni hali açıldı, miktarı tekrar seçin.');
      } else { _say(context, 'Kaydedilemedi. Bilgileri kontrol edin.'); }
    } catch (_) {
      if (mounted) _say(context, _offline);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _amountButton(int i) {
    final nc = context.nohut, a = _s(items[i]['amount']);
    return ConstrainedBox(constraints: const BoxConstraints(minWidth: 58, maxWidth: 138), child: Material(
      color: a.isEmpty ? Colors.transparent : nc.brandPanel.withValues(alpha: Theme.of(context).brightness == Brightness.dark ? 1 : .08),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: a.isEmpty ? nc.outline : NohutStyle.gold)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(key: ValueKey('recipe-item-amount-$i'), onTap: busy ? null : () => _amount(i), child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9), child: a.isEmpty
          ? Text('+ Miktar', textAlign: TextAlign.center, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: nc.muted))
          : RecipeAmountText(a)))));
  }

  Future<void> _edit() async {
    final now = await Navigator.of(context).push(MaterialPageRoute<Json>(builder: (_) => RecipeEditPage(link: widget.link, recipe: r)));
    if (now == null || !mounted) return;
    if (now['deleted'] == true) return Navigator.of(context).pop();
    setState(() { r = now; ticks = {}; });
    await _ticks();
    if (mounted) _say(context, 'Tarif kaydedildi ✓');
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, all = items, done = all.isNotEmpty && ticks.length == all.length;
    String part(int i) => i < 0 ? '' : _s(all[i]['part']);
    return Scaffold(
      appBar: AppBar(title: Text(_word(r['name'])), actions: [
        TextButton.icon(key: const ValueKey('recipe-edit'), onPressed: busy ? null : _edit,
            icon: const Icon(Icons.edit_outlined), label: const Text('Düzenle')),
        const SizedBox(width: 6),
      ]),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
        Row(children: [
          Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(
            minHeight: 10, value: all.isEmpty ? 0 : ticks.length / all.length, color: nc.success, backgroundColor: nc.outline))),
          const SizedBox(width: 12),
          Text('${ticks.length} / ${all.length}', key: const ValueKey('recipe-count'), textDirection: TextDirection.ltr,
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: nc.heading)),
        ]),
        const SizedBox(height: 10),
        for (var i = 0; i < all.length; i++) ...[
          if (part(i) != part(i - 1)) Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 4), child: part(i).isEmpty
              ? Divider(color: nc.outline)
              : Text(_word(part(i)), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: nc.heading))),
          Card(
            color: ticks.contains(i) ? nc.successSoft : null,
            clipBehavior: Clip.antiAlias,
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: CheckboxListTile(
              key: ValueKey('recipe-item-$i'),
              value: ticks.contains(i),
              onChanged: (v) => _set(v == true ? {...ticks, i} : ({...ticks}..remove(i))),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              title: Text(_word(all[i]['text']), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700,
                  decoration: ticks.contains(i) ? TextDecoration.lineThrough : null, color: ticks.contains(i) ? nc.muted : nc.ink)),
              secondary: _amountButton(i),
            )),
        ],
        if (_s(r['note']).isNotEmpty) ...[
          const NohutSection('Yapılışı'),
          Card(child: Padding(padding: const EdgeInsets.all(16), child: Text(_word(r['note']), style: const TextStyle(fontSize: 15.5, height: 1.45)))),
        ],
        const SizedBox(height: 12),
        if (r['madeAt'] != null) Text('Son hazırlayan: ${r['madeBy'] ?? '—'} · ${_when(r['madeAt'])}', style: TextStyle(color: nc.muted, fontSize: 13)),
        Text('Son değiştiren: ${r['updatedBy'] ?? '—'} · ${_when(r['updatedAt'])}', style: TextStyle(color: nc.muted, fontSize: 13)),
      ]),
      bottomNavigationBar: SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: Row(children: [
        if (ticks.isNotEmpty) ...[
          OutlinedButton(key: const ValueKey('recipe-clear'), onPressed: busy ? null : () => _set({}), child: const Text('Baştan')),
          const SizedBox(width: 10),
        ],
        Expanded(child: FilledButton.icon(key: const ValueKey('recipe-made'), onPressed: done && !busy ? _made : null,
            icon: const Icon(Icons.check), label: Text(done ? 'Hazırlandı' : 'Önce hepsini işaretleyin'))),
      ]))),
    );
  }
}

class _Line {
  _Line({String text = '', this.amount = '', this.heading = false}) : text = TextEditingController(text: text);
  final TextEditingController text;
  String amount;
  final focus = FocusNode();
  /// A title such as "Üst": the rows under it belong to it.
  final bool heading;
  void dispose() { text.dispose(); focus.dispose(); }
}

/// New or existing recipe; pops with the saved one.
class RecipeEditPage extends StatefulWidget {
  const RecipeEditPage({super.key, required this.link, this.recipe});
  final CloudLink link;
  final Json? recipe;
  @override
  State<RecipeEditPage> createState() => _RecipeEditPageState();
}

class _RecipeEditPageState extends State<RecipeEditPage> {
  late final String id = '${widget.recipe?['id'] ?? requestId()}';
  late int version = (widget.recipe?['version'] as num?)?.toInt() ?? 0;
  late final name = TextEditingController(text: _s(widget.recipe?['name']));
  late final note = TextEditingController(text: _s(widget.recipe?['note']));
  final lines = <_Line>[];
  final _gone = <_Line>[];
  bool busy = false;
  String? error;
  late final String _before;

  @override
  void initState() {
    super.initState();
    var part = '';
    for (final i in rows(widget.recipe?['items'])) {
      if (_s(i['part']) != part) lines.add(_Line(text: part = _s(i['part']), heading: true));
      lines.add(_Line(text: _s(i['text']), amount: _s(i['amount'])));
    }
    while (lines.length < 3 && widget.recipe == null) { lines.add(_Line()); }
    _before = _now;
  }

  @override
  void dispose() {
    for (final l in [...lines, ..._gone]) { l.dispose(); }
    name.dispose(); note.dispose();
    super.dispose();
  }

  List<Json> get _items {
    var part = '';
    final out = <Json>[];
    for (final l in lines) {
      final t = l.text.text.trim(), a = l.amount.trim();
      if (l.heading) { part = t; continue; }
      if (t.isEmpty && a.isEmpty) continue;
      out.add({'text': t, if (a.isNotEmpty) 'amount': a, if (part.isNotEmpty) 'part': part});
    }
    return out;
  }

  String get _now => jsonEncode([name.text.trim(), note.text.trim(), _items]);

  void _add({bool heading = false}) {
    final l = _Line(heading: heading);
    setState(() => lines.add(l));
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) l.focus.requestFocus(); });
  }

  Future<bool> _ask(String title, String text, String yes, {Key? key}) async => await showDialog<bool>(context: context, builder: (d) => AlertDialog(
    title: Text(title), content: Text(text), actions: [
      TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Vazgeç')),
      FilledButton(key: key, onPressed: () => Navigator.pop(d, true), child: Text(yes)),
    ])) ?? false;

  Future<void> _save({bool delete = false}) async {
    final items = delete ? rows(widget.recipe!['items']) : _items;
    if (!delete) {
      final wrong = name.text.trim().isEmpty ? 'Tarifin adını yazın.' : items.isEmpty ? 'En az bir malzeme yazın.'
          : items.any((i) => _s(i['text']).isEmpty) ? 'Miktarı yazılan her satıra malzeme adı da yazın.' : null;
      if (wrong != null) return setState(() => error = wrong);
    }
    setState(() { busy = true; error = null; });
    try {
      var r = await _send(items, delete);
      if (r['status'] == 'changed' && mounted) {
        final other = r['recipe'] as Map;
        if (!await _ask('Tarif az önce değişti', '${other['updatedBy'] ?? '—'} bu tarifi değiştirdi. Sizin yazdığınız kaydedilsin mi?',
            'Benimkini kaydet', key: const ValueKey('recipe-overwrite'))) return;
        version = (other['version'] as num).toInt();
        r = await _send(items, delete);
      }
      if (!mounted) return;
      if (r['status'] == 'ok') return Navigator.of(context).pop(Json.from(r['recipe'] as Map));
      setState(() => error = r['status'] == 'full' ? 'En fazla 200 tarif kaydedilebilir.' : 'Kaydedilemedi. Bilgileri kontrol edin.');
    } catch (_) {
      if (mounted) setState(() => error = _offline);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<Json> _send(List<Json> items, bool delete) => widget.link.read('nohut_recipe_save', {'p_id': id, 'p_version': version,
    'p_name': delete ? _s(widget.recipe!['name']) : name.text.trim(), 'p_items': items,
    'p_note': delete ? _s(widget.recipe!['note']) : note.text.trim(), 'p_deleted': delete});

  Widget _row(int i) {
    final l = lines[i], nc = context.nohut;
    return Padding(key: ObjectKey(l), padding: const EdgeInsets.only(bottom: 8), child: Row(children: [
      ReorderableDragStartListener(index: i, child: Padding(padding: const EdgeInsetsDirectional.only(end: 8, top: 10, bottom: 10),
          child: Icon(Icons.drag_indicator, color: nc.muted))),
      Expanded(flex: 3, child: TextField(key: ValueKey('recipe-text-$i'), controller: l.text, focusNode: l.focus, maxLength: l.heading ? 40 : 120,
        textCapitalization: TextCapitalization.sentences, textInputAction: TextInputAction.next,
        style: l.heading ? const TextStyle(fontWeight: FontWeight.w800) : null,
        decoration: InputDecoration(labelText: l.heading ? 'Başlık' : 'Malzeme¦satır', counterText: ''))),
      if (!l.heading) ...[
        const SizedBox(width: 8),
        Expanded(flex: 2, child: InkWell(key: ValueKey('recipe-amount-$i'), borderRadius: BorderRadius.circular(12),
          onTap: () async {
            FocusScope.of(context).unfocus();
            final a = await pickRecipeAmount(context, ingredient: l.text.text.trim(), amount: l.amount);
            if (a != null && mounted) setState(() => l.amount = a);
          },
          child: InputDecorator(isEmpty: l.amount.isEmpty, decoration: const InputDecoration(labelText: 'Miktar'),
            child: l.amount.isEmpty ? null : Align(alignment: AlignmentDirectional.centerStart, heightFactor: 1, child: RecipeAmountText(l.amount, size: 17))))),
      ],
      IconButton(key: ValueKey('recipe-remove-$i'), tooltip: 'Satırı sil', onPressed: () => setState(() => _gone.add(lines.removeAt(i))),
          icon: Icon(Icons.close, color: nc.muted)),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) async {
        if (did || busy) return;
        final nav = Navigator.of(context);
        if (_now == _before || await _ask('Kaydedilmedi', 'Değişiklikleriniz kaydedilmedi. Çıkılsın mı?', 'Çık', key: const ValueKey('recipe-leave'))) nav.pop();
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.recipe == null ? 'Yeni Tarif' : 'Tarifi Düzenle'), actions: [
          if (widget.recipe != null) IconButton(key: const ValueKey('recipe-delete'), tooltip: 'Tarifi sil',
            onPressed: busy ? null : () async {
              if (await _ask('Tarif silinsin mi?', 'Tarif herkesin listesinden kalkar.', 'Sil', key: const ValueKey('recipe-delete-yes'))) await _save(delete: true);
            }, icon: Icon(Icons.delete_outline, color: nc.danger)),
          const SizedBox(width: 6),
        ]),
        body: ReorderableListView.builder(
          buildDefaultDragHandles: false,
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 32),
          header: Padding(padding: const EdgeInsets.only(bottom: 16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(key: const ValueKey('recipe-name'), controller: name, maxLength: 80, textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Tarifin adı', prefixIcon: Icon(Icons.soup_kitchen_outlined), counterText: '')),
            const SizedBox(height: 14),
            Text('Malzemeler', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: nc.heading)),
          ])),
          itemCount: lines.length,
          itemBuilder: (_, i) => _row(i),
          onReorder: (from, to) => setState(() => lines.insert(to > from ? to - 1 : to, lines.removeAt(from))),
          footer: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(key: const ValueKey('recipe-add'), onPressed: lines.length >= 60 ? null : _add,
                  icon: const Icon(Icons.add), label: const Text('Malzeme ekle')),
              TextButton.icon(key: const ValueKey('recipe-add-title'), onPressed: lines.length >= 60 ? null : () => _add(heading: true),
                  icon: const Icon(Icons.title), label: const Text('Başlık ekle')),
            ]),
            const SizedBox(height: 16),
            TextField(key: const ValueKey('recipe-note'), controller: note, minLines: 3, maxLines: 10, maxLength: 2000,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Yapılışı (isteğe bağlı)', alignLabelWithHint: true, counterText: '')),
          ]),
        ),
        bottomNavigationBar: SafeArea(child: Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 12 + MediaQuery.viewInsetsOf(context).bottom), child: Column(mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(error!, key: const ValueKey('recipe-error'),
                  style: TextStyle(color: nc.danger, fontWeight: FontWeight.w700))),
              FilledButton.icon(key: const ValueKey('recipe-save'), onPressed: busy ? null : _save,
                  icon: const Icon(Icons.check), label: Text(busy ? 'Kaydediliyor…' : 'Kaydet')),
            ]))),
      ),
    );
  }
}
