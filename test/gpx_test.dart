import 'package:flutter_test/flutter_test.dart';
import 'package:linea_conductor/geo/geo.dart';
import 'package:linea_conductor/geo/gpx.dart';
import 'package:linea_conductor/model/line.dart';

/// Línea recta de oeste a este (~1,7 km) con 3 paradas.
LineData straightLine() => LineData(
      meta: LineMeta(publisher: '', feedVersion: '', generatedAt: '', sourceUrl: ''),
      routeId: 'R',
      shortName: 'T',
      longName: '',
      color: '',
      stops: [
        StopData(id: 'A', code: '', name: 'A', lat: 40.30, lon: -3.74),
        StopData(id: 'B', code: '', name: 'B', lat: 40.30, lon: -3.73),
        StopData(id: 'C', code: '', name: 'C', lat: 40.30, lon: -3.72),
      ],
      patterns: [
        PatternData(id: 'p1', name: 'recta', shapeId: 's', stops: ['A', 'B', 'C'], shape: [
          [40.30, -3.74],
          [40.30, -3.72]
        ]),
      ],
      services: [],
      trips: [
        TripData(id: 't', service: 'x', pattern: 'p1', headsign: '', times: [0, 300, 600])
      ],
    );

String gpxFor(List<(double, double)> pts, DateTime start, {int secsPerPt = 10}) {
  final b = StringBuffer('<?xml version="1.0"?><gpx version="1.1" creator="test">'
      '<trk><name>Pi2 mañana</name><trkseg>');
  for (var i = 0; i < pts.length; i++) {
    final t = start.add(Duration(seconds: i * secsPerPt)).toUtc().toIso8601String();
    b.write('<trkpt lat="${pts[i].$1}" lon="${pts[i].$2}"><time>$t</time></trkpt>');
  }
  b.write('</trkseg></trk></gpx>');
  return b.toString();
}

void main() {
  test('distancias básicas', () {
    // 0,01º de longitud a 40,3º N ≈ 848 m
    expect(distanceM(40.3, -3.74, 40.3, -3.73), closeTo(848, 5));
    expect(distanceToSegmentM(40.3005, -3.735, 40.30, -3.74, 40.30, -3.72), closeTo(55.6, 2));
  });

  test('lee GPX de Wikiloc (trkpt con hora) y descarta puntos repetidos', () {
    final g = gpxFor([(40.3, -3.74), (40.3, -3.74), (40.3, -3.739)], DateTime.utc(2024, 3, 1, 7));
    final r = parseGpx(g);
    expect(r.name, 'Pi2 mañana');
    expect(r.points.length, 2);
    expect(r.points.first.time, DateTime.utc(2024, 3, 1, 7));
  });

  test('detecta un desvío y calcula tiempos entre paradas', () {
    // Recorrido por la recta, pero entre -3.735 y -3.731 se va 300 m al norte.
    final pts = <(double, double)>[];
    for (var lon = -3.7400; lon <= -3.7200 + 1e-9; lon += 0.0005) {
      final detour = lon > -3.7355 && lon < -3.7315;
      pts.add((detour ? 40.3027 : 40.30, double.parse(lon.toStringAsFixed(4))));
    }
    final parsed = parseGpx(gpxFor(pts, DateTime.utc(2024, 3, 1, 7)), minSpacingM: 0);
    final track = Track(
        id: '1', name: 'x', author: '', importedAt: DateTime(2024), points: parsed.points);
    final cmp = compareTrack(track, straightLine());

    expect(cmp.pattern!.id, 'p1');
    expect(cmp.offRoute.length, 1);
    expect(cmp.offRoute.first.maxDistanceM, closeTo(300, 10));
    expect(cmp.onRoutePct, lessThan(100));
    expect(cmp.coveragePct, greaterThan(70));
    expect(cmp.passages.map((p) => p.stopId), ['A', 'B', 'C']);
    // 20 puntos de A a B a 10 s cada uno = 200 s
    expect(cmp.passages[1].time.difference(cmp.passages[0].time).inSeconds, 200);
  });

  test('ruta grabada idéntica: 100 % y sin desvíos', () {
    final pts = [for (var i = 0; i <= 40; i++) (40.30, -3.74 + i * 0.0005)];
    final parsed = parseGpx(gpxFor(pts, DateTime.utc(2025, 1, 1)), minSpacingM: 0);
    final cmp = compareTrack(
        Track(id: '1', name: '', author: '', importedAt: DateTime(2025), points: parsed.points),
        straightLine());
    expect(cmp.onRoutePct, 100);
    expect(cmp.offRoute, isEmpty);
  });
}
