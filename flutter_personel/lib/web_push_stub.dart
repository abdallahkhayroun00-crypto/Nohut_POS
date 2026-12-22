String webPushState() => 'unsupported';
bool webInstalled() => false;
bool webPushIos() => false;
Future<void> webPushTest(String title, String body) => throw UnsupportedError('web push');
Future<String> webPushAsk() async => 'denied';
Future<String> webPushSubscribe(String key) => throw UnsupportedError('web push');
