/// Yemeksepeti and Migros reviews on their own (owner 2026-12-23, "i need notif
/// auto"): the platforms give them to nobody by API, but the restaurant's
/// Android phone gets the partner app's notification. Android asks its owner
/// once whether Nohut may hear notifications; Nohut then hands every review to
/// the server, which alerts everybody and keeps it in Geri Bildirimler.
/// Native half: tool/android/NohutListener.kt.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'cloud_link.dart';
import 'style.dart';
import 'tr.dart';

final _reviewWords = RegExp(
    r'yorum|değerlendir|degerlendir|yıldız|yildiz|puan(?!tiye)|★|⭐|\breview|\brating|\brated|\bfeedback|\bstars?\b', caseSensitive: false);

/// Order news often ends with "değerlendirin" or a points campaign; these say
/// it is not what a guest wrote.
final _otherWords = RegExp(r'yeni sipariş|sipariş iptal|siparişiniz|new order|kampanya|puan kazan|fatura|ödeme yapıl', caseSensitive: false);

/// Null when the notification of the partner app is not about a review.
({String comment, int? average})? readReview(String title, String text) {
  final all = '$title\n$text'.trim();
  if (all.isEmpty || !_reviewWords.hasMatch(all) || _otherWords.hasMatch(title.trim().isEmpty ? text : title)) return null;
  // Only the general "you have a new review" title is left out of the row.
  final comment = text.trim().isEmpty ? title.trim() : title.trim().isEmpty || _reviewWords.hasMatch(title) ? text.trim() : all;
  return (comment: comment.length > 1900 ? comment.substring(0, 1900) : comment, average: readStars(all));
}

/// Tenths of a star named in the text: "4/5", "4,5 yıldız", "★★★★☆".
int? readStars(String text) {
  final drawn = RegExp(r'[★⭐]').allMatches(text).length;
  final before = RegExp(r'(?<![\d.,])([0-5](?:[.,]\d)?)\s*(?:/\s*5(?![\d.,])|★|⭐|yıldız|yildiz|puan|stars?\b)', caseSensitive: false).firstMatch(text);
  final after = RegExp(r'(?:★|⭐|yıldız|puan|rating)\s*:?\s*([0-5](?:[.,]\d)?)(?![\d.,])', caseSensitive: false).firstMatch(text);
  final said = (before ?? after)?.group(1);
  if (said != null) {
    final v = (double.parse(said.replaceAll(',', '.')) * 10).round();
    return v > 50 ? null : v;
  }
  return drawn >= 1 && drawn <= 5 ? drawn * 10 : null;
}

typedef HeardStatus = ({bool allowed, bool partner});

class HeardReviews {
  HeardReviews({this.available = !kIsWeb});
  static final instance = HeardReviews();
  static const channel = MethodChannel('nohut/heard');
  final bool available;
  bool _busy = false, _again = false;

  /// Null: not an Android phone, or an older app.
  Future<HeardStatus?> status() async {
    if (!available) return null;
    try {
      final s = await channel.invokeMapMethod<String, Object?>('status');
      return s == null ? null : (allowed: s['allowed'] == true, partner: s['partner'] == true);
    } catch (_) {
      return null;
    }
  }

  Future<bool> open() async {
    try {
      return await channel.invokeMethod<bool>('open') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Everything the phone heard goes to the server, or is dropped when it is
  /// no review. What could not be sent waits on the phone for the next time.
  Future<void> send(Future<bool> Function(Map<String, dynamic> args) report) async {
    if (!available) return;
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        final raw = await channel.invokeMethod<String>('waiting');
        final done = <String>[];
        for (final r in raw == null ? const [] : jsonDecode(raw) as List) {
          if (r is! Map) continue;
          final review = readReview('${r['title'] ?? ''}', '${r['text'] ?? ''}');
          try {
            if (review == null || await report({
              'p_platform': r['platform'], 'p_key': r['id'], 'p_comment': review.comment, 'p_average': review.average,
              'p_heard_at': DateTime.fromMillisecondsSinceEpoch((r['at'] as num).toInt(), isUtc: true).toIso8601String(),
            })) {
              done.add('${r['id']}');
            }
          } catch (_) {
            break; // offline
          }
        }
        if (done.isNotEmpty) await channel.invokeMethod<void>('done', done);
      } while (_again);
    } catch (_) {
      // Older app or no Android: nothing to hand over.
    } finally {
      _busy = false;
    }
  }
}

/// What will happen, then Android's own page.
Future<void> askToHear(BuildContext context, HeardReviews heard) async {
  final yes = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
    icon: const Icon(Icons.hearing_outlined),
    title: const Text('Platform yorumlarını dinle'),
    content: const SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Yemeksepeti ve Migros’tan yeni yorum bildirimi gelince Nohut onu tüm telefonlara ve kasaya iletir, Geri Bildirimler’e yazar.'),
      SizedBox(height: 10),
      Text('Açılan sayfada Nohut’u açın ve onaylayın. Bunu bir kez yaparsınız.'),
      SizedBox(height: 10),
      Text('Anahtar griyse: Nohut › Uygulama bilgileri › sağ üstteki üç nokta › “Kısıtlanmış ayarlara izin ver”, sonra buraya dönün.'),
      SizedBox(height: 10),
      Text('Android bu izni tüm bildirimler için verir. Nohut yalnız Yemeksepeti ve Migros restoran bildirimlerini okur; diğerlerini saklamaz ve göndermez.'),
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Vazgeç')),
      FilledButton(key: const ValueKey('heard-open'), onPressed: () => Navigator.pop(c, true), child: const Text('Sayfayı aç')),
    ],
  ));
  if (yes != true) return;
  if (!await heard.open() && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(
        'Sayfa açılamadı. Telefon Ayarları’nda “Bildirim erişimi”ni arayın.')));
  }
}

/// Sends what the phone hears for as long as someone is signed in.
class HeardSender {
  HeardSender(this.link, {HeardReviews? heard}) : heard = heard ?? HeardReviews.instance;
  final CloudLink link;
  final HeardReviews heard;
  Timer? _timer;

  void start() {
    if (!heard.available) return;
    HeardReviews.channel.setMethodCallHandler((call) async {
      if (call.method == 'heard') await send();
    });
    // What was heard while offline goes out later.
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => unawaited(send()));
    unawaited(send());
  }

  Future<void> send() => heard.send(link.reviewHeard);

  void stop() {
    if (!heard.available) return;
    HeardReviews.channel.setMethodCallHandler(null);
    _timer?.cancel();
  }
}

/// The question, by itself, on a phone that has the Yemeksepeti restaurant app.
class HearReviewsCard extends StatefulWidget {
  const HearReviewsCard({super.key, this.heard});
  final HeardReviews? heard;
  @override
  State<HearReviewsCard> createState() => _HearReviewsCardState();
}

class _HearReviewsCardState extends State<HearReviewsCard> with WidgetsBindingObserver {
  static const _laterKey = 'heard_reviews_later';
  static const _storage = FlutterSecureStorage();
  HeardReviews get heard => widget.heard ?? HeardReviews.instance;
  HeardStatus? _status;
  bool _later = true;

  @override
  void initState() {
    super.initState();
    if (!heard.available) return;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_check());
  }

  @override
  void dispose() {
    if (heard.available) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _check() async {
    final s = await heard.status();
    DateTime? later;
    try {
      later = DateTime.tryParse(await _storage.read(key: _laterKey) ?? '');
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _status = s;
      _later = later != null && DateTime.now().difference(later) < const Duration(days: 7);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    if (s == null || !s.partner || s.allowed || _later) return const SizedBox.shrink();
    final nc = context.nohut;
    return Padding(padding: const EdgeInsets.only(bottom: 12), child: Card(
      key: const ValueKey('heard-card'),
      child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.hearing_outlined, color: NohutStyle.gold),
          const SizedBox(width: 10),
          Expanded(child: Text('Yemeksepeti yorumları Nohut’a gelsin mi?',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: nc.heading))),
        ]),
        const SizedBox(height: 6),
        Text('Yemeksepeti Partner bu telefonda. Yeni yorumlar herkese bildirim olur.', style: TextStyle(color: nc.muted)),
        const SizedBox(height: 10),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton(key: const ValueKey('heard-later'), onPressed: () {
            setState(() => _later = true);
            unawaited(_storage.write(key: _laterKey, value: DateTime.now().toIso8601String()).catchError((_) {}));
          }, child: const Text('Sonra')),
          const SizedBox(width: 8),
          FilledButton(key: const ValueKey('heard-yes'), onPressed: () => askToHear(context, heard), child: const Text('Aç¦bildirim')),
        ]),
      ]))));
  }
}

/// Ayarlar › Bildirimler.
class HearReviewsTile extends StatefulWidget {
  const HearReviewsTile({super.key, this.heard});
  final HeardReviews? heard;
  @override
  State<HearReviewsTile> createState() => _HearReviewsTileState();
}

class _HearReviewsTileState extends State<HearReviewsTile> with WidgetsBindingObserver {
  HeardReviews get heard => widget.heard ?? HeardReviews.instance;
  HeardStatus? _status;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  Future<void> _load() async {
    final s = await heard.status();
    if (mounted) setState(() => _status = s);
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    if (s == null) return const SizedBox.shrink();
    return Column(children: [
      const Divider(height: 1),
      ListTile(
        key: const ValueKey('heard-tile'),
        leading: const Icon(Icons.hearing_outlined),
        title: const Text('Platform yorumlarını dinle'),
        subtitle: Text(!s.partner ? 'Yemeksepeti Partner uygulamasının olduğu telefonda açın.' : 'Yemeksepeti ve Migros yorumları herkese bildirim olur.'),
        trailing: NohutPill(s.allowed ? 'Açık¦bildirim' : 'Kapalı¦bildirim', tone: s.allowed ? NohutTone.success : NohutTone.neutral),
        // Open too when it is on: Android's page is also where it is turned off.
        onTap: () => s.allowed ? heard.open() : askToHear(context, heard),
      ),
    ]);
  }
}
