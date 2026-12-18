import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/local_name.dart';

Uint8List query(String name, {int type = 1}) {
  final b = BytesBuilder()..add([0x12, 0x34, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
  for (final l in name.split('.')) {
    b.addByte(l.length);
    b.add(l.codeUnits);
  }
  b.add([0, 0, type, 0x80, 1]);
  return b.toBytes();
}

void main() {
  final r = LocalNameResponder(addresses: () => ['10.0.0.9', '192.168.1.105']);

  test('answers nohut.local with the IP on the asking phone\'s network', () {
    final a = r.answer(query('nohut.local'), '192.168.1.40')!;
    expect(a.sublist(a.length - 4), [192, 168, 1, 105]);
    expect(a[7], 1); // one answer
    expect(r.answer(query('NOHUT.local'), '10.0.0.3')!.sublist(a.length - 4), [10, 0, 0, 9]);
  });

  test('ignores other names, AAAA questions and responses', () {
    expect(r.answer(query('printer.local'), '192.168.1.40'), isNull);
    expect(r.answer(query('nohut.local', type: 28), '192.168.1.40'), isNull);
    final response = query('nohut.local')..[2] = 0x84;
    expect(r.answer(response, '192.168.1.40'), isNull);
    expect(r.answer(Uint8List(5), '192.168.1.40'), isNull);
  });
}
