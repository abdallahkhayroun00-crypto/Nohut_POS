import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/pos_api.dart';

class _DelayedApi extends NohutApi {
  final reads = <Completer<Json>>[];
  @override
  bool get paired => true;
  @override
  Future<Json> bootstrap() {
    final reply = Completer<Json>();
    reads.add(reply);
    return reply.future;
  }
  @override
  Future<Json> refreshSession() async => {};
  @override
  Future<List<Json>> notificationFeed() async => [];
}

Json snapshot(int revision) => {
  'revision': revision,
  'state': {'orders': [{'id': revision}], 'staffNotices': []},
};

void main() {
  test('older poll cannot roll back a newer snapshot', () async {
    final api = _DelayedApi();
    final c = PersonelController(api, StaffNotifications());
    addTearDown(c.dispose);
    final old = c.refresh();
    final recent = c.refresh();
    api.reads[1].complete(snapshot(12));
    await recent;
    api.reads[0].complete(snapshot(11));
    await old;
    expect(c.revision, 12);
    expect(c.orders.single['id'], 12);
  });

  test('late failed poll does not mark a successful post-write read offline', () async {
    final api = _DelayedApi();
    final c = PersonelController(api, StaffNotifications());
    addTearDown(c.dispose);
    final old = c.refresh();
    final recent = c.refreshAfterWrite();
    api.reads[1].complete(snapshot(13));
    await recent;
    api.reads[0].completeError(StateError('old timeout'));
    await old;
    expect(c.online, isTrue);
    expect(c.error, isNull);
    expect(c.revision, 13);
  });

  test('post-write bootstrap finishing after disposal is ignored', () async {
    final api = _DelayedApi();
    final c = PersonelController(api, StaffNotifications());
    final pending = c.refreshAfterWrite();
    c.dispose();
    api.reads.single.complete(snapshot(14));
    await pending;
    expect(c.revision, -1);
  });
}
