// The driver preflight reports its real page length; the POS re-splits once.
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/receipt_printer.dart';

void main() {
  test('driver page limit marker is read from the printer error', () {
    expect(driverPartLimitMm('Yazıcı hatası: NOHUT_MAX_PART_MM=143\r\n'), 143);
    expect(driverPartLimitMm('Yazıcı hatası: Invalid receipt printer.'), isNull);
    expect(driverPartLimitMm('NOHUT_MAX_PART_MM=-5'), -5);
  });
}
