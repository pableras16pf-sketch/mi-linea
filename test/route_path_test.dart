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

  test('giros: una L a la derecha y otra a la izquierda; una recta no tiene giros', () {
    // Norte 500 m, luego este 500 m (derecha), luego norte 500 m (izquierda).
    const d = 0.0045; // ~500 m en latitud
    const e = 0.0059; // ~500 m en longitud a 40°
    final stops = {
      'a': StopData(id: 'a', code: '', name: 'A', lat: 40.30, lon: -3.73),
      'b': StopData(id: 'b', code: '', name: 'B', lat: 40.30 + d, lon: -3.73 + e),
      'c': StopData(id: 'c', code: '', name: 'C', lat: 40.30 + 2 * d, lon: -3.73 + e),
    };
    final shape = [
      [40.30, -3.73],
      [40.30 + d, -3.73],
      [40.30 + d, -3.73 + e],
      [40.30 + 2 * d, -3.73 + e],
    ];
    final r = buildRoutePath(
        PatternData(id: 'p', name: '', shapeId: 's', shape: shape, stops: ['a', 'b', 'c']), stops);
    expect(r.turns.length, 2);
    expect(r.turns[0].right, isTrue);
    expect(r.turns[1].right, isFalse);
    expect(r.turns[0].alongM, closeTo(500, 30));
    expect(r.turns[1].alongM, closeTo(1000, 30));

    final g = LiveGuide(r);
    final f = g.update(40.30 + d * 0.8, -3.73); // a 100 m del primer giro
    expect(f.nextTurn!.right, isTrue);
    expect(f.toTurnM!, closeTo(100, 30));

    final straight = buildRoutePath(
        PatternData(id: 'q', name: '', shapeId: 's', shape: shape.sublist(0, 2), stops: ['a']), {'a': stops['a']!});
    expect(straight.turns, isEmpty);
  });

  test('flechas: en el tramo pedido y fijas al avanzar', () {
    final l = readLine('446');
    final r = buildRoutePath(l.patterns.first, l.stopById);
    final a1 = r.arrows(everyM: 200, fromM: 1000, toM: 3000);
    for (final (la, lo, _) in a1) {
      final (along, _) = r.project(la, lo);
      expect(along, inInclusiveRange(990, 3010));
    }
    // Al avanzar 50 m, las flechas que quedan son las mismas (no resbalan).
    final a2 = r.arrows(everyM: 200, fromM: 1050, toM: 3000);
    expect(a2.first.$1, closeTo(a1.firstWhere((x) => r.project(x.$1, x.$2).$1 > 1050).$1, 1e-9));
  });
}
