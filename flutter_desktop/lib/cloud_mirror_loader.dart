/// Fills an additional PC's sealed in-memory [PosStore] mirror from the cloud
/// read projection `nohut_mirror_orders`. The cloud copy is a snapshot of what
/// the primary last uploaded: the result says how fresh it is and nothing is
/// ever written back from here.
library;

import 'pos_store.dart';

typedef MirrorRead = Future<Map<String, dynamic>> Function(String fromDay, String toDay);

class MirrorLoadResult {
  const MirrorLoadResult(this.sourceRevision, this.orders, this.loadedAt);
  final int sourceRevision, orders;
  final DateTime loadedAt;
}

class MirrorUnavailable implements Exception {
  const MirrorUnavailable(this.reason);
  final String reason;
  @override
  String toString() => 'MirrorUnavailable($reason)';
}

class CloudMirrorLoader {
  CloudMirrorLoader(this.store, this.read, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now {
    if (!store.isMirror) throw ArgumentError('Yalnızca yansıtma deposu doldurulabilir.');
  }
  final PosStore store;
  final MirrorRead read;
  final DateTime Function() _clock;

  /// What the visible copy was loaded from; null until the first success.
  MirrorLoadResult? lastLoad;

  /// Replaces the mirror with the cloud copy for [fromDay]..[toDay]
  /// (YYYY-MM-DD, Europe/Istanbul business days). A refused or malformed
  /// reply leaves the previous mirror untouched and throws.
  Future<MirrorLoadResult> refresh(String fromDay, String toDay) async {
    final reply = await read(fromDay, toDay);
    if (reply['status'] != 'ok') throw MirrorUnavailable('${reply['status']}');
    final state = reply['state'];
    final rev = reply['sourceRevision'];
    if (state is! Map || rev is! int) throw const MirrorUnavailable('malformed');
    final orders = (state['orders'] as List? ?? const []).whereType<Map>().toList();
    var maxId = 0;
    for (final o in orders) {
      final id = o['id'];
      if (id is! int) throw const MirrorUnavailable('order_identity');
      if (id > maxId) maxId = id;
    }
    final next = emptyPosState()
      ..['orders'] = [for (final o in orders) Map<String, dynamic>.from(o)]
      ..['employees'] = (state['employees'] as List? ?? const [])
      ..['localMenu'] = (state['localMenu'] as List? ?? const [])
      ..['nextId'] = maxId + 1;
    store.loadMirror(next);
    // Freshness lives here, not in the persisted state registry.
    return lastLoad = MirrorLoadResult(rev, orders.length, _clock().toUtc());
  }
}
