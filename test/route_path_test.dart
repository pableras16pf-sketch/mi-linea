import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:linea_conductor/geo/live.dart';
import 'package:linea_conductor/geo/route_path.dart';
import 'package:linea_conductor/gtfs/shape_fixes.dart';
import 'package:linea_conductor/model/line.dart';

LineData readLine(String key) =>
    LineData.fromJson(jsonDecode(File('assets/lines/$key.json').readAsStringSync()));

LiveGuide guideOf(PatternData p, LineData l, RoutePath r) =>
    LiveGuide(r, arriveM: LiveGuide.arrivalM(r, [for (final id in p.stops) l.stopById[id]!.name]));

void main() {
  test('Pi2 Los Gavilanes: sin tramos discontinuos y pasa por todas las paradas', () {
    final l = readLine('PI2');
    final p = l.patterns.firstWhere((p) => p.stops.length == 27);
    final r = buildRoutePath(p, l.stopById);
    expect(r.hasApprox, isFalse);
    expect(r.pieces.any((x) => x.official), isTrue);
    // El recorrido pasa por todas las paradas.
    for (final id in p.stops) {
      final s = l.stopById[id]!;
      expect(r.effectiveDistance(s.lat, s.lon, approxSlackM: 0), lessThan(60), reason: s.name);
    }
  });

  test('todas las variantes tienen trazado oficial completo y paradas en orden', () {
    for (final f in Directory('assets/lines').listSync().whereType<File>()) {
      if (f.path.endsWith('index.json')) continue;
      final l = LineData.fromJson(jsonDecode(f.readAsStringSync()));
      for (final p in l.patterns) {
        final r = buildRoutePath(p, l.stopById);
        for (var i = 1; i < r.stopAlong.length; i++) {
          expect(r.stopAlong[i], greaterThanOrEqualTo(r.stopAlong[i - 1]), reason: '${l.shortName} ${p.id}');
        }
        expect(r.hasApprox, isFalse, reason: '${l.shortName} ${p.id}');
      }
    }
  });

  test('las flechas siguen el sentido de la marcha', () {
    final l = readLine('446');
    final r = buildRoutePath(l.patterns.first, l.stopById);
    final a = r.arrows();
    expect(a.length, greaterThan(10));
    for (final (lat, lon, rad) in a) {
      // alguna de las pasadas por ese punto va en el sentido de la flecha
      final ok = r.candidates(lat, lon, 1).any((c) => math.cos(r.bearingAt(c.$1) - rad) > 0.5);
      expect(ok, isTrue, reason: '$lat,$lon');
    }
  });

  test('guía GPS: próxima parada y distancia, avanzando por el recorrido', () {
    final l = readLine('446');
    final p = l.patterns.first;
    final r = buildRoutePath(p, l.stopById);
    final g = LiveGuide(r);
    int? lastNext = 0;
    var t = DateTime(2027);
    for (var i = 0; i < r.points.length; i += 3) {
      // Hora de cada lectura como si fuera a 36 km/h.
      if (i >= 3) t = t.add(Duration(milliseconds: ((r.along[i] - r.along[i - 3]) * 100).round() + 1));
      final f = g.update(r.points[i][0], r.points[i][1], speed: 10, time: t);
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

  // Recorre cada variante de las 39 líneas como un autobús (10 m por segundo,
  // con ruido de GPS de ±8 m), con y sin rumbo del GPS: la guía no puede
  // equivocarse de pasada en más de 50 m ni avisar de sentido contrario.
  test('guía: todas las variantes, sin saltos de pasada ni falsos sentidos contrarios', () {
    final idx = jsonDecode(File('assets/lines/index.json').readAsStringSync()) as List;
    final rnd = math.Random(7);
    final fails = <String>[];
    for (final e in idx) {
      final l = readLine(e['key']);
      for (final p in l.patterns) {
        final r = buildRoutePath(p, l.stopById);
        for (final withHeading in [true, false]) {
          final g = LiveGuide(r);
          var t = DateTime(2027, 1, 11, 8);
          final step = withHeading ? 10.0 : 4.0;
          for (var a = 0.0; a <= r.lengthM; a += step) {
            final pt = r.pointAt(a);
            final n = (rnd.nextDouble() - 0.5) * 16 / 111320;
            final f = g.update(pt[0] + n, pt[1] + n,
                heading: withHeading ? (r.bearingAt(a) * 180 / math.pi + 360) % 360 : null,
                speed: withHeading ? 10 : 3,
                time: t);
            t = t.add(const Duration(seconds: 1));
            if (f.confirming) continue;
            // En un circular, los últimos metros y el principio son el mismo sitio.
            var err = (f.alongM - a).abs();
            if (p.stops.first == p.stops.last) err = math.min(err, r.lengthM - err);
            // La primera lectura, parado en cabecera, puede caer en la pasada de al lado.
            if ((err > 75 && a > 60) || f.wrongWay) {
              fails.add('${e['key']} ${p.id} rumbo=$withHeading en ${a.round()} m: '
                  'estimado ${f.alongM.round()} m, contrario=${f.wrongWay}');
              break;
            }
          }
        }
      }
    }
    expect(fails, isEmpty);
  });

  test('guía: avisa si va en sentido contrario y no anuncia parada', () {
    final l = readLine('446');
    final r = buildRoutePath(l.patterns.first, l.stopById);
    final g = LiveGuide(r);
    var t = DateTime(2027);
    LiveFix? f;
    for (var a = r.lengthM * 0.6; a > r.lengthM * 0.3; a -= 10) {
      final pt = r.pointAt(a);
      f = g.update(pt[0], pt[1], heading: (r.bearingAt(a) * 180 / math.pi + 180 + 360) % 360, speed: 10, time: t);
      t = t.add(const Duration(seconds: 1));
      if (f.wrongWay) break;
    }
    expect(f!.wrongWay, isTrue);
    // Sin rumbo del GPS también, al retroceder unos 150 m por el recorrido.
    final g2 = LiveGuide(r);
    var n = 0;
    for (var a = r.lengthM * 0.6; a > r.lengthM * 0.3; a -= 10, n++) {
      final pt = r.pointAt(a);
      if (g2.update(pt[0], pt[1], speed: 10, time: t.add(Duration(seconds: n))).wrongWay) break;
    }
    expect(n, lessThan(25));
  });

  test('guía: en un circular, al encender el GPS en la cabecera empieza por el principio', () {
    final idx = jsonDecode(File('assets/lines/index.json').readAsStringSync()) as List;
    var checked = 0;
    for (final e in idx) {
      final l = readLine(e['key']);
      for (final p in l.patterns.where((p) => p.stops.first == p.stops.last)) {
        final r = buildRoutePath(p, l.stopById);
        final s = l.stopById[p.stops.first]!;
        final f = guideOf(p, l, r).update(s.lat, s.lon, time: DateTime(2027));
        expect(f.alongM, lessThan(300), reason: '${e['key']} ${p.id}');
        expect(f.nextStop, lessThan(2), reason: '${e['key']} ${p.id}');
        checked++;
      }
    }
    expect(checked, greaterThan(3));
  });

  test('guía: si el recorrido pasa dos veces por el punto inicial, espera a que avance', () {
    // Ida y vuelta por la misma recta: norte 1 km y vuelta.
    const d = 0.009;
    final stops = {
      'a': StopData(id: 'a', code: '', name: 'A', lat: 40.30, lon: -3.73),
      'b': StopData(id: 'b', code: '', name: 'B', lat: 40.30 + d, lon: -3.73),
      'c': StopData(id: 'c', code: '', name: 'C', lat: 40.30, lon: -3.7299),
    };
    final r = buildRoutePath(
        PatternData(id: 'p', name: '', shapeId: 's', shape: [
          [40.30, -3.73],
          [40.30 + d, -3.73],
          [40.30, -3.7299],
        ], stops: ['a', 'b', 'c']),
        stops);
    final g = LiveGuide(r);
    final f1 = g.update(40.30 + d * 0.4, -3.72995, time: DateTime(2027));
    expect(f1.confirming, isTrue);
    // Avanza hacia el sur (vuelta): ahora sí sabe por cuál va.
    final f2 = g.update(40.30 + d * 0.37, -3.72995, speed: 10, time: DateTime(2027).add(const Duration(seconds: 4)));
    expect(f2.confirming, isFalse);
    expect(f2.alongM, greaterThan(r.lengthM / 2));
  });

  /// Conduce la guía por [r] sin rumbo del GPS, a una lectura por segundo.
  LiveFix Function(double along, {double speed}) driver(RoutePath r) {
    final g = LiveGuide(r);
    var t = DateTime(2027);
    return (along, {speed = 10}) {
      final pt = r.pointAt(along.clamp(0, r.lengthM));
      return g.update(pt[0], pt[1], speed: speed, time: t = t.add(const Duration(seconds: 1)));
    };
  }

  test('guía: segunda vuelta de un circular sin apagar el GPS, sin avisar de sentido contrario', () {
    final idx = jsonDecode(File('assets/lines/index.json').readAsStringSync()) as List;
    var checked = 0;
    for (final e in idx) {
      final l = readLine(e['key']);
      for (final p in l.patterns.where((p) => p.stops.first == p.stops.last)) {
        final r = buildRoutePath(p, l.stopById);
        final go = driver(r);
        for (var a = 0.0; a <= r.lengthM; a += 10) {
          go(a);
        }
        for (var i = 0; i < 60; i++) {
          go(r.lengthM, speed: 0); // parado en cabecera
        }
        for (var a = 0.0; a <= 1500; a += 10) {
          final f = go(a);
          expect(f.wrongWay, isFalse, reason: '${e['key']} ${p.id} en $a m');
          if (a > 200) expect(f.alongM, closeTo(a, 60), reason: '${e['key']} ${p.id}');
        }
        checked++;
      }
    }
    expect(checked, greaterThan(3));
  });

  test('guía: el aviso de sentido contrario se quita al volver a avanzar', () {
    final l = readLine('446');
    final r = buildRoutePath(l.patterns.first, l.stopById);
    final go = driver(r);
    final m = r.lengthM / 2;
    for (var a = m - 500; a < m; a += 10) {
      go(a);
    }
    // Retroceso corto (una maniobra): no llega a avisar.
    for (var a = m; a > m - 120; a -= 10) {
      expect(go(a).wrongWay, isFalse);
    }
    LiveFix? f;
    for (var a = m - 120; a > m - 350; a -= 10) {
      f = go(a);
    }
    expect(f!.wrongWay, isTrue);
    for (var a = m - 350; a < m - 260; a += 10) {
      f = go(a);
    }
    expect(f!.wrongWay, isFalse); // sigue por detrás de donde llegó, pero avanza
  });

  /// Todas las variantes de todas las líneas, para los casos de abajo.
  Iterable<(String, RoutePath)> allRoutes() sync* {
    for (final e in jsonDecode(File('assets/lines/index.json').readAsStringSync()) as List) {
      final l = readLine(e['key']);
      for (final p in l.patterns) {
        yield ('${e['key']} ${p.id}', buildRoutePath(p, l.stopById));
      }
    }
  }

  test('guía: tras esperar en una parada sin lecturas del GPS, sigue en la misma pasada', () {
    var checked = 0;
    final fails = <String>[];
    for (final (name, r) in allRoutes()) {
      for (final wait in [60, 600]) {
        for (final s in r.stopAlong.where((s) => s > 200 && s < r.lengthM - 200)) {
          final g = LiveGuide(r);
          var t = DateTime(2027);
          LiveFix at(double a, double v, int secs) {
            final pt = r.pointAt(a);
            t = t.add(Duration(seconds: secs));
            return g.update(pt[0], pt[1],
                speed: v, heading: (r.bearingAt(a) * 180 / math.pi + 360) % 360, time: t);
          }

          // Encendido con rumbo; si aquí hay dos pasadas aún sin aclarar, no cuenta.
          LiveFix? f;
          for (var a = s - 190; a <= s; a += 10) {
            f = at(a, 8, 1);
          }
          if (f!.confirming || (f.alongM - s).abs() > 40) continue;
          at(s + 4, 3, wait); // el GPS sólo avisa al moverse
          for (var a = s + 10; a < s + 100; a += 6) {
            f = at(a, 6, 1);
          }
          checked++;
          if ((f!.alongM - s - 94).abs() > 60 || f.wrongWay) fails.add('$name en ${s.round()} ($wait s): ${f.alongM.round()}');
        }
      }
    }
    expect(checked, greaterThan(4000));
    expect(fails, isEmpty);
  });

  test('guía: volver a cabecera (sin GPS o por otra calle) no es ir en sentido contrario', () {
    for (final (name, r) in allRoutes()) {
      for (final byOtherStreet in [false, true]) {
        final g = LiveGuide(r);
        var t = DateTime(2027);
        LiveFix at(double lat, double lon, double v, [int secs = 1]) =>
            g.update(lat, lon, speed: v, time: t = t.add(Duration(seconds: secs)));
        for (var a = math.max(0.0, r.lengthM - 1000); a <= r.lengthM; a += 10) {
          final pt = r.pointAt(a);
          at(pt[0], pt[1], 10);
        }
        final s = r.points.first;
        if (byOtherStreet) {
          for (var i = 0; i < 20; i++) {
            at(s[0] + 0.05, s[1] + 0.05, 10, 30); // a unos 7 km del recorrido o de la cabecera
          }
        }
        for (var i = 0; i < 30; i++) {
          final f = at(s[0], s[1], 0, i == 0 ? 1800 : 1);
          expect(f.wrongWay, isFalse, reason: '$name otra calle=$byOtherStreet');
        }
      }
    }
  });

  test('guía: una lectura mala estando parado no deja puesto el aviso', () {
    for (final (name, r) in allRoutes()) {
      for (final jump in [120.0, 160.0, 200.0, 400.0]) {
        final g = LiveGuide(r);
        var t = DateTime(2027);
        final m = r.lengthM / 2;
        LiveFix at(double a, double v, [double acc = 10]) {
          final pt = r.pointAt(a);
          return g.update(pt[0], pt[1], speed: v, accuracy: acc, time: t = t.add(const Duration(seconds: 1)));
        }

        for (var a = m - 300; a <= m; a += 10) {
          at(a, 10);
        }
        at(m, 0);
        at(m + jump, jump); // velocidad calculada del propio salto
        for (var i = 0; i < 20; i++) {
          expect(at(m, i == 0 ? jump : 0).wrongWay, isFalse, reason: '$name salto de $jump m');
        }
      }
    }
  });

  test('guía: todas las variantes recorridas al revés acaban avisando', () {
    final rnd = math.Random(5);
    final missed = <String>[];
    final secs = {true: <int>[], false: <int>[]};
    for (final (name, r) in allRoutes()) {
      for (final withHeading in [true, false]) {
        final g = LiveGuide(r);
        var t = DateTime(2027), n = 0, ok = false;
        for (var a = r.lengthM - 50; a > 0 && !ok; a -= 10, n++) {
          final pt = r.pointAt(a);
          final e = (rnd.nextDouble() - 0.5) * 16 / 111320;
          ok = g.update(pt[0] + e, pt[1] + e,
              heading: withHeading ? (r.bearingAt(a) * 180 / math.pi + 540) % 360 : null,
              speed: 10, time: t = t.add(const Duration(seconds: 1))).wrongWay;
        }
        ok ? secs[withHeading]!.add(n) : missed.add('$name rumbo=$withHeading');
      }
    }
    expect(missed, isEmpty);
    int median(List<int> l) => (l..sort())[l.length ~/ 2];
    printOnFailure('$secs');
    expect(median(secs[true]!), lessThan(10));
    expect(median(secs[false]!), lessThan(30));
  });

  test('guía: tras un hueco corto, una lectura mala no cambia de pasada; varias seguidas sí', () {
    for (final (name, r) in allRoutes()) {
      final m = r.lengthM / 2;
      for (final hits in [1, 2]) {
        final g = LiveGuide(r);
        var t = DateTime(2027);
        LiveFix at(double a, double v, int secs) {
          final pt = r.pointAt(a);
          return g.update(pt[0], pt[1], speed: v, time: t = t.add(Duration(seconds: secs)));
        }

        for (var a = m - 300; a <= m; a += 10) {
          at(a, 10, 1);
        }
        if ((at(m, 0, 1).alongM - m).abs() > 30) continue;
        final far = at(m + 700, 2, 5); // a 700 m tras 5 s: no puede ser
        expect((far.alongM - m - 700).abs(), greaterThan(300), reason: '$name aceptó a la primera');
        if (hits == 1) {
          final f = at(m + 5, 1, 1);
          expect(f.alongM, closeTo(m, 60), reason: name);
        } else {
          late LiveFix f;
          for (var x = 705; x <= 755; x += 10) {
            f = at(m + x, 8, 1);
          }
          final pt = r.pointAt(m + 755), q = r.pointAt(f.alongM);
          // Ya está donde dice el GPS (por la pasada que sea, a menos de una manzana).
          expect(((pt[0] - q[0]).abs() + (pt[1] - q[1]).abs()) * 111320, lessThan(120), reason: name);
        }
      }
    }
  });

  test('guía: circular, última lectura a 100 m de cabecera y ya en la vuelta siguiente', () {
    for (final (name, r) in allRoutes()) {
      final a0 = r.points.first, a1 = r.points.last;
      if (((a0[0] - a1[0]).abs() + (a0[1] - a1[1]).abs()) * 111320 > 60) continue;
      final g = LiveGuide(r);
      var t = DateTime(2027);
      LiveFix at(double a, double v, int secs) {
        final pt = r.pointAt(a);
        return g.update(pt[0], pt[1], speed: v, time: t = t.add(Duration(seconds: secs)));
      }

      for (var a = r.lengthM - 900; a <= r.lengthM - 100; a += 10) {
        at(a, 10, 1);
      }
      LiveFix? f;
      for (var a = 40.0; a < 400; a += 10) {
        f = at(a, 10, a == 40 ? 14 : 1);
        expect(f.wrongWay, isFalse, reason: '$name en $a');
      }
      expect(f!.alongM, closeTo(390, 60), reason: name);
    }
  });

  test('giros: en una rotonda sale el giro total, hasta la salida', () {
    // Pi2, Av. Isaac Newton → Av. Leonardo da Vinci: rotonda a la izquierda.
    // En la prueba real del 31/12/2026 no salía ningún aviso.
    final l = readLine('PI2');
    final r = buildRoutePath(l.patterns.first, l.stopById);
    final t = r.turns.where((t) => t.alongM > 7250 && t.alongM < 7600).toList();
    expect(t.length, 1);
    expect(t.single.right, isFalse);
    expect(t.single.degrees, closeTo(-80, 15));
    expect(t.single.text, 'gira a la izquierda');
    final go = driver(r);
    LiveFix? f;
    for (var a = 7000.0; a < (t.single.alongM + t.single.endM) / 2; a += 10) {
      f = go(a);
    }
    expect(f!.nextTurn, same(t.single)); // dentro de la rotonda sigue el aviso
    expect(f.toTurnM, 0);
    // Los giros van en orden y no se solapan, en todas las líneas.
    for (final (name, r) in allRoutes()) {
      for (var i = 1; i < r.turns.length; i++) {
        expect(r.turns[i].alongM, greaterThanOrEqualTo(r.turns[i - 1].endM), reason: name);
      }
    }
  });

  // Vídeo de un conductor, Pi2, 31/12/2026: el CRTM dibuja Edison → Pº John
  // Lennon en recta por encima de las naves. La guía se enganchó a la ida y
  // dio "sentido contrario" durante tres minutos.
  test('guía: trayecto real de la Pi2 por Edison, Diesel y John Lennon', () {
    final l = readLine('PI2');
    final p = l.patterns.first;
    final good = buildRoutePath(p, l.stopById);
    // El mismo recorrido con la recta del CRTM, como estaba.
    final via = {for (final f in shapeFixes) for (final v in f.via) '$v'};
    final bad = buildRoutePath(
        PatternData(id: 'x', name: '', shapeId: 's', stops: p.stops, shape: [
          for (final q in p.shape)
            if (!via.contains('$q')) q
        ]),
        l.stopById);
    expect(p.shape.length - bad.points.length, greaterThan(20)); // el arreglo está en los datos
    final from = good.stopAlong[14], to = good.stopAlong[18] - 60;
    expect(p.stops[17], 'par_8_08345');
    for (final (name, r) in [('arreglado', good), ('recta del CRTM', bad)]) {
      final g = LiveGuide(r);
      var t = DateTime(2027);
      LiveFix? f;
      for (var a = from; a < to; a += 9) {
        final pt = good.pointAt(a); // el autobús va siempre por las calles
        t = t.add(const Duration(seconds: 1));
        f = g.update(pt[0], pt[1],
            heading: (good.bearingAt(a) * 180 / math.pi + 360) % 360, speed: 9, time: t);
        expect(f.wrongWay, isFalse, reason: '$name en ${a.round()} m');
        if (name == 'arreglado') expect(f.alongM, closeTo(a, 40));
        expect(f.nextStop, inInclusiveRange(14, 18), reason: '$name en ${a.round()} m');
      }
      expect(f!.nextStop, 18, reason: name);
    }
  });

  test('guía: rumbo del GPS del revés mientras se avanza no es sentido contrario', () {
    final l = readLine('PI2');
    final r = buildRoutePath(l.patterns.first, l.stopById);
    final g = LiveGuide(r);
    var t = DateTime(2027);
    for (var i = 0; i < 40; i++) {
      final a = r.stopAlong[15] + i * 8, pt = r.pointAt(a);
      t = t.add(const Duration(seconds: 1));
      final flip = i >= 10 && i < 30 ? 180 : 0;
      final f = g.update(pt[0], pt[1],
          heading: (r.bearingAt(a) * 180 / math.pi + 360 + flip) % 360, speed: 8, time: t);
      expect(f.wrongWay, isFalse, reason: 'lectura $i');
      expect(f.alongM, closeTo(a, 40), reason: 'lectura $i');
    }
  });

  // Vídeo de un conductor, 31/12/2026: en cabecera sigue de largo por la calle
  // del Ferrocarril hasta la glorieta, a 230 m, y vuelve.
  test('guía: Pi2, termina en la parada de bajada y «Guiar» en cabecera empieza otra vuelta', () {
    final l = readLine('PI2');
    final p = l.patterns.first;
    final r = buildRoutePath(p, l.stopById);
    final stop = r.stopAlong[p.stops.length - 2];
    final g = guideOf(p, l, r);
    expect(g.arriveM, stop);
    var t = DateTime(2027);
    double? end;
    for (var a = r.lengthM - 1500; a < r.lengthM && end == null; a += 7) {
      final q = r.pointAt(a);
      t = t.add(const Duration(seconds: 1));
      if (g.update(q[0], q[1], heading: (r.bearingAt(a) * 180 / math.pi + 360) % 360, speed: 7, time: t).arrived) end = a;
    }
    expect(end, closeTo(stop, 30));

    // Da la vuelta en la glorieta y sale. Se pulsa «Guiar» en cada punto.
    final trip = <(List<double>, double)>[
      // por el propio trazado, que sube a la glorieta y vuelve
      for (var m = stop; m < r.lengthM; m += 7) (r.pointAt(m), r.bearingAt(m)),
      for (var m = 0.0; m < 1500; m += 7) (r.pointAt(m), r.bearingAt(m)),
    ];
    for (var from = 0; from < 70; from += 5) {
      final g = guideOf(p, l, r);
      LiveFix? f;
      for (final (q, h) in trip.skip(from)) {
        t = t.add(const Duration(seconds: 1));
        f = g.update(q[0], q[1], heading: (h * 180 / math.pi + 360) % 360, speed: 7, time: t);
        expect(f.arrived, isFalse, reason: 'desde $from');
        expect(f.wrongWay, isFalse, reason: 'desde $from');
        expect(f.alongM, lessThan(1600), reason: 'desde $from');
      }
      expect(f!.alongM, closeTo(1500, 40), reason: 'desde $from');
    }
  });

  test('guía: en todas las variantes termina en cabecera y nunca antes', () {
    final bad = <String>[];
    for (final f in Directory('assets/lines').listSync().whereType<File>()) {
      if (f.path.endsWith('index.json')) continue;
      final l = LineData.fromJson(jsonDecode(f.readAsStringSync()));
      for (final p in l.patterns) {
        final r = buildRoutePath(p, l.stopById);
        final g = guideOf(p, l, r);
        var t = DateTime(2027);
        double? end;
        for (var a = 0.0; a <= r.lengthM + 12 && end == null; a += 12) {
          final m = math.min(a, r.lengthM), q = r.pointAt(m);
          t = t.add(const Duration(seconds: 1));
          if (g.update(q[0], q[1], heading: (r.bearingAt(m) * 180 / math.pi + 360) % 360, speed: 12, time: t).arrived) end = m;
        }
        if (end == null || (end - g.arriveM).abs() > 60) bad.add('${l.shortName} ${p.id} $end de ${g.arriveM.round()}');
      }
    }
    expect(bad, isEmpty);
  });

  test('guía: Pi2, «Guiar» a 100 m de cabecera, aún llegando, termina al llegar', () {
    final l = readLine('PI2');
    for (final p in l.patterns) {
      final r = buildRoutePath(p, l.stopById);
      final g = guideOf(p, l, r);
      var t = DateTime(2027);
      double? end;
      for (var a = g.arriveM - 100; a < r.lengthM && end == null; a += 7) {
        final q = r.pointAt(a);
        t = t.add(const Duration(seconds: 1));
        final f = g.update(q[0], q[1], heading: (r.bearingAt(a) * 180 / math.pi + 360) % 360, speed: 7, time: t);
        if (f.arrived) end = a;
      }
      expect(end, closeTo(g.arriveM, 30), reason: p.id);
    }
  });

  test('guía: un desvío a 140 m de cabecera no la termina; pasar de largo por otra calle, sí', () {
    // Recta de 2 km hacia el norte.
    const k = 1 / 111320;
    final stops = {
      for (final (id, m) in [('a', 0.0), ('b', 1000.0), ('c', 2000.0)])
        id: StopData(id: id, code: '', name: id, lat: 40.3 + m * k, lon: -3.73)
    };
    final r = buildRoutePath(
        PatternData(id: 'p', name: '', shapeId: 's', stops: ['a', 'b', 'c'], shape: [
          for (var m = 0; m <= 2000; m += 50) [40.3 + m * k, -3.73]
        ]),
        stops);
    bool drive(List<(double, double)> way) {
      final g = LiveGuide(r);
      var t = DateTime(2027);
      return way.any((q) => g
          .update(40.3 + q.$1 * k, -3.73 + q.$2 * k / 0.7626, speed: 10, time: t = t.add(const Duration(seconds: 1)))
          .arrived);
    }

    final main = [for (var m = 0.0; m <= 1860; m += 10) (m, 0.0)];
    expect(drive([...main, for (var x = 10.0; x < 400; x += 10) (1860, x)]), isFalse);
    expect(drive([
      ...main,
      for (var m = 1870.0; m <= 1950; m += 10) (m, 0.0),
      for (var x = 10.0; x < 300; x += 10) (1950, x),
    ]), isTrue);
  });
}
