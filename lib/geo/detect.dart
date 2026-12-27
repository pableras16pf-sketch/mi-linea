import '../model/line_index.dart';
import 'geo.dart';
import 'gpx.dart';

class LineMatch {
  final LineIndexEntry line;
  final double pct; // % de puntos de la ruta junto a algún trazado de la línea
  LineMatch(this.line, this.pct);
}

/// Ordena las líneas por cuánto se parece la ruta grabada a sus trazados.
/// Usa los trazados simplificados del índice y como mucho 300 puntos de la
/// ruta, para que sea rápido también en el navegador.
List<LineMatch> detectLines(List<TrackPoint> points, List<LineIndexEntry> lines,
    {double toleranceM = 60}) {
  if (points.isEmpty) return [];
  final step = (points.length / 300).ceil().clamp(1, 1 << 30);
  final sample = [for (var i = 0; i < points.length; i += step) points[i]];
  const pad = 0.002; // ~200 m
  final out = <LineMatch>[];
  for (final l in lines) {
    final b = l.bbox;
    final inBox = sample
        .where((p) =>
            p.lat >= b[0] - pad && p.lat <= b[2] + pad && p.lon >= b[1] - pad && p.lon <= b[3] + pad)
        .toList();
    if (inBox.length < sample.length * 0.2) {
      out.add(LineMatch(l, 0)); // la ruta casi no pasa por la zona de la línea
      continue;
    }
    var near = 0;
    for (final p in inBox) {
      for (final s in l.shapes) {
        if (distanceToPolylineM(p.lat, p.lon, s) <= toleranceM) {
          near++;
          break;
        }
      }
    }
    out.add(LineMatch(l, 100 * near / sample.length));
  }
  out.sort((a, b) => b.pct.compareTo(a.pct));
  return out;
}
