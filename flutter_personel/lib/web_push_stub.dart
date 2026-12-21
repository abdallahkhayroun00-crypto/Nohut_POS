String webPushState() => 'unsupported';
Future<String> webPushAsk() async => 'denied';
Future<String> webPushSubscribe(String key) => throw UnsupportedError('web push');
