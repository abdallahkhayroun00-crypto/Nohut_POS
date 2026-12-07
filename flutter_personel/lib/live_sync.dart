import 'dart:async';

/// Seconds-level reconciliation against the cloud watermark (mirrors the PWA
/// `LiveSync`). The watermark carries only change markers, never business data.
/// Correctness never depends on push: a changed marker refetches, and the first
/// success after any outage reconciles everything.
typedef WatermarkRead = Future<Map<String, String>> Function();
typedef LiveChange = FutureOr<void> Function(Set<String> topics);

enum LiveStatus { idle, live, retrying }

class LiveSync {
  LiveSync({required this.read, required this.onChange, this.interval = const Duration(seconds: 4),
      this.maxBackoff = const Duration(seconds: 60), DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;
  final WatermarkRead read;
  final LiveChange onChange;
  final Duration interval, maxBackoff;
  final DateTime Function() _clock;

  LiveStatus status = LiveStatus.idle;
  DateTime? lastOk;
  int failures = 0;
  Map<String, String>? _marks;
  Timer? _timer;
  bool _busy = false, _running = false;
  final changes = StreamController<void>.broadcast();

  void start() {
    if (_running) return;
    _running = true;
    _schedule(Duration.zero);
  }

  void stop() {
    _running = false;
    _timer?.cancel();
    _timer = null;
  }

  void poke() {
    if (!_running) return;
    _timer?.cancel();
    _schedule(Duration.zero);
  }

  Duration get delay {
    if (failures == 0) return interval;
    final ms = interval.inMilliseconds * (1 << (failures > 5 ? 5 : failures));
    return Duration(milliseconds: ms > maxBackoff.inMilliseconds ? maxBackoff.inMilliseconds : ms);
  }

  void _schedule(Duration d) {
    _timer?.cancel();
    _timer = Timer(d, () async {
      await tick();
      if (_running) _schedule(delay);
    });
  }

  /// One watermark read; exposed so tests drive it without timers.
  Future<void> tick() async {
    if (_busy) return;
    _busy = true;
    try {
      final next = await read();
      final wasDown = failures > 0;
      final prev = _marks;
      failures = 0;
      _marks = next;
      lastOk = _clock();
      status = LiveStatus.live;
      if (wasDown) {
        await onChange({'*'});
      } else if (prev != null) {
        final changed = <String>{for (final k in {...prev.keys, ...next.keys}) if (prev[k] != next[k]) k};
        if (changed.isNotEmpty) await onChange(changed);
      }
    } catch (_) {
      failures++;
      status = LiveStatus.retrying;
    } finally {
      _busy = false;
      changes.add(null);
    }
  }

  String label() {
    final t = lastOk;
    if (status == LiveStatus.retrying) {
      return t == null ? 'Bağlantı yok, yeniden deneniyor' : 'Bağlantı yok · son güncelleme ${_hms(t)}';
    }
    return t == null ? 'Bağlanıyor…' : 'Canlı · son güncelleme ${_hms(t)}';
  }

  static String _hms(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

  void dispose() {
    stop();
    changes.close();
  }
}
