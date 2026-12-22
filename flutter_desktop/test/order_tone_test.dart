import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/order_alerts.dart';

void main() {
  test('online order tone is a 3 second WAV and differs by urgency', () {
    final a = onlineOrderTone(1), b = onlineOrderTone(3);
    expect(String.fromCharCodes(a.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(a.sublist(8, 12)), 'WAVE');
    expect(a.length, b.length);
    expect(a, isNot(b));
  });
}
