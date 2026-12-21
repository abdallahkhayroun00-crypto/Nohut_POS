import 'package:flutter/material.dart';

import 'package:file_selector/file_selector.dart';

import 'brand.dart';
import 'finance_sync_server.dart' show FinanceSyncServer;
import 'platform_statement.dart' show statementCsvRows;
import 'platform_statement_ui.dart' show decodeReportBytes;
import 'pos_logic.dart';
import 'workforce.dart';

/// Owner 2026-12-21: staff send their weekly hours as a chat message
/// ("10. hafta / Pazartesi 12:00 - 22:05 / Salı (11:05 - 16:00) …").
/// On the Windows POS the manager pastes that message for one employee and
/// the hours become manual Mesai rows, each with an audit entry naming the
/// manager import. Only hours are read: totals, wages and payments in the
/// message are ignored. Existing records are never overwritten.

/// Owner-linked employee ids from the Windows accounts (set at startup).
/// Cloud audit entries must name a real employee: the Windows POS opens as
/// the owner, so the owner's profile is the manager behind every import,
/// correction and void (Supabase refused byId null, 2026-12-21).
List<int> Function() windowsOwnerEmployeeIds = () => const [];

int windowsManagerId(Json state) =>
    FinanceSyncServer.owner(state, ownerIds: windowsOwnerEmployeeIds())['id'] as int;

const _weekdays = {
  'pazartesi': 0, 'pzt': 0, 'sali': 1, 'carsamba': 2, 'crs': 2,
  'persembe': 3, 'prs': 3, 'cuma': 4, 'cumartesi': 5, 'cmt': 5, 'pazar': 6,
};

String _fold(String text) {
  const map = {'ı': 'i', 'İ': 'i', 'ş': 's', 'Ş': 's', 'ğ': 'g', 'Ğ': 'g',
    'ü': 'u', 'Ü': 'u', 'ö': 'o', 'Ö': 'o', 'ç': 'c', 'Ç': 'c'};
  return text.split('').map((c) => map[c] ?? c.toLowerCase()).join();
}

/// One day line of a pasted message, before dates are resolved.
class WorkLine {
  const WorkLine(this.weekNo, this.weekday, this.start, this.end, this.raw,
      {this.date});
  /// The "N. hafta" heading above the line (null when there is none).
  final int? weekNo;
  final int weekday; // 0 = Pazartesi
  final String start, end, raw;
  /// Explicit calendar day (CSV rows); weekday/week are then informative.
  final String? date;
}

class ParsedWorkMessage {
  const ParsedWorkMessage(this.lines, this.firstWeekNo, this.suggestedMonday);
  final List<WorkLine> lines;
  final int? firstWeekNo;
  /// Monday of [firstWeekNo], when a heading carried a date range such as
  /// "10. hafta (14–20 Aralık)".
  final String? suggestedMonday;
}

const _months = {'ocak': 1, 'subat': 2, 'mart': 3, 'nisan': 4, 'mayis': 5,
  'haziran': 6, 'temmuz': 7, 'agustos': 8, 'eylul': 9, 'ekim': 10,
  'kasim': 11, 'aralik': 12};

ParsedWorkMessage parseWorkMessage(String text, {required String today}) {
  final lines = <WorkLine>[];
  int? week, first;
  String? suggested;
  final hm = r'([01]?\d|2[0-3])[:.]([0-5]\d)';
  for (final rawLine in text.replaceAll('\r', '').split('\n')) {
    // Drop chat prefixes like "[21/12/2026 16:18:44] ~Name:".
    final line = rawLine.replaceFirst(RegExp(r'^\s*\[[^\]]*\]\s*~?[^:]*:\s*'), '').trim();
    if (line.isEmpty) continue;
    final f = _fold(line);
    final heading = RegExp(r'^(\d{1,2})\s*\.?\s*hafta').firstMatch(f);
    if (heading != null) {
      week = int.parse(heading[1]!);
      first ??= week;
      final range = RegExp(r'\((\d{1,2})\s*[-–]\s*\d{1,2}\s+([a-z]+)').firstMatch(f);
      final month = range == null ? null : _months[range[2]];
      if (range != null && month != null && suggested == null) {
        var year = int.parse(today.substring(0, 4));
        final candidate = DateTime.utc(year, month, int.parse(range[1]!));
        if (candidate.isAfter(DateTime.parse(today).add(const Duration(days: 7)))) year--;
        final monday = DateTime.utc(year, month, int.parse(range[1]!));
        if (monday.weekday == DateTime.monday) {
          suggested = monday.subtract(Duration(days: 7 * (week - first)))
              .toIso8601String().substring(0, 10);
        }
      }
      continue;
    }
    final day = RegExp(r'^([a-z]+)').firstMatch(f);
    final weekday = day == null ? null : _weekdays[day[1]];
    if (weekday == null) continue;
    final times = RegExp('$hm\\s*\\)?\\s*(?:\\([^)]*\\)\\s*)?[-–—]\\s*\\(?\\s*$hm').firstMatch(line);
    if (times == null) continue; // "Cuma -": no work that day
    String two(String v) => v.padLeft(2, '0');
    lines.add(WorkLine(week, weekday, '${two(times[1]!)}:${times[2]}',
        '${two(times[3]!)}:${times[4]}', rawLine.trim()));
  }
  return ParsedWorkMessage(lines, first, suggested);
}

/// What applying one line would do.
enum WorkImportAction { add, close, same, conflict, shifted, future, duplicate }

class WorkImportRow {
  WorkImportRow(this.line, this.date, this.start, this.end, this.action,
      [this.existing]);
  final WorkLine line;
  final String date;
  final DateTime start, end;
  WorkImportAction action;
  final Json? existing;
  int get minutes => end.difference(start).inMinutes;
}

/// Resolves dates from the Monday of the message's first week and compares
/// every line with the employee's existing (not voided) Mesai.
List<WorkImportRow> planWorkImport(Json state, int employeeId,
    ParsedWorkMessage message, String firstMonday, {DateTime? now}) {
  final clock = (now ?? DateTime.now()).toUtc();
  final mine = asMaps(state['shifts']).where((s) =>
      s['employeeId'] == employeeId && s['voided'] != true).toList();
  final rows = <WorkImportRow>[];
  final seen = <String>{};
  (String, DateTime, DateTime) resolve(WorkLine l) {
    final offset = (l.weekNo ?? message.firstWeekNo ?? 0) - (message.firstWeekNo ?? 0);
    final date = l.date ?? addDays(firstMonday, offset * 7 + l.weekday);
    return (date, instantOf(date, l.start),
        instantOf(l.end.compareTo(l.start) <= 0 ? addDays(date, 1) : date, l.end));
  }
  // An open record that the message closes ends where the message says.
  final resolved = message.lines.map(resolve).toList();
  DateTime openEnd(DateTime start) =>
      resolved.where((r) => r.$2 == start).map((r) => r.$3).firstOrNull ?? clock;
  for (var i = 0; i < message.lines.length; i++) {
    final l = message.lines[i];
    final (date, a, b) = resolved[i];
    WorkImportAction action;
    Json? existing;
    if (!seen.add('$date ${l.start}')) {
      action = WorkImportAction.duplicate;
    } else if (b.isAfter(clock.add(const Duration(minutes: 5)))) {
      action = WorkImportAction.future;
    } else {
      action = WorkImportAction.add;
      for (final s in mine) {
        final c = DateTime.parse('${s['start']}');
        final d = s['end'] == null ? null : DateTime.parse('${s['end']}');
        if (c == a && d == b) { action = WorkImportAction.same; existing = s; break; }
        if (d == null && c == a) { action = WorkImportAction.close; existing = s; break; }
        if (a.isBefore(d ?? openEnd(c)) && c.isBefore(b)) {
          action = WorkImportAction.conflict; existing = s; break;
        }
      }
    }
    // Same times already recorded one day earlier/later: almost always the
    // same shift entered on the wrong day. Never add it twice.
    if (action == WorkImportAction.add) {
      for (final s in mine) {
        final c = DateTime.parse('${s['start']}');
        final d = s['end'] == null ? null : DateTime.parse('${s['end']}');
        final gap = c.difference(a).inMinutes.abs();
        if (d != null && gap == 24 * 60 && d.difference(c) == b.difference(a)) {
          action = WorkImportAction.shifted; existing = s; break;
        }
      }
    }
    rows.add(WorkImportRow(l, date, a, b, action, existing));
  }
  // Two pasted lines may overlap each other.
  for (final r in rows.where((r) => r.action == WorkImportAction.add)) {
    if (rows.any((o) => !identical(o, r) && o.action == WorkImportAction.add &&
        o.start.isBefore(r.end) && r.start.isBefore(o.end))) {
      r.action = WorkImportAction.conflict;
    }
  }
  return rows;
}

/// Adds the [WorkImportAction.add] rows and closes the open ones. Conflicts,
/// duplicates, future and identical lines are left untouched. Returns how
/// many records changed.
int applyWorkImport(Json state, int employeeId, List<WorkImportRow> rows,
    {required String by, int? byId, DateTime? now}) {
  final clock = (now ?? DateTime.now()).toUtc();
  final stamp = clock.toIso8601String();
  final actor = byId ?? windowsManagerId(state);
  final emp = asMaps(state['employees']).firstWhere((e) => e['id'] == employeeId,
      orElse: () => throw const FormatException('Personel bulunamadı'));
  final shifts = (state['shifts'] ??= <dynamic>[]) as List;
  const reason = 'Yönetici ekledi (personel mesajından aktarım)';
  var changed = 0, n = 0;
  for (final r in rows) {
    if (r.action == WorkImportAction.add) {
      final overlap = asMaps(shifts).any((x) => x['employeeId'] == employeeId &&
          x['voided'] != true && () {
            final c = DateTime.parse('${x['start']}');
            final d = x['end'] == null ? clock : DateTime.parse('${x['end']}');
            return r.start.isBefore(d) && c.isBefore(r.end);
          }());
      if (overlap) throw const FormatException('Kayıtlar değişti. Mesajı yeniden okuyun.');
      final after = {'start': r.start.toIso8601String(), 'end': r.end.toIso8601String(),
        'breakMinutes': 0};
      shifts.add({
        'id': 'mw_imp_${clock.microsecondsSinceEpoch}_${n++}',
        'employeeId': employeeId, 'employeeName': emp['name'],
        ...after, 'note': 'Yönetici aktarımı', 'source': 'manual',
        'createdAt': stamp, 'updatedAt': stamp,
        // A new record is not a change of hours: like a staff entry it
        // starts with no corrections; the note names the import.
        'corrections': <dynamic>[],
      });
      changed++;
    } else if (r.action == WorkImportAction.close) {
      final s = shifts.cast<Map>().firstWhere((x) => x['id'] == r.existing!['id'],
          orElse: () => throw const FormatException('Kayıtlar değişti. Mesajı yeniden okuyun.'));
      if (s['end'] != null || s['voided'] == true) {
        throw const FormatException('Kayıtlar değişti. Mesajı yeniden okuyun.');
      }
      final before = {'start': s['start'], 'end': null, if (s['breakMinutes'] is int) 'breakMinutes': s['breakMinutes']};
      s['end'] = r.end.toIso8601String();
      if (s.containsKey('updatedAt')) s['updatedAt'] = bumpVersion(s['updatedAt'], clock);
      ((s['corrections'] ??= <dynamic>[]) as List).add({'at': stamp, 'byId': actor,
        'by': by, 'before': before,
        'after': {'start': s['start'], 'end': s['end'], if (s['breakMinutes'] is int) 'breakMinutes': s['breakMinutes']},
        'reason': reason});
      changed++;
    }
  }
  return changed;
}

/// Mesai CSV (one row per worked interval):
///   Personel,Tarih,Başlangıç,Bitiş
///   Demo Personel,2026-12-14,12:00,22:05
/// Tarih may also be dd.mm.yyyy. Rows of other employees are skipped, so one
/// file can hold the whole team. Returns null when [text] is not such a CSV.
({ParsedWorkMessage message, int otherRows})? parseWorkCsv(String text,
    {required String employeeName}) {
  final records = statementCsvRows(text.replaceFirst('\uFEFF', ''));
  if (records.length < 2) return null;
  final head = records.first.map((h) => _fold(h).replaceAll(RegExp(r'[^a-z]'), '')).toList();
  final dateCol = head.indexOf('tarih'), startCol = head.indexOf('baslangic'),
      endCol = head.indexOf('bitis'), nameCol = head.indexOf('personel');
  if (dateCol < 0 || startCol < 0 || endCol < 0) return null;
  final hm = RegExp(r'^([01]?\d|2[0-3])[:.]([0-5]\d)$');
  String two(String v) => v.padLeft(2, '0');
  final lines = <WorkLine>[];
  var others = 0;
  for (var i = 1; i < records.length; i++) {
    final row = records[i];
    if (row.every((c) => c.trim().isEmpty)) continue;
    String cell(int c) => c < row.length ? row[c].trim() : '';
    if (nameCol >= 0 && _fold(cell(nameCol)) != _fold(employeeName.trim())) {
      others++;
      continue;
    }
    final raw = cell(dateCol);
    final tr = RegExp(r'^(\d{1,2})[./](\d{1,2})[./](\d{4})$').firstMatch(raw);
    final date = tr == null ? raw : '${tr[3]}-${two(tr[2]!)}-${two(tr[1]!)}';
    final a = hm.firstMatch(cell(startCol)), b = hm.firstMatch(cell(endCol));
    if (!isCalendarDay(date) || a == null || b == null) {
      throw FormatException('Satır ${i + 1}: tarih/saat okunamadı.');
    }
    lines.add(WorkLine(null, DateTime.parse(date).weekday - 1,
        '${two(a[1]!)}:${a[2]}', '${two(b[1]!)}:${b[2]}', row.join(','), date: date));
  }
  return (message: ParsedWorkMessage(lines, null, null), otherRows: others);
}

String _hm(int minutes) => '${minutes ~/ 60} sa ${minutes % 60} dk';

const _dayNames = ['Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi', 'Pazar'];

class WorkImportDialog extends StatefulWidget {
  const WorkImportDialog({super.key, required this.state, required this.employee,
      required this.edit, this.now});
  final Json state;
  final Json employee;
  final bool Function(void Function(Json) change) edit;
  final DateTime? now;
  @override
  State<WorkImportDialog> createState() => _WorkImportDialogState();
}

class _WorkImportDialogState extends State<WorkImportDialog> {
  final text = TextEditingController(), monday = TextEditingController();
  ParsedWorkMessage? parsed;
  List<WorkImportRow>? plan;
  String? error;

  DateTime get _now => (widget.now ?? DateTime.now()).toUtc();
  String get _today => dayOf(istanbulNow(_now));

  @override
  void dispose() {
    text.dispose();
    monday.dispose();
    super.dispose();
  }

  int otherRows = 0;

  Future<void> pickCsv() async {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'CSV', extensions: ['csv', 'txt'])]);
    if (file == null) return;
    if (await file.length() > 2000000) {
      setState(() => error = 'Dosya çok büyük.');
      return;
    }
    text.text = decodeReportBytes(await file.readAsBytes());
    read();
  }

  void read() {
    setState(() { error = null; plan = null; otherRows = 0; });
    ({ParsedWorkMessage message, int otherRows})? csv;
    try {
      csv = parseWorkCsv(text.text, employeeName: '${widget.employee['name']}');
    } on FormatException catch (e) {
      setState(() => error = e.message);
      return;
    }
    if (csv != null) {
      if (csv.message.lines.isEmpty) {
        setState(() => error = 'Dosyada ${widget.employee['name']} için satır yok.');
        return;
      }
      setState(() { otherRows = csv!.otherRows; parsed = csv.message;
        plan = planWorkImport(widget.state, widget.employee['id'] as int,
            csv.message, '2000-01-03', now: _now); });
      return;
    }
    final p = parseWorkMessage(text.text, today: _today);
    if (p.lines.isEmpty) {
      setState(() => error = 'Mesajda "Pazartesi 12:00 - 20:00" gibi bir satır bulunamadı.');
      return;
    }
    if (monday.text.trim().isEmpty && p.suggestedMonday != null) {
      monday.text = p.suggestedMonday!;
    }
    final m = monday.text.trim();
    if (!isCalendarDay(m) || DateTime.parse(m).weekday != DateTime.monday) {
      setState(() { parsed = p; error = p.firstWeekNo == null
        ? 'Bu haftanın Pazartesi tarihini girin (YYYY-AA-GG).'
        : '${p.firstWeekNo}. haftanın Pazartesi tarihini girin (YYYY-AA-GG).'; });
      return;
    }
    setState(() { parsed = p; plan = planWorkImport(widget.state,
        widget.employee['id'] as int, p, m, now: _now); });
  }

  @override
  Widget build(BuildContext context) {
    final rows = plan ?? const <WorkImportRow>[];
    final adds = rows.where((r) => r.action == WorkImportAction.add ||
        r.action == WorkImportAction.close).toList();
    final weeks = <String, int>{};
    for (final r in rows.where((r) => r.action != WorkImportAction.duplicate &&
        r.action != WorkImportAction.future)) {
      final w = weekStartOf(r.date);
      weeks[w] = (weeks[w] ?? 0) + r.minutes;
    }
    String label(WorkImportRow r) => switch (r.action) {
      WorkImportAction.add => 'Eklenecek',
      WorkImportAction.close => 'Açık kayıt kapatılacak',
      WorkImportAction.same => 'Zaten kayıtlı',
      WorkImportAction.conflict => 'Çakışıyor: ${hmOf(DateTime.parse('${r.existing?['start'] ?? r.start.toIso8601String()}'))}'
          '${r.existing?['end'] == null ? '' : '–${hmOf(DateTime.parse('${r.existing!['end']}'))}'} · eklenmez',
      WorkImportAction.shifted => 'Aynı saat ${istanbulDayOfInstant(DateTime.parse('${r.existing!['start']}'))} gününde kayıtlı · eklenmez (gün yanlışsa Mesai Kayıtları\'ndan düzeltin)',
      WorkImportAction.future => 'Gelecek saat · eklenmez',
      WorkImportAction.duplicate => 'Mesajda iki kez · eklenmez',
    };
    return AlertDialog(
      title: Text('${widget.employee['name']} · Mesai Aktar'),
      content: SizedBox(width: 560, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Personelin haftalık saat mesajını yapıştırın. Yalnız saatler okunur; toplam, ücret ve avans satırları dikkate alınmaz. Mevcut kayıtlar değiştirilmez, çakışanlar eklenmez.',
            style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
          const SizedBox(height: 8),
          TextField(key: const ValueKey('work-import-text'), controller: text,
            minLines: 5, maxLines: 10,
            decoration: const InputDecoration(border: OutlineInputBorder(),
              hintText: '10. hafta\nPazartesi 12:00 - 22:05\nSalı (11:05 - 16:00)\n…')),
          const SizedBox(height: 8),
          OutlinedButton.icon(key: const ValueKey('work-import-csv'), onPressed: pickCsv,
            icon: const Icon(Icons.folder_open_outlined),
            label: const Text('veya Mesai CSV Dosyası Seç (Personel, Tarih, Başlangıç, Bitiş)')),
          const SizedBox(height: 8),
          if (parsed == null || parsed!.lines.every((l) => l.date == null))
          TextField(key: const ValueKey('work-import-monday'), controller: monday,
            decoration: InputDecoration(border: const OutlineInputBorder(),
              labelText: parsed?.firstWeekNo == null ? 'Haftanın Pazartesi tarihi'
                : '${parsed!.firstWeekNo}. haftanın Pazartesi tarihi',
              hintText: 'YYYY-AA-GG')),
          const SizedBox(height: 8),
          OutlinedButton.icon(key: const ValueKey('work-import-read'), onPressed: read,
            icon: const Icon(Icons.content_paste_go_outlined), label: const Text('Mesajı Oku')),
          if (otherRows > 0) Text('$otherRows satır başka personele ait; onları kendi satırlarından aktarın.',
            style: const TextStyle(fontSize: 12, color: NohutBrand.muted)),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 8),
            child: Text(error!, key: const ValueKey('work-import-error'),
              style: const TextStyle(color: Color(0xffB3261E)))),
          for (final w in weeks.keys)
            Padding(padding: const EdgeInsets.only(top: 8),
              child: Text('Hafta $w – ${addDays(w, 6)}: toplam ${_hm(weeks[w]!)}',
                style: const TextStyle(fontWeight: FontWeight.w800))),
          for (final r in rows)
            ListTile(dense: true, contentPadding: EdgeInsets.zero,
              key: ValueKey('work-import-row-${r.date}-${r.line.start}'),
              leading: Icon(switch (r.action) {
                WorkImportAction.add || WorkImportAction.close => Icons.add_circle_outline,
                WorkImportAction.same => Icons.check_circle_outline,
                _ => Icons.block,
              }, color: r.action == WorkImportAction.add || r.action == WorkImportAction.close
                  ? NohutBrand.green : r.action == WorkImportAction.same
                  ? NohutBrand.muted : const Color(0xffB3261E)),
              title: Text('${_dayNames[r.line.weekday]} ${r.date} · ${r.line.start}–${r.line.end} (${_hm(r.minutes)})'),
              subtitle: Text(label(r))),
        ],
      ))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('work-import-apply'),
          onPressed: adds.isEmpty ? null : () {
            final ok = widget.edit((s) => applyWorkImport(s,
                widget.employee['id'] as int, plan!, by: 'Yönetici (Windows POS)', now: _now));
            if (ok && mounted) {
              Navigator.pop(context);
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(
                '${adds.length} mesai kaydı ${widget.employee['name']} için eklendi.')));
            }
          }, child: Text(adds.isEmpty ? 'Eklenecek kayıt yok' : '${adds.length} Kaydı Ekle')),
      ],
    );
  }
}

/// Manager correction on the Windows POS (owner 2026-12-21: staff enter
/// their own Mesai without approval; the Yönetici on the POS can change it).
/// Every change keeps the before/after in `corrections` with the reason.
void managerCorrectWork(Json state, {required String shiftId,
    required String expectedUpdatedAt, required String date,
    required String start, required String end, required String reason,
    required String by, int? byId, DateTime? now}) {
  final clock = (now ?? DateTime.now()).toUtc();
  final why = reason.trim();
  if (why.isEmpty || why.length > 200) throw const FormatException('Düzeltme nedeni gerekli');
  final actor = byId ?? windowsManagerId(state);
  final hm = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
  if (!isCalendarDay(date) || !hm.hasMatch(start) || !hm.hasMatch(end)) {
    throw const FormatException('Tarih ve saat gerekli (SS:DD)');
  }
  final shifts = (state['shifts'] ??= <dynamic>[]) as List;
  final r = shifts.cast<Map>().where((x) => x['id'] == shiftId).firstOrNull;
  if (r == null || r['voided'] == true) throw const FormatException('Mesai kaydı bulunamadı');
  if ('${r['updatedAt']}' != expectedUpdatedAt) {
    throw const FormatException('Kayıt değişti. Yeniden açın.');
  }
  final a = instantOf(date, start);
  final b = instantOf(end.compareTo(start) <= 0 ? addDays(date, 1) : date, end);
  if (b.isAfter(clock.add(const Duration(minutes: 5)))) {
    throw const FormatException('Gelecek saat için mesai girilemez');
  }
  final overlap = asMaps(shifts).any((x) => x['employeeId'] == r['employeeId'] &&
      x['voided'] != true && x['id'] != shiftId && () {
        final c = DateTime.parse('${x['start']}');
        final d = x['end'] == null ? clock : DateTime.parse('${x['end']}');
        return a.isBefore(d) && c.isBefore(b);
      }());
  if (overlap) throw const FormatException('Bu saatlerde başka mesai kaydı var');
  final brk = r['breakMinutes'];
  if (brk is int && b.difference(a).inMinutes <= brk) {
    throw const FormatException('Çalışma süresi moladan uzun olmalı');
  }
  final before = {'start': r['start'], 'end': r['end'], if (brk is int) 'breakMinutes': brk};
  r['start'] = a.toIso8601String();
  r['end'] = b.toIso8601String();
  r['updatedAt'] = bumpVersion(r['updatedAt'], clock);
  ((r['corrections'] ??= <dynamic>[]) as List).add({'at': clock.toIso8601String(),
    'byId': actor, 'by': by, 'before': before,
    'after': {'start': r['start'], 'end': r['end'], if (brk is int) 'breakMinutes': brk},
    'reason': 'Yönetici düzeltmesi: $why'});
}

void managerVoidWork(Json state, {required String shiftId,
    required String expectedUpdatedAt, required String reason,
    required String by, int? byId, DateTime? now}) {
  final clock = (now ?? DateTime.now()).toUtc();
  final why = reason.trim();
  if (why.isEmpty || why.length > 200) throw const FormatException('İptal nedeni gerekli');
  final actor = byId ?? windowsManagerId(state);
  final r = ((state['shifts'] ?? const []) as List).cast<Map>()
      .where((x) => x['id'] == shiftId).firstOrNull;
  if (r == null || r['voided'] == true) throw const FormatException('Mesai kaydı bulunamadı');
  if ('${r['updatedAt']}' != expectedUpdatedAt) {
    throw const FormatException('Kayıt değişti. Yeniden açın.');
  }
  final before = {'start': r['start'], 'end': r['end'], if (r['breakMinutes'] is int) 'breakMinutes': r['breakMinutes']};
  r..['voided'] = true..['voidedAt'] = clock.toIso8601String()
    ..['voidReason'] = why..['updatedAt'] = bumpVersion(r['updatedAt'], clock);
  ((r['corrections'] ??= <dynamic>[]) as List).add({'at': clock.toIso8601String(),
    'byId': actor, 'by': by, 'before': before, 'after': before,
    // The cloud requires the last entry of a void to be 'İptal: <reason>'.
    'reason': 'İptal: $why'});
}

/// The employee's Mesai records (last 120 days), newest first, with
/// manager edit and void.
class WorkRecordsDialog extends StatefulWidget {
  const WorkRecordsDialog({super.key, required this.read, required this.employee,
      required this.edit, this.now});
  final Json Function() read;
  final Json employee;
  final bool Function(void Function(Json) change) edit;
  final DateTime? now;
  @override
  State<WorkRecordsDialog> createState() => _WorkRecordsDialogState();
}

class _WorkRecordsDialogState extends State<WorkRecordsDialog> {
  String? error;

  Future<void> change(Json r, {required bool cancel}) async {
    final date = TextEditingController(text: istanbulDayOfInstant(DateTime.parse('${r['start']}')));
    final start = TextEditingController(text: hmOf(DateTime.parse('${r['start']}')));
    final end = TextEditingController(text: r['end'] == null ? '' : hmOf(DateTime.parse('${r['end']}')));
    final reason = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(cancel ? 'Mesai Kaydını İptal Et' : 'Mesai Kaydını Düzelt'),
      content: SizedBox(width: 360, child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (!cancel) ...[
          TextField(key: const ValueKey('work-edit-date'), controller: date,
            decoration: const InputDecoration(labelText: 'Tarih (YYYY-AA-GG)')),
          TextField(key: const ValueKey('work-edit-start'), controller: start,
            decoration: const InputDecoration(labelText: 'Başlangıç (SS:DD)')),
          TextField(key: const ValueKey('work-edit-end'), controller: end,
            decoration: const InputDecoration(labelText: 'Bitiş (SS:DD)')),
        ],
        TextField(key: const ValueKey('work-edit-reason'), controller: reason,
          decoration: const InputDecoration(labelText: 'Neden (zorunlu)')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('work-edit-save'),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(cancel ? 'İptal Et' : 'Kaydet')),
      ],
    ));
    if (ok != true) return;
    String? failure;
    final saved = widget.edit((s) {
      try {
        if (cancel) {
          managerVoidWork(s, shiftId: '${r['id']}', expectedUpdatedAt: '${r['updatedAt']}',
              reason: reason.text, by: 'Yönetici (Windows POS)', now: widget.now);
        } else {
          managerCorrectWork(s, shiftId: '${r['id']}', expectedUpdatedAt: '${r['updatedAt']}',
              date: date.text.trim(), start: start.text.trim(), end: end.text.trim(),
              reason: reason.text, by: 'Yönetici (Windows POS)', now: widget.now);
        }
      } on FormatException catch (e) {
        failure = e.message;
        rethrow;
      }
    });
    if (mounted) setState(() => error = saved ? null : failure ?? 'Kaydedilemedi.');
  }

  @override
  Widget build(BuildContext context) {
    final clock = (widget.now ?? DateTime.now()).toUtc();
    final from = clock.subtract(const Duration(days: 120));
    final rows = asMaps(widget.read()['shifts']).where((r) =>
        r['employeeId'] == widget.employee['id'] && r['voided'] != true &&
        DateTime.tryParse('${r['start']}')?.isAfter(from) == true).toList()
      ..sort((a, b) => '${b['start']}'.compareTo('${a['start']}'));
    return AlertDialog(
      title: Text('${widget.employee['name']} · Mesai Kayıtları'),
      content: SizedBox(width: 560, height: 520, child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Personel kendi mesaisini onaysız girer. Yönetici burada düzeltir veya iptal eder; önceki değer ve neden kayıtta saklanır.',
            style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
          if (error != null) Text(error!, key: const ValueKey('work-records-error'),
            style: const TextStyle(color: Color(0xffB3261E))),
          const SizedBox(height: 8),
          Expanded(child: rows.isEmpty ? const Center(child: Text('Çalışma kaydı yok'))
            : ListView(children: [
              for (final r in rows) ListTile(
                key: ValueKey('work-record-${r['id']}'),
                dense: true,
                title: Text('${istanbulDayOfInstant(DateTime.parse('${r['start']}'))} · '
                  '${hmOf(DateTime.parse('${r['start']}'))}–'
                  '${r['end'] == null ? 'açık' : hmOf(DateTime.parse('${r['end']}'))}'),
                subtitle: Text([
                  if (r['end'] != null) _hm(workMinutes(r)),
                  if (asMaps(r['corrections']).isNotEmpty) '${asMaps(r['corrections']).length} düzeltme',
                ].join(' · ')),
                trailing: Wrap(spacing: 4, children: [
                  IconButton(key: ValueKey('work-record-edit-${r['id']}'), tooltip: 'Düzelt',
                    icon: const Icon(Icons.edit_outlined), onPressed: () => change(r, cancel: false)),
                  IconButton(key: ValueKey('work-record-void-${r['id']}'), tooltip: 'İptal et',
                    icon: const Icon(Icons.delete_outline, color: Color(0xffB3261E)),
                    onPressed: () => change(r, cancel: true)),
                ]),
              ),
            ])),
        ])),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Kapat'))],
    );
  }
}

/// One Mesai CSV for the whole team: rows go to the employee named in the
/// Personel column. Unknown names are listed and never added.
class TeamWorkImportDialog extends StatefulWidget {
  const TeamWorkImportDialog({super.key, required this.state, required this.edit,
      this.pickFile, this.now});
  final Json state;
  final bool Function(void Function(Json) change) edit;
  /// Test seam: returns the CSV text, or null when cancelled.
  final Future<String?> Function()? pickFile;
  final DateTime? now;
  @override
  State<TeamWorkImportDialog> createState() => _TeamWorkImportDialogState();
}

class _TeamWorkImportDialogState extends State<TeamWorkImportDialog> {
  Map<Json, List<WorkImportRow>>? plans;
  List<String> unknown = const [];
  String? error;

  DateTime get _now => (widget.now ?? DateTime.now()).toUtc();

  Future<void> pick() async {
    setState(() { error = null; plans = null; unknown = const []; });
    String? text;
    if (widget.pickFile != null) {
      text = await widget.pickFile!();
    } else {
      final file = await openFile(acceptedTypeGroups: const [
        XTypeGroup(label: 'CSV', extensions: ['csv', 'txt'])]);
      if (file == null) return;
      if (await file.length() > 2000000) {
        setState(() => error = 'Dosya çok büyük.');
        return;
      }
      text = decodeReportBytes(await file.readAsBytes());
    }
    if (text == null) return;
    try {
      final people = asMaps(widget.state['employees']);
      final found = <Json, List<WorkImportRow>>{};
      for (final e in people) {
        final r = parseWorkCsv(text, employeeName: '${e['name']}');
        if (r == null) {
          setState(() => error = 'Dosya Mesai CSV değil (Personel, Tarih, Başlangıç, Bitiş).');
          return;
        }
        if (r.message.lines.isNotEmpty) {
          found[e] = planWorkImport(widget.state, e['id'] as int, r.message, '2000-01-03', now: _now);
        }
      }
      final records = statementCsvRows(text.replaceFirst('\uFEFF', ''));
      final nameCol = records.first.map((h) => _fold(h).replaceAll(RegExp(r'[^a-z]'), '')).toList().indexOf('personel');
      final known = people.map((e) => _fold('${e['name']}'.trim())).toSet();
      final missing = <String>{
        for (final row in records.skip(1))
          if (nameCol >= 0 && nameCol < row.length && row[nameCol].trim().isNotEmpty &&
              !known.contains(_fold(row[nameCol].trim()))) row[nameCol].trim(),
      };
      if (nameCol < 0) {
        setState(() => error = 'Dosyada "Personel" sütunu yok. Tek kişi için personelin yanındaki Mesai Aktar\'ı kullanın.');
        return;
      }
      setState(() { plans = found; unknown = missing.toList()..sort(); });
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = plans ?? const <Json, List<WorkImportRow>>{};
    bool adds(WorkImportRow r) => r.action == WorkImportAction.add || r.action == WorkImportAction.close;
    final total = p.values.expand((rows) => rows).where(adds).length;
    return AlertDialog(
      title: const Text('Ekip Mesai Aktar (CSV)'),
      content: SizedBox(width: 600, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Tek dosyada birden fazla personel olabilir: her satır "Personel" sütunundaki kişiye eklenir. Mevcut kayıtlar değiştirilmez; çakışan, aynı saatte başka güne kayıtlı veya gelecek saatler eklenmez.',
            style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
          const SizedBox(height: 8),
          OutlinedButton.icon(key: const ValueKey('team-work-pick'), onPressed: pick,
            icon: const Icon(Icons.folder_open_outlined), label: const Text('Mesai CSV Dosyası Seç')),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 8),
            child: Text(error!, key: const ValueKey('team-work-error'),
              style: const TextStyle(color: Color(0xffB3261E)))),
          if (unknown.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8),
            child: Text('POS\'ta bulunamayan isim: ${unknown.join(', ')} · bu satırlar eklenmez.',
              key: const ValueKey('team-work-unknown'),
              style: const TextStyle(color: Color(0xffB3261E)))),
          for (final e in p.keys) ...[
            const SizedBox(height: 10),
            Text('${e['name']} · ${p[e]!.where(adds).length} eklenecek · '
              '${p[e]!.where((r) => !adds(r)).length} atlanacak',
              key: ValueKey('team-work-person-${e['id']}'),
              style: const TextStyle(fontWeight: FontWeight.w800)),
            for (final r in p[e]!) Text(
              '${_dayNames[r.line.weekday]} ${r.date} · ${r.line.start}–${r.line.end} (${_hm(r.minutes)}) · ${switch (r.action) {
                WorkImportAction.add => 'Eklenecek',
                WorkImportAction.close => 'Açık kayıt kapatılacak',
                WorkImportAction.same => 'Zaten kayıtlı',
                WorkImportAction.conflict => 'Çakışıyor · eklenmez',
                WorkImportAction.shifted => 'Aynı saat başka gün kayıtlı · eklenmez',
                WorkImportAction.future => 'Gelecek saat · eklenmez',
                WorkImportAction.duplicate => 'Dosyada iki kez · eklenmez',
              }}',
              style: TextStyle(fontSize: 12, color: adds(r) ? NohutBrand.green : NohutBrand.muted)),
          ],
        ],
      ))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('team-work-apply'),
          onPressed: total == 0 ? null : () {
            final ok = widget.edit((s) {
              for (final e in p.keys) {
                applyWorkImport(s, e['id'] as int, p[e]!, by: 'Yönetici (Windows POS)', now: _now);
              }
            });
            if (ok && mounted) {
              Navigator.pop(context);
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
                content: Text('$total mesai kaydı eklendi.')));
            }
          }, child: Text(total == 0 ? 'Eklenecek kayıt yok' : '$total Kaydı Ekle')),
      ],
    );
  }
}
