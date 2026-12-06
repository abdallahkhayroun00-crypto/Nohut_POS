import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/cloud_notifications.dart';

void main() {
  final event = <String,dynamic>{'id':'synthetic','title':'Yeni sipariş','body':'Test',
    'createdAt':'2026-12-06T12:00:00Z','read':false};
  Map<String,dynamic> feed(List items, int count) =>
    {'items':items,'unreadCount':count,'syncMeta':{'stale':true}};
  test('uses the server unread count and preserves read status', () {
    final result=CloudNotificationFeed.parse(feed([event],7));
    expect(result.unreadCount,7);
    expect(result.stale,true);
    expect(result.items.single.read,false);
  });
  test('empty valid but missing, inconsistent or duplicated data rejected', () {
    expect(CloudNotificationFeed.parse(feed([],0)).items,isEmpty);
    expect(()=>CloudNotificationFeed.parse({}),throwsFormatException);
    expect(()=>CloudNotificationFeed.parse(feed([event],0)),throwsFormatException);
    expect(()=>CloudNotificationFeed.parse(feed([event,event],2)),throwsFormatException);
  });
}
