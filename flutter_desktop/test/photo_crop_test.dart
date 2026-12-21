import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_core/photo_crop.dart';

void main() {
  test('A plain link shows the middle; #yuz picks the face', () {
    expect(photoCrop('https://a.test/x.jpg?s=1'), (url: 'https://a.test/x.jpg?s=1', x: .5, y: .5, zoom: 1.0));
    expect(photoCrop('https://a.test/x.jpg?s=1#yuz=0.864,0.338,3.1'), (url: 'https://a.test/x.jpg?s=1', x: .864, y: .338, zoom: 3.1));
    expect(photoCrop('https://a.test/x.jpg#yuz=9,9,99').zoom, 1.0);
  });
}
