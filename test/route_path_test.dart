import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:linea_conductor/geo/live.dart';
import 'package:linea_conductor/geo/route_path.dart';
import 'package:linea_conductor/model/line.dart';

LineData readLine(String key) =>
    LineData.fromJson(jsonDecode(File('assets/lines/$key.json').readAsStringSync()));

void main() {
  test('trazado incompleto del CRTM (Pi2 Carpetania): se completa en discontinuo', () {
    final l = readLine('PI2');
    final p = l.patterns.firstWhere((p) => p.stops.length == 27);
    final r = buildRoutePath(p, l.stopById);
    expect(r.hasApprox, isTrue);
    expect(r.pieces.any((x) => x.official), isTrue);
    // El recorrido pasa por todas las paradas.
    for (final id in p.stops) {
      final s = l.stopById[id]!;
      expect(r.effectiveDistance(s.lat, s.lon, approxSlackM: 0), lessThan(60), reason: s.name);
    }
  });

  test('todas las demás variantes tienen trazado oficial completo y paradas en orden', () {
    for (final f in Directory('assets/lines').listSync().whereType<File>()) {
      if (f.path.endsWith('index.json')) continue;
      final l = LineData.fromJson(jsonDecode(f.readAsStringSync()));
      for (final p in l.patterns) {
        final r = buildRoutePath(p, l.stopById);
        for (var i = 1; i < r.stopAlong.length; i++) {
          expect(r.stopAlong[i], greaterThanOrEqualTo(r.stopAlong[i - 1]), reason: '${l.shortName} ${p.id}');
        }
        if (!(l.shortName == 'PI2' && p.stops.length == 27)) {
          expect(r.approxPct, lessThan(2), reason: '${l.shortName} ${p.id}');
        }
      }
    }
  });

  test('las flechas siguen el sentido de la marcha', () {
    final l = readLine('446');
    final r = buildRoutePath(l.patterns.first, l.stopById);
    final a = r.arrows();
    expect(a.length, greaterThan(10));
    for (final (lat, lon, rad) in a) {
      final (along, off) = r.project(lat, lon);
      expect(off, lessThan(1));
      // un poco más adelante en el sentido de la flecha, el recorrido avanza
      final (along2, _) = r.project(lat + 0.0002 * math.cos(rad), lon + 0.0002 * math.sin(rad) / 0.76, near: along);
      expect(along2, greaterThan(along - 5));
    }
  });

  test('guía GPS: próxima parada y distancia, avanzando por el recorrido', () {
    final l = readLine('446');
    final p = l.patterns.first;
    final r = buildRoutePath(p, l.stopById);
    final g = LiveGuide(r);
    int? lastNext = 0;
    for (var i = 0; i < r.points.length; i += 3) {
      final f = g.update(r.points[i][0], r.points[i][1]);
      expect(f.offM, lessThan(2));
      if (f.nextStop != null && lastNext != null) {
        expect(f.nextStop, greaterThanOrEqualTo(lastNext)); // nunca vuelve atrás
      }
      lastNext = f.nextStop;
    }
    // Justo en la tercera parada: es la próxima y está a 0 m.
    final s = l.stopById[p.stops[2]]!;
    final g2 = LiveGuide(r);
    final f = g2.update(s.lat, s.lon);
    expect(f.nextStop, 2);
    expect(f.toNextM!, lessThan(30));
  });
}

