/// A photo link can say which part to show, e.g. only a face (owner
/// 2026-12-22): `https://…jpg#yuz=x,y,zoom`. x and y (0–1) place the square,
/// zoom (1–8) enlarges it. The picture itself is never changed or copied.
({String url, double x, double y, double zoom}) photoCrop(String link) {
  final m = RegExp(r'^([^#]*)#yuz=([01](?:\.\d+)?),([01](?:\.\d+)?),(\d(?:\.\d+)?)$').firstMatch(link);
  if (m == null) return (url: link, x: .5, y: .5, zoom: 1);
  return (url: m[1]!, x: double.parse(m[2]!).clamp(0, 1).toDouble(), y: double.parse(m[3]!).clamp(0, 1).toDouble(),
    zoom: double.parse(m[4]!).clamp(1, 8).toDouble());
}
