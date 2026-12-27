import 'geo.dart';

/// Simplifica una polilínea [[lat, lon], ...] con Douglas-Peucker: quita los
/// puntos que se apartan menos de [toleranceM] metros de la línea simplificada.
/// Iterativo (sin recursión) para trazados largos.
List<List<double>> simplifyPolyline(List<List<double>> pts, double toleranceM) {
  if (pts.length <= 2 || toleranceM <= 0) return [for (final p in pts) [p[0], p[1]]];
  final keep = List<bool>.filled(pts.length, false);
  keep[0] = keep[pts.length - 1] = true;
  final stack = <(int, int)>[(0, pts.length - 1)];
  while (stack.isNotEmpty) {
    final (a, b) = stack.removeLast();
    var maxD = 0.0;
    var idx = -1;
    for (var i = a + 1; i < b; i++) {
      final d = distanceToSegmentM(
          pts[i][0], pts[i][1], pts[a][0], pts[a][1], pts[b][0], pts[b][1]);
      if (d > maxD) {
        maxD = d;
        idx = i;
      }
    }
    if (idx >= 0 && maxD > toleranceM) {
      keep[idx] = true;
      stack.add((a, idx));
      stack.add((idx, b));
    }
  }
  return [
    for (var i = 0; i < pts.length; i++)
      if (keep[i]) [pts[i][0], pts[i][1]]
  ];
}
