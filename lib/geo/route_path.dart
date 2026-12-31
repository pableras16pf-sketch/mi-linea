import 'dart:math' as math;

import '../model/line.dart';
import 'geo.dart';

/// Un trozo del recorrido para pintar: [official] = sale del trazado del CRTM;
/// si no, es una línea recta entre paradas porque el trazado oficial no pasa
/// por ellas (el CRTM publica algunos trazados incompletos).
class PathPiece {
  final List<List<double>> points;
  final bool official;
  PathPiece(this.points, this.official);
}

/// Recorrido de un patrón listo para pintar, comparar y seguir por GPS.
class RoutePath {
  final List<PathPiece> pieces;

  /// Todo el recorrido seguido, de la primera a la última parada.
  final List<List<double>> points;

  /// Distancia acumulada (m) en cada punto de [points].
  final List<double> along;

  /// Posición (m desde el inicio) de cada parada del patrón.
  final List<double> stopAlong;

  RoutePath._(this.pieces, this.points, this.along, this.stopAlong);

  double get lengthM => along.isEmpty ? 0 : along.last;

  /// % del recorrido que no tiene trazado oficial.
  double get approxPct {
    if (lengthM == 0) return 0;
    var a = 0.0;
    for (final p in pieces.where((p) => !p.official)) {
      a += _len(p.points);
    }
    return 100 * a / lengthM;
  }

  bool get hasApprox => pieces.any((p) => !p.official);

  /// Distancia "efectiva" de un punto al recorrido: a los tramos rectos
  /// (sin trazado oficial) se les da [approxSlackM] metros de margen, porque
  /// la calle real puede ir bastante separada de la recta.
  double effectiveDistance(double lat, double lon, {double approxSlackM = 170}) {
    var best = double.infinity;
    for (final p in pieces) {
      var d = distanceToPolylineM(lat, lon, p.points);
      if (!p.official) d = math.max(0, d - approxSlackM);
      if (d < best) best = d;
    }
    return best;
  }

  /// Proyecta un punto sobre el recorrido: (metros desde el inicio, distancia
  /// al recorrido). Si se da [near], busca sólo entre [near]-300 m y [near]+3 km
  /// para no saltar a otra pasada por la misma calle (ida y vuelta, lazos).
  (double, double) project(double lat, double lon, {double? near}) {
    var bestD = double.infinity, bestA = 0.0;
    for (var i = 0; i < points.length - 1; i++) {
      if (near != null && (along[i + 1] < near - 300 || along[i] > near + 3000)) continue;
      final a = points[i], b = points[i + 1];
      final (d, t) = projectToSegment(lat, lon, a[0], a[1], b[0], b[1]);
      if (d < bestD) {
        bestD = d;
        bestA = along[i] + t * (along[i + 1] - along[i]);
      }
    }
    return (bestA, bestD);
  }

  /// Proyecciones del punto sobre cada tramo del recorrido que quede a menos
  /// de [maxD] m: (metros desde el inicio, distancia). Ida y vuelta por la
  /// misma calle, lazos y ramales dan proyecciones en varias zonas.
  List<(double, double)> candidates(double lat, double lon, double maxD) {
    final out = <(double, double)>[];
    for (var i = 0; i < points.length - 1; i++) {
      final a = points[i], b = points[i + 1];
      final (d, t) = projectToSegment(lat, lon, a[0], a[1], b[0], b[1]);
      if (d <= maxD) out.add((along[i] + t * (along[i + 1] - along[i]), d));
    }
    return out;
  }

  /// Punto del recorrido a [a] metros del inicio.
  List<double> pointAt(double a) {
    if (points.isEmpty) return const [0, 0];
    if (a <= 0) return points.first;
    if (a >= lengthM) return points.last;
    var lo = 0, hi = along.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (along[mid] <= a) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final seg = along[hi] - along[lo];
    final t = seg == 0 ? 0.0 : (a - along[lo]) / seg;
    final p = points[lo], q = points[hi];
    return [p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t];
  }

  /// Rumbo del recorrido (radianes desde el norte) en [a] metros.
  double bearingAt(double a) {
    final p = pointAt(a - 10), q = pointAt(a + 30);
    return bearing(p, q);
  }

  /// Trozo del recorrido entre [from] y [to] metros.
  List<List<double>> slice(double from, double to) {
    final out = <List<double>>[pointAt(from)];
    for (var i = 0; i < points.length; i++) {
      if (along[i] > from && along[i] < to) out.add(points[i]);
    }
    out.add(pointAt(to));
    return out;
  }

  List<Turn>? _turns;

  /// Giros del recorrido, calculados por el cambio de rumbo (sin nombres de
  /// calle: el GTFS no los trae). En las rotondas pueden salir varios.
  List<Turn> get turns => _turns ??= _findTurns();

  List<Turn> _findTurns() {
    final cands = <(double, double)>[];
    for (var a = 30.0; a < lengthM - 30; a += 8) {
      final b1 = bearing(pointAt(a - 25), pointAt(a));
      final b2 = bearing(pointAt(a), pointAt(a + 25));
      var d = (b2 - b1) * 180 / math.pi;
      while (d > 180) {
        d -= 360;
      }
      while (d < -180) {
        d += 360;
      }
      if (d.abs() >= 40) cands.add((a, d));
    }
    final out = <Turn>[];
    for (final (a, d) in cands) {
      if (out.isNotEmpty && a - out.last.alongM < 35 && out.last.degrees.sign == d.sign) {
        if (d.abs() > out.last.degrees.abs()) out[out.length - 1] = Turn(a, d);
      } else {
        out.add(Turn(a, d));
      }
    }
    // Dos giros contrarios muy seguidos que casi se anulan: quiebro de carril
    // o curva en S, no un giro.
    for (var i = out.length - 2; i >= 0; i--) {
      final a = out[i], b = out[i + 1];
      if (b.alongM - a.alongM < 60 && a.degrees.sign != b.degrees.sign && (a.degrees + b.degrees).abs() < 35) {
        out.removeRange(i, i + 2);
        i--;
      }
    }
    // Rotondas: en vez de los quiebros de dentro, el giro que hace en total.
    for (final t in _ringTurns()) {
      out.removeWhere((x) => x.alongM > t.alongM - 40 && x.alongM < t.endM + 40);
      out.add(t);
    }
    return out..sort((a, b) => a.alongM.compareTo(b.alongM));
  }

  /// Giros a la izquierda dando la vuelta a una rotonda: el trazado se abre
  /// primero a la derecha y luego gira a la izquierda de forma continua. El
  /// CRTM no dice dónde hay rotondas, así que sólo se da el giro total.
  List<Turn> _ringTurns() {
    const step = 10.0;
    final h = <double>[]; // rumbo cada 10 m, en grados y sin saltos de 360
    for (var a = 15.0; a < lengthM - 15; a += step) {
      var b = bearing(pointAt(a - 12), pointAt(a + 12)) * 180 / math.pi;
      if (h.isNotEmpty) b += ((h.last - b) / 360).round() * 360;
      h.add(b);
    }
    final out = <Turn>[];
    for (var i = 1; i < h.length - 1; i++) {
      // [i]: donde más abierto a la derecha va, antes de girar a la izquierda.
      if (h[i] < h[i - 1] || h[i] <= h[i + 1]) continue;
      var s = i; // dónde empieza a abrirse
      for (var k = i - 1; k >= 0 && k >= i - 9; k--) {
        if (h[k] < h[s] - 1) s = k;
      }
      final open = h[i] - h[s];
      if (open < 20 || open > 75) continue;
      var e = i; // dónde deja de girar a la izquierda
      while (e + 1 < h.length && (h[e + 1] < h[e] - 2 || (e + 2 < h.length && h[e + 2] < h[e] - 4))) {
        e++;
      }
      final left = h[i] - h[e];
      if (left < 60 || e - i > 25) continue;
      // Rumbo ya fuera, pasado el posible quiebro de la salida.
      final after = h[math.min(e + 5, h.length - 1)];
      final net = (after - h[e]).abs() < 60 ? after - h[s] : h[e] - h[s];
      if (net > -40) continue; // sigue más o menos recto
      out.add(Turn(15 + i * step, net, endM: 15 + e * step));
      i = e;
    }
    return out;
  }

  /// Flechas de sentido: (lat, lon, rumbo en radianes desde el norte).
  List<(double, double, double)> arrows({double? everyM, double fromM = 0, double toM = double.infinity}) {
    final step = everyM ?? math.max(250.0, lengthM / 40);
    final out = <(double, double, double)>[];
    // Anclado a múltiplos de [step]: las flechas no "resbalan" al avanzar.
    var next = ((fromM / step).floor() + 0.5) * step;
    if (next < fromM) next += step;
    for (var i = 0; i < points.length - 1 && lengthM > 0; i++) {
      if (along[i + 1] < next) continue;
      if (next > toM) break;
      while (next <= along[i + 1] && next <= toM) {
        final seg = along[i + 1] - along[i];
        if (seg <= 0) break;
        final t = (next - along[i]) / seg;
        final a = points[i], b = points[i + 1];
        out.add((a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, bearing(a, b)));
        next += step;
      }
    }
    return out;
  }
}

/// Un giro del recorrido: dónde y cuántos grados (positivo = derecha).
class Turn {
  final double alongM;
  final double degrees;

  /// Dónde acaba (en una rotonda, la salida; en un cruce, el mismo punto).
  final double endM;
  Turn(this.alongM, this.degrees, {double? endM}) : endM = endM ?? alongM;
  bool get _wide => endM > alongM;
  bool get right => degrees > 0;
  bool get sharp => degrees.abs() >= (_wide ? 150 : 110);
  String get text => _wide && sharp
      ? 'cambia de sentido'
      : sharp
      ? 'giro muy cerrado a la ${right ? 'derecha' : 'izquierda'}'
      : 'gira a la ${right ? 'derecha' : 'izquierda'}';
}

double bearing(List<double> a, List<double> b) {
  final dy = b[0] - a[0];
  final dx = (b[1] - a[1]) * math.cos(a[0] * math.pi / 180);
  return math.atan2(dx, dy);
}

double _len(List<List<double>> pts) {
  var l = 0.0;
  for (var i = 1; i < pts.length; i++) {
    l += distanceM(pts[i - 1][0], pts[i - 1][1], pts[i][0], pts[i][1]);
  }
  return l;
}

final _cache = Expando<RoutePath>();

/// Recorrido de [p], calculado una vez y guardado.
RoutePath routePathOf(PatternData p, Map<String, StopData> stopById) =>
    _cache[p] ??= buildRoutePath(p, stopById);

/// Junta el trazado oficial con las paradas: entre dos paradas usa el trozo
/// del trazado que las une; si el trazado no pasa por alguna de las dos (a más
/// de [anchorM]), las une en línea recta y lo marca como aproximado.
RoutePath buildRoutePath(PatternData p, Map<String, StopData> stopById, {double anchorM = 60}) {
  final shape = p.shape;
  final stops = [for (final id in p.stops) if (stopById[id] != null) stopById[id]!];

  // Anclar cada parada a un tramo del trazado (índice del segmento y punto
  // proyectado), avanzando siempre hacia delante. Si el trazado pasa varias
  // veces cerca (ida y vuelta por la misma calle), se elige el conjunto de
  // pasadas que mejor encaja: la parada queda a la derecha de la marcha, y el
  // trazado se usa entero, de la primera parada a la última.
  final seg = List<int?>.filled(stops.length, null);
  final proj = List<List<double>?>.filled(stops.length, null);
  final cum = <double>[0];
  for (var i = 1; i < shape.length; i++) {
    cum.add(cum.last + distanceM(shape[i - 1][0], shape[i - 1][1], shape[i][0], shape[i][1]));
  }
  final passes = <List<_Pass>>[]; // de cada parada anclada
  final anchored = <int>[];
  for (var s = 0; s < stops.length; s++) {
    final st = stops[s];
    final found = <_Pass>[];
    for (var i = 0; i < shape.length - 1; i++) {
      final a = shape[i], b = shape[i + 1];
      final d = distanceToSegmentM(st.lat, st.lon, a[0], a[1], b[0], b[1]);
      if (d > anchorM) continue;
      final q = _projectOnSegment(st.lat, st.lon, a, b);
      final k = math.cos(st.lat * math.pi / 180);
      final cross = (b[1] - a[1]) * k * (st.lat - a[0]) - (b[0] - a[0]) * (st.lon - a[1]) * k;
      var cost = d;
      if (d > 4 && cross > 0) cost += 25; // a la izquierda de la marcha
      final along = cum[i] + distanceM(a[0], a[1], q[0], q[1]);
      if (s == 0) cost += math.min(along, 1000) * 0.2;
      if (s == stops.length - 1) cost += math.min(cum.last - along, 1000) * 0.2;
      found.add(_Pass(i, along, q, cost));
    }
    if (found.isEmpty) continue;
    if (passes.isNotEmpty) {
      final prevStop = stops[anchored.last];
      final far = anchored.last == s - 1
          ? distanceM(prevStop.lat, prevStop.lon, st.lat, st.lon) * 4 + 800
          : double.infinity;
      for (final c in found) {
        for (final b in passes.last) {
          if (b.along > c.along + 0.01 || b.total == double.infinity) continue;
          final t = b.total + c.cost + (c.along - b.along > far ? 200 + (c.along - b.along - far) * 0.1 : 0);
          if (t < c.total) {
            c.total = t;
            c.back = b;
          }
        }
      }
      // Ninguna pasada por delante de la anterior: esta parada queda sin anclar.
      if (found.every((c) => c.total == double.infinity)) continue;
    } else {
      for (final c in found) {
        c.total = c.cost;
      }
    }
    passes.add(found);
    anchored.add(s);
  }
  if (passes.isNotEmpty) {
    _Pass? c = passes.last.reduce((x, y) => x.total <= y.total ? x : y);
    for (var n = anchored.length - 1; n >= 0 && c != null; n--, c = c.back) {
      seg[anchored[n]] = c.seg;
      proj[anchored[n]] = c.point;
    }
  }

  final pieces = <PathPiece>[];
  final pts = <List<double>>[];
  final stopIdx = <int>[0];
  void add(List<List<double>> piece, bool official) {
    if (pieces.isNotEmpty && pieces.last.official == official) {
      pieces.last.points.addAll(piece.skip(1));
    } else {
      pieces.add(PathPiece([for (final q in piece) [q[0], q[1]]], official));
    }
    pts.addAll(pts.isEmpty ? piece : piece.skip(1));
  }

  for (var s = 0; s < stops.length - 1; s++) {
    final a = stops[s], b = stops[s + 1];
    final ia = seg[s], ib = seg[s + 1];
    final straight = distanceM(a.lat, a.lon, b.lat, b.lon);
    List<List<double>>? slice;
    if (ia != null && ib != null && ib >= ia) {
      slice = [proj[s]!, ...shape.sublist(ia + 1, ib + 1), proj[s + 1]!];
      if (ib == ia) slice = [proj[s]!, proj[s + 1]!];
      if (_len(slice) > straight * 4 + 800) slice = null;
    }
    add(
        slice ??
            [
              [a.lat, a.lon],
              [b.lat, b.lon]
            ],
        slice != null);
    stopIdx.add(pts.length - 1);
  }
  if (pts.isEmpty && shape.length >= 2) add(shape, true);

  final along = <double>[];
  for (var i = 0; i < pts.length; i++) {
    along.add(i == 0 ? 0 : along[i - 1] + distanceM(pts[i - 1][0], pts[i - 1][1], pts[i][0], pts[i][1]));
  }
  final r0 = RoutePath._(pieces, pts, along, [
    for (var s = 0; s < stops.length; s++)
      along.isEmpty ? 0.0 : along[stopIdx.length > s ? stopIdx[s] : along.length - 1]
  ]);
  return r0;
}

/// Una pasada del trazado cerca de una parada.
class _Pass {
  final int seg;
  final double along;
  final List<double> point;
  final double cost;
  double total = double.infinity; // coste desde la primera parada
  _Pass? back;
  _Pass(this.seg, this.along, this.point, this.cost);
}

List<double> _projectOnSegment(double lat, double lon, List<double> a, List<double> b) {
  final k = math.cos(lat * math.pi / 180);
  final dx = (b[1] - a[1]) * k, dy = b[0] - a[0];
  final len2 = dx * dx + dy * dy;
  final t = len2 == 0 ? 0.0 : (((lon - a[1]) * k * dx + (lat - a[0]) * dy) / len2).clamp(0.0, 1.0);
  return [a[0] + dy * t, a[1] + (b[1] - a[1]) * t];
}
