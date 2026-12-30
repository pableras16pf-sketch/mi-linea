import 'dart:math' as math;

const _earthRadius = 6371000.0;

double _rad(double d) => d * math.pi / 180;

/// Distancia en metros entre dos puntos (haversine).
double distanceM(double lat1, double lon1, double lat2, double lon2) {
  final dLat = _rad(lat2 - lat1);
  final dLon = _rad(lon2 - lon1);
  final a = math.pow(math.sin(dLat / 2), 2) +
      math.cos(_rad(lat1)) * math.cos(_rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * _earthRadius * math.asin(math.sqrt(a.toDouble()));
}

/// Distancia en metros de un punto a un segmento (proyección local plana,
/// válida para distancias cortas como las de una ciudad).
double distanceToSegmentM(double lat, double lon, double lat1, double lon1, double lat2, double lon2) =>
    projectToSegment(lat, lon, lat1, lon1, lat2, lon2).$1;

/// Proyección de un punto sobre un segmento: (distancia en metros, posición
/// en el segmento de 0 a 1).
(double, double) projectToSegment(
    double lat, double lon, double lat1, double lon1, double lat2, double lon2) {
  final k = math.cos(_rad(lat));
  double x(double lo) => _rad(lo) * k * _earthRadius;
  double y(double la) => _rad(la) * _earthRadius;
  final px = x(lon), py = y(lat);
  final ax = x(lon1), ay = y(lat1);
  final bx = x(lon2), by = y(lat2);
  final dx = bx - ax, dy = by - ay;
  final len2 = dx * dx + dy * dy;
  var t = len2 == 0 ? 0.0 : ((px - ax) * dx + (py - ay) * dy) / len2;
  t = t.clamp(0.0, 1.0);
  final cx = ax + t * dx, cy = ay + t * dy;
  return (math.sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy)), t);
}

/// Distancia mínima en metros de un punto a una polilínea [[lat, lon], ...].
double distanceToPolylineM(double lat, double lon, List<List<double>> line) {
  if (line.isEmpty) return double.infinity;
  if (line.length == 1) return distanceM(lat, lon, line[0][0], line[0][1]);
  var best = double.infinity;
  for (var i = 0; i < line.length - 1; i++) {
    final d = distanceToSegmentM(
        lat, lon, line[i][0], line[i][1], line[i + 1][0], line[i + 1][1]);
    if (d < best) best = d;
  }
  return best;
}
