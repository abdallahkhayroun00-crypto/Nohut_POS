/// Hızlı Giriş / Çıkış + Varım (owner 2026-12-21), first thing on Ana Sayfa.
/// Giriş writes the person's own Mesai with the tapped time and turns Varım
/// on; Çıkış ends both. Nohut POS saves it, also when it is opened later. Personel get notifications only while Varım is on;
/// Yönetici / Müdür always.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'cloud_link.dart' show CloudLink;
import 'pos_api.dart';
import 'style.dart';
import 'web_push.dart' as push;
import 'work_page.dart' show WorkFormat;

class DutyCard extends StatefulWidget {
  const DutyCard({super.key, required this.api, this.onChanged,
    this.pushState = push.webPushState, this.pushAsk = push.webPushAsk, this.pushSubscribe = push.webPushSubscribe});
  final NohutApi api;
  /// Mesai changed on Nohut POS: reload the hours around this card.
  final VoidCallback? onChanged;
  final String Function() pushState;
  final Future<String> Function() pushAsk;
  final Future<String> Function(String key) pushSubscribe;

  @override
  State<DutyCard> createState() => _DutyCardState();
}

class _DutyCardState extends State<DutyCard> {
  /// The running Mesai (also one that still waits for Nohut POS).
  Json? row;
  /// The newest Mesai write still waiting, or refused, in this week.
  Json? waiting, failed;
  bool loaded = false, busy = false, pushBusy = false;
  String? note;
  late String pushState = widget.pushState();
  Timer? _tick;
  /// After a tap: look every 3 s until Nohut POS has answered (30 s).
  int _fast = 0;
  Timer? _follow;

  CloudLink get cloud => widget.api.cloud!;
  bool get _hasShift => widget.api.sessionEmployeeId != null;

  @override
  void initState() {
    super.initState();
    cloud.presence.addListener(_changed);
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => unawaited(_load()));
    unawaited(_load());
    // Every sign-in is a new session: link this browser to it again.
    if (pushState == 'granted') unawaited(_linkPush(quiet: true));
  }

  @override
  void dispose() {
    cloud.presence.removeListener(_changed);
    _tick?.cancel();
    _follow?.cancel();
    super.dispose();
  }

  void _changed() { if (mounted) setState(() {}); }

  Future<Json> _week([String? weekStart]) async {
    final (status, body) = await widget.api.work('GET', 'week', query: {'weekStart': ?weekStart});
    if (status != 200 || body['week'] is! Map) throw const FormatException('Mesai alınamadı.');
    return {...Map<String, dynamic>.from(body['week'] as Map), 'today': body['today']};
  }
  static Json? _openIn(Json week) => rows(week['work']).where((x) => x['open'] == true).lastOrNull;

  Future<void> _load() async {
    try {
      await cloud.syncPresence();
    } catch (_) {}
    if (!_hasShift) return;
    try {
      final week = await _week();
      var open = _openIn(week);
      final monday = DateTime.tryParse('${week['weekStart']}');
      // A shift that began on Sunday night is still in last week's list.
      if (open == null && monday != null && week['today'] == week['weekStart']) {
        open = _openIn(await _week(DateTime.utc(monday.year, monday.month, monday.day - 7).toIso8601String().substring(0, 10)));
      }
      if (!mounted) return;
      setState(() {
        row = open;
        waiting = rows(week['work']).where((x) => x['waiting'] == true).lastOrNull;
        failed = rows(week['failed']).where((x) => x['action'] == 'work_save').lastOrNull;
        loaded = true;
      });
    } catch (_) {/* the last known state stays; the next tick tries again */}
  }

  DateTime? get _since => row == null ? null : DateTime.tryParse('${row!['start']}');

  void _say(String? text) {
    if (mounted) setState(() => note = text);
  }

  /// "Şimdi" or a chosen time (owner 2026-12-22). Null = nothing written.
  Future<DateTime?> _when(bool entering) async {
    final now = DateTime.now(), word = entering ? 'Giriş' : 'Çıkış';
    final pick = await showModalBottomSheet<bool>(context: context, showDragHandle: true, builder: (sheet) => SafeArea(
      child: Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('$word saati', style: Theme.of(sheet).textTheme.headlineSmall),
          const SizedBox(height: 14),
          SizedBox(height: 54, child: FilledButton.icon(key: const ValueKey('duty-now'),
              onPressed: () => Navigator.pop(sheet, false), icon: const Icon(Icons.bolt), label: Text('Şimdi · ${_hm(now)}'))),
          const SizedBox(height: 10),
          SizedBox(height: 54, child: OutlinedButton.icon(key: const ValueKey('duty-pick'),
              onPressed: () => Navigator.pop(sheet, true), icon: const Icon(Icons.schedule), label: const Text('Saat seç'))),
        ]))));
    if (pick == null || !mounted) return null;
    if (!pick) return DateTime.now();
    final ist = now.toUtc().add(const Duration(hours: 3));
    final t = await showTimePicker(context: context, helpText: '$word saati',
        initialTime: TimeOfDay(hour: ist.hour, minute: ist.minute),
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!));
    if (t == null) return null;
    // Wall time in Istanbul on today; Çıkış: the first such time after Giriş.
    final base = entering ? ist : _since!.toUtc().add(const Duration(hours: 3));
    var at = DateTime.utc(base.year, base.month, base.day, t.hour, t.minute).subtract(const Duration(hours: 3));
    if (!entering && !at.isAfter(_since!.toUtc())) at = at.add(const Duration(days: 1));
    if (at.isAfter(DateTime.now().toUtc())) {
      _say('${_hm(at)} henüz gelmedi. Geçmiş bir saat seçin.');
      return null;
    }
    return at;
  }

  Future<void> _clock(bool entering) async {
    if (busy) return;
    final open = row, since = _since;
    if (!entering && (open == null || since == null)) return;
    // The permission question must come straight from this tap (iPhone).
    if (entering && pushState == 'default') unawaited(_enablePush());
    final now = await _when(entering);
    if (now == null || !mounted) return;
    final hm = _hm(now);
    if (!entering) {
      final minutes = now.difference(since!).inMinutes;
      if (minutes < 1 || hm == _hm(since)) return _say('Mesai en az 1 dakika olmalı.');
      final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Çıkış yapılsın mı?'),
        content: Text('${_hm(since)} – $hm · ${WorkFormat.hours(minutes)}'
            '${minutes > 14 * 60 ? '\n\nÇok uzun bir mesai. Çıkışı unuttuysanız doğru saati Mesai sayfasından girin.' : ''}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          FilledButton(key: const ValueKey('duty-out-yes'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Çıkış')),
        ]));
      if (yes != true || !mounted) return;
      if (minutes >= 24 * 60) return _say('24 saati geçen mesaiyi Mesai sayfasından düzeltin.');
    }
    setState(() { busy = true; note = null; });
    try {
      if (!entering && open!['source'] != 'manual') {
        // Started on the POS itself: only the POS clock can end it.
        final queued = await cloud.enqueue('clock_in_out', {'action': 'clockOut'});
        final (state, why) = await cloud.waitCommand('${queued['requestId']}');
        if (state != 'confirmed') {
          return _say(why ?? 'Nohut POS cevap vermedi. Bu mesai POS’ta başladı; çıkışı POS açıkken yapın.');
        }
      } else {
        // The tapped time travels with the record, so it is right even when
        // Nohut POS is off and saves it tomorrow.
        final (status, reply) = await widget.api.work('POST', 'write', body: {'requestId': requestId(), ...entering
            ? {'action': 'work_save', 'date': _date(now), 'start': hm, 'end': ''}
            : {'action': 'work_save', 'id': '${open!['id']}', 'expectedUpdatedAt': '${open['updatedAt']}',
               'date': '${open['date']}', 'start': '${open['from']}', 'end': hm,
               if ('${open['note'] ?? ''}'.isNotEmpty) 'note': '${open['note']}'}});
        if (status != 200) return _say('${reply['message'] ?? 'Kaydedilemedi.'}');
      }
      await _setVarim(entering);
      await _load();
      widget.onChanged?.call();
      _fast = 10;
      _followUp();
    } on FormatException catch (e) {
      _say(e.message);
    } catch (_) {
      _say('Bağlantı yok. İnternetinizi kontrol edip tekrar deneyin.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _followUp() {
    _follow?.cancel();
    _follow = Timer(const Duration(seconds: 3), () async {
      final before = waiting != null;
      await _load();
      if (!mounted) return;
      if (before && waiting == null) widget.onChanged?.call();
      if (waiting == null) _fast = 0;
      if (_fast > 0 && --_fast > 0) _followUp();
    });
  }

  Future<void> _setVarim(bool on) async {
    try {
      await cloud.syncPresence(on);
    } catch (_) {
      _say('Varım değiştirilemedi. Tekrar deneyin.');
    }
  }

  Future<void> _enablePush() async {
    if (pushBusy) return;
    setState(() => pushBusy = true);
    try {
      final answer = await widget.pushAsk();
      if (answer == 'granted') await _linkPush();
    } catch (_) {
      _say('Bildirimler açılamadı. Tekrar deneyin.');
    } finally {
      if (mounted) setState(() { pushBusy = false; pushState = widget.pushState(); });
    }
  }

  Future<void> _linkPush({bool quiet = false}) async {
    try {
      await cloud.savePush(await widget.pushSubscribe(await cloud.pushKey()));
    } catch (_) {
      if (!quiet) rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final p = cloud.presence.value;
    final since = _since;
    final open = since != null;
    final minutes = open ? DateTime.now().difference(since).inMinutes : 0;
    // One line under the buttons: a problem first, then what still waits.
    final (String, Color)? line = note != null ? (note!, nc.danger)
        : failed != null
            ? ('${WorkFormat.failedTitle(failed!)} kaydedilmedi. ${WorkFormat.failedWhy(failed!)} Mesai sayfasından tekrar girin.', nc.danger)
            : waiting != null
                ? ('${waiting!['from']}–${waiting!['to'] ?? '…'} alındı. '
                    '${_fast > 0 ? 'Nohut POS’a yazılıyor…' : 'Nohut POS açılınca kendiliğinden yazılır.'}', nc.warning)
                : null;
    TextStyle text(double size, FontWeight w, Color c) =>
        TextStyle(fontFamily: 'Barlow', fontSize: size, fontWeight: w, color: c, height: 1.2);

    final pushRow = switch (pushState) {
      'default' => (Icons.notifications_off_outlined, 'Bu telefonda bildirimler kapalı.', true),
      'install' => (Icons.ios_share, 'Bildirim için: Paylaş › Ana Ekrana Ekle, sonra Nohut’u oradan açın.', false),
      'denied' => (Icons.notifications_off_outlined, 'Bildirimlere izin verilmemiş. Telefon ayarlarından Nohut bildirimlerini açın.', false),
      _ => null,
    };
    if (!_hasShift && pushRow == null) return const SizedBox.shrink();

    return Material(
      key: const ValueKey('duty-card'),
      clipBehavior: Clip.antiAlias,
      color: nc.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: open ? nc.success : nc.outline, width: open ? 1.5 : 1)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_hasShift) Padding(padding: const EdgeInsets.fromLTRB(14, 12, 12, 12), child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(!loaded ? 'Mesai' : open ? 'Mesaidesiniz' : 'Mesai başlamadı',
                style: text(16, FontWeight.w700, open ? nc.success : nc.heading)),
            const SizedBox(height: 2),
            Text(open ? '${WorkFormat.hours(minutes)} · ${_hm(since)}’den beri' : 'Giriş ile saatiniz yazılır',
                key: const ValueKey('duty-since'), style: text(13.5, FontWeight.w500, nc.muted)),
          ])),
          const SizedBox(width: 10),
          SizedBox(height: 48, child: open
              ? OutlinedButton.icon(key: const ValueKey('duty-out'), onPressed: busy ? null : () => _clock(false),
                  icon: _icon(Icons.logout), label: const Text('Çıkış'))
              : FilledButton.icon(key: const ValueKey('duty-in'), onPressed: busy || !loaded ? null : () => _clock(true),
                  icon: _icon(Icons.login), label: const Text('Giriş'))),
        ])),
        if (_hasShift && line != null) Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: Text(line.$1, key: const ValueKey('duty-note'), style: text(13.5, FontWeight.w600, line.$2))),
        if (_hasShift && p != null && !p.always) ...[
          Divider(height: 1, color: nc.outline),
          SwitchListTile(
            key: const ValueKey('duty-varim'), dense: true,
            contentPadding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
            value: p.on,
            onChanged: busy ? null : (v) {
              if (v && pushState == 'default') unawaited(_enablePush());
              unawaited(_setVarim(v));
            },
            title: Text('Varım', style: text(15, FontWeight.w700, nc.ink)),
            subtitle: Text(p.on ? 'Sipariş bildirimleri size geliyor' : 'Bildirim gelmez',
                style: text(13, FontWeight.w500, nc.muted)),
          ),
        ],
        if (pushRow != null) ...[
          if (_hasShift) Divider(height: 1, color: nc.outline),
          Padding(padding: const EdgeInsets.fromLTRB(14, 6, 8, 6), child: Row(children: [
            Icon(pushRow.$1, size: 20, color: nc.warning),
            const SizedBox(width: 10),
            Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(pushRow.$2, style: text(13.5, FontWeight.w500, nc.ink)))),
            if (pushRow.$3) TextButton(key: const ValueKey('duty-push'), onPressed: pushBusy ? null : _enablePush,
                child: const Text('Aç')),
          ])),
        ],
      ]),
    );
  }

  Widget _icon(IconData i) => busy
      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Icon(i, size: 20);

  static String _date(DateTime t) => t.toUtc().add(const Duration(hours: 3)).toIso8601String().substring(0, 10);
  static String _hm(DateTime t) {
    final i = t.toUtc().add(const Duration(hours: 3));
    return '${i.hour.toString().padLeft(2, '0')}:${i.minute.toString().padLeft(2, '0')}';
  }
}
