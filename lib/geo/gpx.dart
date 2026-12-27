import 'package:xml/xml.dart';

import '../model/line.dart';
import 'geo.dart';
import 'route_path.dart';

class TrackPoint {
  final double lat, lon;
  final DateTime? time;
  TrackPoint(this.lat, this.lon, [this.time]);
  Map<String, dynamic> toJson() =>
      {'a': lat, 'o': lon, if (time != null) 't': time!.toIso8601String()};
  factory TrackPoint.fromJson(Map<String, dynamic> j) => TrackPoint(
      (j['a'] as num).toDouble(),
      (j['o'] as num).toDouble(),
      j['t'] == null ? null : DateTime.parse(j['t']));
}

class Track {
  final String id;
  final String name;
  final String author; // quién la grabó (lo escribe el conductor)
  final DateTime importedAt;
  final List<TrackPoint> points;

  /// Línea con la que se compara (clave del índice). Null en rutas antiguas.
  final String? lineKey;
  Track({
    required this.id,
    required this.name,
    required this.author,
    required this.importedAt,
    required this.points,
    this.lineKey,
  });

  /// Fecha de grabación: la del primer punto con hora, si la hay.
  DateTime? get recordedAt {
    for (final p in points) {
      if (p.time != null) return p.time;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'author': author,
        'importedAt': importedAt.toIso8601String(),
        'points': points.map((p) => p.toJson()).toList(),
        if (lineKey != null) 'lineKey': lineKey,
      };
  factory Track.fromJson(Map<String, dynamic> j) => Track(
        id: j['id'],
        name: j['name'] ?? '',
        author: j['author'] ?? '',
        importedAt: DateTime.parse(j['importedAt']),
        points: [for (final p in j['points']) TrackPoint.fromJson(p)],
        lineKey: j['lineKey'],
      );
}

/// Lee un GPX (el que exporta Wikiloc, o cualquier otra app) y devuelve los
/// puntos de traza (`trkpt`) o, si no hay, los de ruta (`rtept`).
/// Elimina puntos a menos de [minSpacingM] del anterior para ahorrar espacio.
({String name, List<TrackPoint> points}) parseGpx(String xmlText,
    {double minSpacingM = 8}) {
  final doc = XmlDocument.parse(xmlText);
  String name = '';
  final nameEl = doc.findAllElements('name').firstOrNull;
  if (nameEl != null) name = nameEl.innerText.trim();

  var els = doc.findAllElements('trkpt').toList();
  if (els.isEmpty) els = doc.findAllElements('rtept').toList();
  final pts = <TrackPoint>[];
  for (final e in els) {
    final lat = double.tryParse(e.getAttribute('lat') ?? '');
    final lon = double.tryParse(e.getAttribute('lon') ?? '');
    if (lat == null || lon == null) continue;
    final tEl = e.findElements('time').firstOrNull;
    final t = tEl == null ? null : DateTime.tryParse(tEl.innerText.trim());
    if (pts.isNotEmpty &&
        distanceM(pts.last.lat, pts.last.lon, lat, lon) < minSpacingM) {
      continue;
    }
    pts.add(TrackPoint(lat, lon, t));
  }
  return (name: name, points: pts);
}

/// Tramo continuo de la grabación que se separa del recorrido oficial.
class OffRouteSegment {
  final int from, to; // índices en track.points
  final double lengthM;
  final double maxDistanceM;
  OffRouteSegment(this.from, this.to, this.lengthM, this.maxDistanceM);
}

/// Hora a la que la grabación pasa junto a una parada.
class StopPassage {
  final String stopId;
  final DateTime time;
  StopPassage(this.stopId, this.time);
}

class TrackComparison {
  /// % de puntos de la grabación que caen sobre el trazado oficial.
  final double onRoutePct;

  /// % del trazado oficial que la grabación cubre.
  final double coveragePct;

  /// Tramos donde la grabación va por otro sitio (desvío, recorrido antiguo,
  /// o error de GPS). Sólo los de más de [minSegmentM].
  final List<OffRouteSegment> offRoute;

  /// Paso por las paradas del patrón, en orden, con la hora de la grabación.
  final List<StopPassage> passages;

  /// Patrón con el que más coincide.
  final PatternData? pattern;

  TrackComparison({
    required this.onRoutePct,
    required this.coveragePct,
    required this.offRoute,
    required this.passages,
    required this.pattern,
  });
}

/// Compara una grabación con los recorridos oficiales de la línea.
TrackComparison compareTrack(Track track, LineData line,
    {double toleranceM = 35, double minSegmentM = 120, double stopRadiusM = 40}) {
  final pts = track.points;
  // Elegir el patrón que más puntos explica.
  PatternData? best;
  var bestOn = -1;
  List<double> bestDist = const [];
  for (final p in line.patterns) {
    final path = routePathOf(p, line.stopById);
    final d = [for (final t in pts) path.effectiveDistance(t.lat, t.lon)];
    final on = d.where((x) => x <= toleranceM).length;
    if (on > bestOn) {
      bestOn = on;
      best = p;
      bestDist = d;
    }
  }
  if (best == null || pts.isEmpty) {
    return TrackComparison(
        onRoutePct: 0, coveragePct: 0, offRoute: [], passages: [], pattern: best);
  }

  // Tramos fuera de ruta.
  final segs = <OffRouteSegment>[];
  int? start;
  for (var i = 0; i <= pts.length; i++) {
    final off = i < pts.length && bestDist[i] > toleranceM;
    if (off && start == null) start = i;
    if (!off && start != null) {
      var len = 0.0, maxD = 0.0;
      for (var k = start; k < i; k++) {
        if (k > start) {
          len += distanceM(pts[k - 1].lat, pts[k - 1].lon, pts[k].lat, pts[k].lon);
        }
        if (bestDist[k] > maxD) maxD = bestDist[k];
      }
      if (len >= minSegmentM) segs.add(OffRouteSegment(start, i - 1, len, maxD));
      start = null;
    }
  }

  // Cobertura del trazado oficial.
  final trackLine = [for (final t in pts) [t.lat, t.lon]];
  // Puntos del recorrido cada ~25 m; en tramos sin trazado oficial (rectas
  // entre paradas) sólo cuentan las paradas, con más margen.
  final path = routePathOf(best, line.stopById);
  final check = <(List<double>, double)>[];
  for (final pc in path.pieces) {
    if (!pc.official) {
      check.add((pc.points.first, toleranceM + 170));
      continue;
    }
    for (var i = 0; i < pc.points.length - 1; i++) {
      final a = pc.points[i], b = pc.points[i + 1];
      final n = (distanceM(a[0], a[1], b[0], b[1]) / 25).ceil().clamp(1, 1000);
      for (var j = 0; j < n; j++) {
        check.add(([a[0] + (b[0] - a[0]) * j / n, a[1] + (b[1] - a[1]) * j / n], toleranceM));
      }
    }
  }
  var covered = 0;
  for (final (q, tol) in check) {
    if (distanceToPolylineM(q[0], q[1], trackLine) <= tol) covered++;
  }

  // Paso por paradas (la grabación avanza; buscamos cada parada en orden).
  final passages = <StopPassage>[];
  var from = 0;
  for (final sid in best.stops) {
    final st = line.stopById[sid];
    if (st == null) continue;
    int? hit;
    var hitD = double.infinity;
    for (var i = from; i < pts.length; i++) {
      final d = distanceM(st.lat, st.lon, pts[i].lat, pts[i].lon);
      if (d <= stopRadiusM && d < hitD) {
        hit = i;
        hitD = d;
      } else if (hit != null && d > stopRadiusM * 3) {
        break; // ya nos alejamos de la parada
      }
    }
    if (hit != null) {
      if (pts[hit].time != null) passages.add(StopPassage(sid, pts[hit].time!));
      from = hit;
    }
  }

  return TrackComparison(
    onRoutePct: 100 * bestOn / pts.length,
    coveragePct: check.isEmpty ? 0 : 100 * covered / check.length,
    offRoute: segs,
    passages: passages,
    pattern: best,
  );
}
