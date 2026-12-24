/// The pay of the home card also in euro or dirham (owner 2026-12-24): a
/// guide only, all records stay in Turkish lira. Rates come from Frankfurter
/// (central banks, free, no key); the request holds two currency codes and
/// nothing about the person or the sum.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'pos_api.dart' show money;

/// Turkish lira for one unit, and the day the rate is from.
typedef Rate = ({double lira, String date});

class CurrencyChoice extends ChangeNotifier {
  CurrencyChoice({http.Client Function()? client, FlutterSecureStorage? storage, DateTime Function()? now})
      : _client = client ?? http.Client.new, _storage = storage ?? const FlutterSecureStorage(), _now = now ?? DateTime.now;
  static const codes = ['TRY', 'EUR', 'MAD'];
  static const _key = 'app_currency', _fresh = Duration(minutes: 14);
  /// A rate far outside this is a broken answer, not a rate.
  static const _sane = {'EUR': (5.0, 2000.0), 'MAD': (0.5, 200.0)};

  final http.Client Function() _client;
  final FlutterSecureStorage _storage;
  final DateTime Function() _now;
  final rates = <String, Rate>{};
  String picked = 'TRY';
  bool busy = false, failed = false;
  DateTime? _at;
  Future<void>? _loaded;

  /// What is shown now: lira until the rate is here.
  String get shown => rates.containsKey(picked) ? picked : 'TRY';

  String text(int cents) {
    final r = rates[shown];
    if (r == null) return money(cents);
    return money((cents / r.lira).round()).replaceFirst('₺', shown == 'EUR' ? '€' : shown);
  }

  Future<void> load() => _loaded ??= () async {
    try {
      final j = jsonDecode(await _storage.read(key: _key) ?? '{}') as Map;
      if (codes.contains(j['picked'])) picked = '${j['picked']}';
      _at = DateTime.tryParse('${j['at']}');
      for (final c in _sane.keys) { if (j[c] is Map) _take(c, j[c] as Map); }
    } catch (_) {/* lira */}
    notifyListeners();
    await refresh();
  }();

  Future<void> pick(String code) async {
    picked = code;
    failed = false;
    notifyListeners();
    await refresh();
    await _save();
  }

  bool _take(String code, Map j) {
    final v = j['rate'];
    final (low, high) = _sane[code]!;
    if (v is! num || !(v > low && v < high)) return false;
    rates[code] = (lira: v.toDouble(), date: RegExp(r'^\d{4}-\d{2}-\d{2}').stringMatch('${j['date']}') ?? '');
    return true;
  }

  /// Every quarter of an hour while the home page is open (owner: "live").
  /// Only for somebody who looks at another currency; an old rate stays.
  Future<void> refresh() async {
    if (picked == 'TRY' || busy) return;
    if (_at != null && rates.length == _sane.length && _now().difference(_at!) < _fresh) return;
    busy = true;
    notifyListeners();
    final client = _client();
    try {
      final done = await Future.wait([for (final c in _sane.keys) () async {
        final r = await client.get(Uri.https('api.frankfurter.dev', '/v2/rate/${c.toLowerCase()}/try')).timeout(const Duration(seconds: 8));
        return r.statusCode == 200 && jsonDecode(r.body) is Map && _take(c, jsonDecode(r.body) as Map);
      }().catchError((_) => false)]);
      if (done.every((x) => x)) { _at = _now(); await _save(); }
      failed = !rates.containsKey(picked);
    } finally {
      client.close();
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _save() async {
    try {
      await _storage.write(key: _key, value: jsonEncode({'picked': picked, 'at': _at?.toIso8601String(),
        for (final e in rates.entries) e.key: {'rate': e.value.lira, 'date': e.value.date}}));
    } catch (_) {}
  }
}

final appCurrency = CurrencyChoice();
