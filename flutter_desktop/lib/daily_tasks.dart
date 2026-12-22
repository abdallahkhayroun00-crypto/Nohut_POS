/// Opening and closing tasks and who did them (owner 2026-12-22). The list is
/// the owner's; each day keeps who ticked what and when.
library;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'nohut_ui.dart';
import 'notice.dart';
import 'operations_ui.dart' show EditState;
import 'order_reporting.dart' show istanbulDay;
import 'pos_logic.dart';
import 'product_links.dart' show foldName;
import 'staff_stats.dart' show StaffFace;

const taskKinds = {'open': 'Açılış', 'close': 'Kapanış'};

/// Offered once, only when the owner presses the button.
const taskIdeas = {
  'open': ['Işıkları ve tabelayı aç', 'Fritözü ve ocakları aç', 'Sebzeleri hazırla', 'Masaları sil', 'Kasadaki parayı say'],
  'close': ['Fritözü ve ocakları kapat', 'Mutfağı ve tezgâhı temizle', 'Çöpü at', 'Kasayı say', 'Kapıyı kilitle'],
};

class TaskDone {
  const TaskDone(this.staff, this.at);
  final String staff;
  final DateTime? at;
}

Json _tasks(Json state) => (state['dailyTasks'] is Map ? state['dailyTasks'] as Map : state['dailyTasks'] = <String, dynamic>{}) as Json;

List<Json> dailyTaskList(Json state, String kind) => [
  for (final t in asMaps((state['dailyTasks'] as Map?)?['list'])) if (t['kind'] == kind && t['removed'] != true) t];

Map<int, TaskDone> tasksDone(Json state, String day) => {
  for (final d in asMaps((state['dailyTasks'] as Map?)?['done']))
    if (d['day'] == day && d['task'] is int) d['task'] as int: TaskDone('${d['staff']}', DateTime.tryParse('${d['at']}')),
};

int addDailyTask(Json state, String kind, String text) {
  final clean = text.trim(), list = _tasks(state).putIfAbsent('list', () => <dynamic>[]) as List;
  if (clean.isEmpty || clean.length > 120) throw const FormatException('Görevi yazın.');
  if (!taskKinds.containsKey(kind)) throw const FormatException('Görev türü geçersiz.');
  if (dailyTaskList(state, kind).any((t) => foldName('${t['text']}') == foldName(clean))) {
    throw const FormatException('Bu görev zaten var.');
  }
  final id = asMaps(list).fold<int>(0, (n, t) => t['id'] as int > n ? t['id'] as int : n) + 1;
  list.add({'id': id, 'kind': kind, 'text': clean});
  return id;
}

/// Past days keep the name of a removed task.
void removeDailyTask(Json state, int id) {
  for (final t in (_tasks(state)['list'] as List? ?? const []).whereType<Map>()) {
    if (t['id'] == id) t['removed'] = true;
  }
}

/// [staff] null takes the tick back.
void markDailyTask(Json state, String day, int id, String? staff, {DateTime? now}) {
  final done = _tasks(state).putIfAbsent('done', () => <dynamic>[]) as List;
  done.removeWhere((d) => d is Map && d['day'] == day && d['task'] == id);
  if (staff != null) {
    if (staff.trim().isEmpty) throw const FormatException('Kim yaptı, seçin.');
    done.add({'day': day, 'task': id, 'staff': staff.trim(), 'at': (now ?? DateTime.now()).toUtc().toIso8601String()});
  }
  // About a year of a normal list.
  if (done.length > 6000) done.removeRange(0, done.length - 6000);
}

class DailyTasksPanel extends StatefulWidget {
  const DailyTasksPanel({super.key, required this.state, required this.edit, this.now});
  final Json state;
  final EditState edit;
  final DateTime? now;
  @override
  State<DailyTasksPanel> createState() => _DailyTasksPanelState();
}

class _DailyTasksPanelState extends State<DailyTasksPanel> {
  int back = 0;
  String? who;
  bool editing = false;

  DateTime get _date => (widget.now ?? DateTime.now()).toUtc().subtract(Duration(days: back));
  String get _day => istanbulDay(_date);

  Future<void> _add(String kind) async {
    final c = TextEditingController();
    final text = await showDialog<String>(context: context, builder: (d) => AlertDialog(
      title: NoticeTitle('${taskKinds[kind]} görevi', kicker: 'YENİ GÖREV', icon: Icons.playlist_add_check),
      content: SizedBox(width: 420, child: TextField(key: const ValueKey('task-text'), controller: c, autofocus: true, maxLength: 120,
        decoration: const InputDecoration(labelText: 'Yapılacak iş'), onSubmitted: (v) => Navigator.pop(d, v))),
      actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Vazgeç')),
        FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Ekle'))]));
    if (text != null) widget.edit((s) => addDailyTask(s, kind, text));
  }

  Future<void> _tick(Json task, TaskDone? done) async {
    if (done != null) {
      final undo = await askNotice(context, 'İşareti kaldır', 'Görev: ${task['text']}\nYapan: ${done.staff}', confirm: 'Kaldır');
      if (undo) widget.edit((s) => markDailyTask(s, _day, task['id'] as int, null));
      return;
    }
    final staff = who;
    if (staff == null) {
      ScaffoldMessenger.of(context).showSnackBar(noticeBar('Önce kimin yaptığını seçin.', tone: NoticeTone.warning));
      return;
    }
    widget.edit((s) => markDailyTask(s, _day, task['id'] as int, staff));
  }

  Widget _sheet(String kind) {
    final tasks = dailyTaskList(widget.state, kind), done = tasksDone(widget.state, _day);
    final count = tasks.where((t) => done.containsKey(t['id'])).length;
    String two(int n) => '$n'.padLeft(2, '0');
    return LedgerSheet(child: Material(type: MaterialType.transparency, child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LedgerHead(title: taskKinds[kind]!, size: 19,
          subtitle: tasks.isEmpty ? 'Henüz görev yok' : count == tasks.length ? 'Hepsi tamam' : '$count / ${tasks.length} yapıldı',
          trailing: OutlinedButton.icon(key: ValueKey('task-add-$kind'), onPressed: () => _add(kind),
            icon: const Icon(Icons.add, size: 18), label: const Text('Görev Ekle'))),
        if (tasks.isEmpty) NohutEmpty('Listeniz boş', card: false, compact: true, icon: Icons.checklist,
          text: 'Kendi görevlerinizi ekleyin veya örnek listeyle başlayıp değiştirin.',
          action: TextButton(key: ValueKey('task-ideas-$kind'), onPressed: () => widget.edit((s) {
            for (final t in taskIdeas[kind]!) { addDailyTask(s, kind, t); }
          }), child: const Text('Örnek listeyi ekle'))),
        for (final (i, t) in tasks.indexed)
          InkWell(key: ValueKey('task-${t['id']}'), onTap: editing ? null : () => _tick(t, done[t['id']]),
            child: LedgerLine(label: '${t['text']}', rule: i < tasks.length - 1,
              leading: Icon(done.containsKey(t['id']) ? Icons.check_circle : Icons.radio_button_unchecked, size: 24,
                color: done.containsKey(t['id']) ? NohutBrand.success : Ledger.muted),
              trailing: editing
                ? IconButton(key: ValueKey('task-remove-${t['id']}'), tooltip: 'Listeden çıkar', icon: const Icon(Icons.delete_outline, size: 20),
                    onPressed: () async {
                      if (await askNotice(context, 'Görevi listeden çıkar', 'Görev: ${t['text']}\nEski günlerin kaydı durur.', confirm: 'Çıkar')) {
                        widget.edit((s) => removeDailyTask(s, t['id'] as int));
                      }
                    })
                : switch (done[t['id']]) { final d? => Row(mainAxisSize: MainAxisSize.min, children: [
                    StaffFace(d.staff, size: 26),
                    const SizedBox(width: 6),
                    Text(d.staff, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                    if (d.at case final at?) Text('  ${two(at.toUtc().add(const Duration(hours: 3)).hour)}:${two(at.toUtc().minute)}', style: Ledger.small),
                  ]), _ => null })),
      ])));
  }

  @override
  Widget build(BuildContext context) {
    final people = [for (final e in asMaps(widget.state['employees'])) if (e['active'] == true) '${e['name']}'];
    if (!people.contains(who)) who = null;
    final day = _day.split('-').reversed.join('.');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      NohutFilters(rows: [
        ('Gün', [
          LedgerStepper(size: 19, label: back == 0 ? 'Bugün · $day' : back == 1 ? 'Dün · $day' : day, prevTip: 'Önceki gün', nextTip: 'Sonraki gün',
            onPrev: () => setState(() => back++), onNext: () { if (back > 0) setState(() => back--); }),
          NohutChip(label: 'Listeyi Düzenle', icon: Icons.edit_outlined, selected: editing, onTap: () => setState(() => editing = !editing)),
        ]),
        ('Kim yaptı', [
          if (people.isEmpty) const Text('Önce Ekip’ten personel ekleyin.', style: Ledger.small),
          for (final p in people) NohutChip(key: ValueKey('task-who-$p'), label: p, selected: who == p, onTap: () => setState(() => who = p)),
        ]),
      ]),
      const SizedBox(height: 14),
      LayoutBuilder(builder: (context, box) => box.maxWidth < 900
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_sheet('open'), const SizedBox(height: 14), _sheet('close')])
        : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: _sheet('open')), const SizedBox(width: 14), Expanded(child: _sheet('close'))])),
    ]);
  }
}
