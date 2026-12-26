/// The APK without internet (owner 2026-12-26: "work offline even just read",
/// "do action like arrive but after sync", "but do warning").
///
/// * [OfflineCopies]: the last answer of every read, on this phone only.
/// * [Outbox]: what the person wrote meanwhile. It is sent once, with the same
///   request id, as soon as the server answers again.
///
/// Orders, payments and approvals are never kept for later: they need the
/// kitchen and the till now.
library;

import 'dart:async' show TimeoutException;
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha1;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart' show getApplicationSupportDirectory;

typedef Json = Map<String, dynamic>;

const noInternet = 'İnternet yok. Bu işlem için bağlantı gerekli.';
const heldText = 'İnternet yok. Kaydınız bu telefonda bekliyor; internet gelince kendiliğinden gönderilir.';

/// Istanbul is UTC+3 all year.
String istanbulToday([DateTime? now]) =>
    (now ?? DateTime.now()).toUtc().add(const Duration(hours: 3)).toIso8601String().substring(0, 10);

/// Where the copies lie. Tests keep them in memory.
abstract interface class CopyStore {
  Future<(String, DateTime)?> get(String name);
  Future<void> put(String name, String text);
  /// Same text, newer time.
  Future<void> touch(String name);
  Future<void> clear();
}

/// The app's own folder: no other app can read it and it is not backed up.
class FileCopyStore implements CopyStore {
  FileCopyStore(this._folder);
  final Future<Directory> Function() _folder;
  late final Future<Directory> _dir = _folder();
  Future<File> _file(String name) async => File('${(await _dir).path}/$name');

  @override
  Future<(String, DateTime)?> get(String name) async {
    final f = await _file(name);
    return await f.exists() ? (await f.readAsString(), await f.lastModified()) : null;
  }

  @override
  Future<void> put(String name, String text) async {
    final f = await _file(name), part = File('${f.path}.part');
    await f.parent.create(recursive: true);
    // Never half a file when the phone is switched off meanwhile.
    await part.writeAsString(text, flush: true);
    await part.rename(f.path);
  }

  @override
  Future<void> touch(String name) async => (await _file(name)).setLastModified(DateTime.now());

  @override
  Future<void> clear() async {
    final d = await _dir;
    if (await d.exists()) await d.delete(recursive: true);
  }
}

class OfflineCopies {
  OfflineCopies(this._store, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  /// Android only: a browser has no safe place for it.
  static OfflineCopies? forPhone(String client) => kIsWeb || !Platform.isAndroid ? null
      : OfflineCopies(FileCopyStore(() async => Directory('${(await getApplicationSupportDirectory()).path}/offline/$client')));

  final CopyStore _store;
  final DateTime Function() _now;

  /// Older than this is not shown any more.
  static const life = Duration(days: 30);
  /// The home page is read every few seconds; the file is written less often.
  static const _writeEvery = Duration(minutes: 1);

  /// Reads that change nothing on the server.
  static const reads = {
    'nohut_staff_state', 'nohut_owner_overview', 'nohut_owner_overview_totals', 'nohut_owner_projection_view',
    'nohut_finance_month_view', 'nohut_notifications_list', 'nohut_owner_orders_view', 'nohut_payroll_week',
    'nohut_sales_analytics_view', 'nohut_platform_cards_view', 'nohut_team_performance_view', 'nohut_team_week_view',
    'nohut_staff_profile_view', 'nohut_workforce_own_week', 'nohut_work_writes', 'nohut_staff_money_view',
    'nohut_personal_performance_view', 'nohut_recipes_view', 'nohut_trendyol_live_view', 'nohut_heard_reviews_view',
    'nohut_staff_presence',
  };
  static bool keeps(String fn, Json args) => reads.contains(fn) && !(fn == 'nohut_staff_presence' && args['p_on'] != null);

  final _waiting = <String, String>{};
  final _last = <String, String>{};
  final _seen = <String, DateTime>{}, _written = <String, DateTime>{};
  int _generation = 0;

  String _name(String user, String fn, Json args) {
    final today = istanbulToday(_now());
    final parts = [for (final k in args.keys.toList()..sort())
      // The version of the rights and of the last answer say nothing about the
      // page; "until today" is the same page tomorrow.
      if (args[k] != null && k != 'p_permission_version' && k != 'p_rev') '$k=${k == 'p_to' && args[k] == today ? 'today' : args[k]}'];
    return '${sha1.convert(utf8.encode('$user|$fn|${parts.join('&')}'))}';
  }

  Future<void> save(String user, String fn, Json args, String body) async {
    final name = _name(user, fn, args), now = _now(), generation = _generation;
    _seen[name] = now;
    final digest = '${sha1.convert(utf8.encode(body))}', same = _last[name] == digest, at = _written[name];
    if (!same) _waiting[name] = body;
    _last[name] = digest;
    if (at != null && now.difference(at) < _writeEvery) return;
    _written[name] = now;
    await _write(name, generation);
  }

  Future<void> _write(String name, int generation) async {
    final text = _waiting[name];
    try {
      if (generation != _generation) return;
      text == null ? await _store.touch(name) : await _store.put(name, text);
      if (identical(_waiting[name], text)) _waiting.remove(name);
      // Signed out while it was being written.
      if (generation != _generation) await _store.clear();
    } catch (_) {/* a full phone: the older copy stays */}
  }

  /// The app goes to the background: nothing stays in memory only.
  Future<void> flush() async {
    for (final name in _waiting.keys.toList()) { await _write(name, _generation); }
  }

  Future<(Json, DateTime)?> read(String user, String fn, Json args) async {
    final name = _name(user, fn, args);
    try {
      final text = _waiting[name], file = text == null ? await _store.get(name) : null;
      final at = _seen[name] ?? file?.$2, raw = text ?? file?.$1;
      if (raw == null || at == null || _now().difference(at) > life) return null;
      return (Map<String, dynamic>.from(jsonDecode(raw) as Map), at);
    } catch (_) {
      return null;
    }
  }

  Future<void> clear() async {
    _generation++;
    for (final m in [_waiting, _last, _seen, _written]) { m.clear(); }
    try { await _store.clear(); } catch (_) {}
  }
}

/// One thing the person wrote.
class OutItem {
  OutItem({required this.id, required this.kind, required this.action, required this.payload, required this.at,
    this.state = waiting, this.tried = false, this.base, this.message, this.denied = 0});
  factory OutItem.fromJson(Json j) => OutItem(id: '${j['id']}', kind: '${j['kind']}', action: '${j['action']}',
      payload: Map<String, dynamic>.from(j['payload'] as Map), at: '${j['at']}', state: '${j['state']}', tried: j['tried'] == true,
      base: j['base'] as String?, message: j['message'] as String?, denied: j['denied'] is int ? j['denied'] as int : 0);
  Json toJson() => {'id': id, 'kind': kind, 'action': action, 'payload': payload, 'at': at, 'state': state, 'tried': tried,
    'base': ?base, 'message': ?message, if (denied > 0) 'denied': denied};

  /// On this phone only / the server has it, Nohut POS not yet / refused.
  static const waiting = 'waiting', sent = 'sent', failed = 'failed';
  static const command = 'command', claim = 'claim', presence = 'presence';

  /// The request id: the server takes the same one only once.
  final String id;
  final String kind;
  String action;
  Json payload;
  String at;
  String state;
  /// It may already have reached the server, so its content must not change.
  bool tried;
  /// The unsent record this one corrects.
  String? base;
  String? message;
  int denied;
}

class Outbox {
  final items = <OutItem>[];
  Iterable<OutItem> get waiting => items.where((x) => x.state == OutItem.waiting);
  /// Varım is only a switch, not a record to worry about.
  int get waitingCount => waiting.where((x) => x.kind != OutItem.presence).length;
  List<OutItem> get failed => [for (final x in items) if (x.state == OutItem.failed) x];

  static const _records = {'work_save', 'work_void', 'plan_save', 'plan_cancel'};

  /// Adds [item], or changes the unsent one it corrects: Giriş and Çıkış
  /// without internet go out as one Mesai, because Nohut POS takes a Mesai
  /// without an end only on the same day. Returns the item that carries it;
  /// null when both cancel out.
  OutItem? put(OutItem item) {
    if (item.kind == OutItem.presence) items.removeWhere((x) => x.kind == OutItem.presence);
    final id = item.payload['id'];
    if (item.kind == OutItem.command && _records.contains(item.action) && id != null) {
      for (final x in waiting.toList().reversed) {
        final made = x.payload['id'] == null && (x.action == 'work_save' && id == 'mw_${x.id}' ||
            x.action == 'plan_save' && '$id'.startsWith('vp_${x.id}_'));
        if (!made && (x.payload['id'] != id || !_records.contains(x.action))) continue;
        // Sent already, or one of several weeks: this one goes after it.
        if (x.tried || x.payload['repeatWeeks'] is int && x.payload['repeatWeeks'] != 0) {
          item.base = x.id;
          break;
        }
        final gone = item.action == 'work_void' || item.action == 'plan_cancel';
        if (made && gone) {
          items.remove(x);
          return null;
        }
        final base = x.payload['expectedUpdatedAt'];
        x
          ..action = item.action
          ..at = item.at
          ..payload = {
            for (final e in item.payload.entries) if (e.key != 'id' && e.key != 'expectedUpdatedAt') e.key: e.value,
            if (!made) ...{'id': id, 'expectedUpdatedAt': base},
          };
        return x;
      }
    }
    items.add(item);
    return item;
  }

  /// What the server does not list yet, in the shape of `nohut_work_writes`.
  List<Json> workWrites(Set<String> known, DateTime now) => [
    for (final x in items)
      if (x.kind == OutItem.command && x.action != 'pay_received' && !known.contains(x.id) &&
          (x.state != OutItem.failed || now.difference(DateTime.parse(x.at)).inDays < 3))
        {'requestId': x.id, 'issuedAt': x.at, 'payload': x.payload, 'message': x.message,
          'state': x.state == OutItem.failed ? 'rejected' : 'pending', if (x.state == OutItem.waiting) 'local': true},
  ];

  /// The same for `nohut_staff_money_view`.
  Json money(Json r) {
    List<Object?> list(String k) => r[k] is List ? r[k] as List : const [];
    bool has(String k, String field, String id) => list(k).any((x) => x is Map && x[field] == id);
    return {...r,
      'claims': [
        for (final x in items.reversed)
          if (x.kind == OutItem.claim && x.state != OutItem.failed && !has('claims', 'id', x.id))
            {'id': x.id, 'kind': x.payload['p_kind'], 'date': x.payload['p_day'], 'amountCents': x.payload['p_amount'],
              'what': x.payload['p_what'], 'place': x.payload['p_place'], 'state': 'open', 'createdAt': x.at, 'local': true},
        ...list('claims')],
      'received': [
        for (final x in items)
          if (x.action == 'pay_received' && x.state != OutItem.failed && !has('received', 'requestId', x.id))
            {...x.payload, 'requestId': x.id, 'state': 'pending', 'issuedAt': x.at, 'local': true},
        ...list('received')],
    };
  }
}

/// No connection was made at all, so nothing reached the server.
bool surelyNotSent(Object e) => e is SocketException &&
    RegExp('host lookup|refused|unreachable|Connection failed', caseSensitive: false).hasMatch(e.toString());

bool isTransport(Object e) => e is http.ClientException || e is IOException || e is TimeoutException;
