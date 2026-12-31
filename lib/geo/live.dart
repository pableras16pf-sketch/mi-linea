import 'dart:math' as math;

import 'geo.dart';
import 'route_path.dart';

/// Dónde va el autobús respecto al recorrido, a partir de la posición GPS.
class LiveFix {
  final double alongM; // metros recorridos desde la primera parada
  final double offM; // distancia al recorrido
  final int? nextStop; // índice de la próxima parada en el patrón (null = fin)
  final double? toNextM; // metros por el recorrido hasta ella
  final Turn? nextTurn; // próximo giro a menos de 400 m
  final double? toTurnM;
  final double heading; // rumbo del recorrido aquí (radianes)

  /// Al empezar, el recorrido pasa dos veces por aquí y aún no se sabe por
  /// cuál va: no se anuncia parada hasta saberlo ("confirmando sentido").
  final bool confirming;

  /// Va en sentido contrario al recorrido elegido de forma sostenida.
  final bool wrongWay;

  /// Ha llegado a la cabecera final: la guía ha terminado.
  final bool arrived;

  LiveFix(this.alongM, this.offM, this.nextStop, this.toNextM,
      {this.nextTurn, this.toTurnM, this.heading = 0, this.confirming = false, this.wrongWay = false, this.arrived = false});
}

/// Sigue la posición sobre un recorrido con continuidad: entre las pasadas
/// cercanas (ida y vuelta por la misma calle, lazos) se queda con la que
/// sigue a la posición anterior, sin saltos mayores de lo que el autobús
/// puede haber recorrido desde la última lectura. El rumbo del GPS sólo
/// desempata, y sólo en marcha (por debajo de ~15 km/h es poco fiable).
class LiveGuide {
  final RoutePath path;

  /// Metros del recorrido en los que se llega a la cabecera final (ver
  /// [arrivalM]).
  final double arriveM;
  LiveGuide(this.path, {double? arriveM}) : arriveM = arriveM ?? path.lengthM;

  /// Muchas líneas acaban en dos paradas seguidas con el mismo nombre, la de
  /// bajada y la de salida, y entre las dos el autobús da la vuelta por donde
  /// puede. Ahí se ha llegado al alcanzar la primera.
  static double arrivalM(RoutePath path, List<String> stopNames) {
    final n = stopNames.length;
    if (n < 3 || path.stopAlong.length != n || stopNames[n - 1] != stopNames[n - 2]) return path.lengthM;
    final a = path.pointAt(path.stopAlong[n - 2]), b = path.points.last;
    final same = distanceM(a[0], a[1], b[0], b[1]) <= 200 && path.lengthM - path.stopAlong[n - 2] <= 800;
    return same ? path.stopAlong[n - 2] : path.lengthM;
  }

  double? _from; // metros donde empezó la guía
  double _minEnd = double.infinity; // lo más cerca que ha estado de la cabecera
  var _departing = false; // empezada en la cabecera de un circular, sin salir aún

  double? _last; // metros recorridos en la última lectura aceptada
  DateTime? _lastTime;
  double? _lastLat, _lastLon; // posición de esa lectura
  DateTime? _holdSince; // desde cuándo cruza un tramo ya hecho sin darlo por bueno
  int _far = 0; // lecturas seguidas que apuntan lejos, aunque no al mismo sitio
  var _wasOff = false; // la última lectura estaba fuera del recorrido
  double _high = 0; // lo más lejos que ha llegado en el tramo actual
  double _low = 0; // lo más atrás que ha ido desde entonces
  int _jump = 0; // lecturas seguidas que apuntan lejos de donde iba
  int _jumpNeed = 3; // lecturas seguidas que hacen falta para aceptarlo
  double? _jumpAlong;
  DateTime? _wrongSince;
  double _wrongFrom = 0; // metros del recorrido al empezar la sospecha

  /// Circular: acaba donde empieza, así que al terminar puede dar otra vuelta.
  late final bool _circular = path.points.length > 1 &&
      distanceM(path.points.first[0], path.points.first[1], path.points.last[0], path.points.last[1]) < 100;

  /// Cuánto margen se da antes de dar una parada por pasada.
  static const passedM = 25.0;

  /// Velocidad (m/s) a partir de la cual el rumbo del GPS se tiene en cuenta.
  static const headingSpeed = 4.0;

  /// [heading]: rumbo del GPS en grados (null si no lo da); [speed] en m/s;
  /// [accuracy]: precisión del GPS en metros; [time]: hora de la lectura.
  LiveFix update(double lat, double lon,
      {double? heading, double speed = 0, double accuracy = 10, DateTime? time}) {
    time ??= DateTime.now();
    // Una lectura mala puede dar cientos de m/s al calcular la velocidad.
    speed = speed.isFinite ? speed.clamp(0.0, 30.0) : 0;
    final acc = accuracy.isFinite && accuracy > 0 ? math.min(accuracy, 60.0) : 10.0;
    final maxD = math.max(60.0, 3 * acc + 30);
    final gpsHead = heading != null && heading >= 0 && speed >= headingSpeed ? heading * math.pi / 180 : null;
    final cands = path.candidates(lat, lon, maxD).toList();

    // Empezar en la cabecera de un circular es empezar la vuelta, aunque se
    // esté en la parada de bajada o dando la vuelta: hasta que salga, no se
    // mira el final del recorrido.
    if (_last == null && !_departing && _circular && path.lengthM > 1500) {
      final toStart = distanceM(lat, lon, path.points.first[0], path.points.first[1]);
      double nearest(bool Function(double) where) =>
          cands.where((c) => where(c.$1)).fold(double.infinity, (m, c) => math.min(m, c.$2));
      final zone = arriveM - 150;
      final ends = nearest((a) => a < 300 || a >= zone), rest = nearest((a) => a >= 300 && a < zone);
      // El rodeo de cabecera (la glorieta, por ejemplo) va en el trazado y puede
      // alejarse más que la distancia que se admite fuera de él.
      _departing = cands.isEmpty ? toStart < 300 : toStart < 700 && ends + 25 < rest;
      // Salvo que aún esté llegando: antes de la parada de bajada, en marcha y
      // en el sentido de la llegada, no de la salida.
      if (_departing && gpsHead != null) {
        bool going(bool Function(double) where) => cands
            .any((c) => where(c.$1) && c.$2 <= ends + 25 && _angle(gpsHead, path.bearingAt(c.$1)) < math.pi / 4);
        if (going((a) => a >= zone && a < arriveM - 15) && !going((a) => a < 300 || a > arriveM)) {
          _departing = false;
          cands.removeWhere((c) => c.$1 < 300);
        }
      }
    }
    if (_departing) cands.removeWhere((c) => c.$1 > arriveM - 420);

    double along, off;
    var confirming = false;
    if (cands.isEmpty) {
      // Fuera del recorrido (desvío, cochera): se toma la pasada más cercana
      // sin saltar lejos de donde iba si se sabe.
      (along, off) = path.project(lat, lon, near: _last);
      // Y no se da por hecho que esté en otra pasada sólo por pasar cerca:
      // se queda donde iba hasta que vuelva al recorrido.
      if (_last != null) along = _last!;
      if (_last == null && _departing) {
        along = 0;
        off = distanceM(lat, lon, path.points.first[0], path.points.first[1]);
      }
      _wasOff = true;
      _holdSince = null;
    } else if (_last == null) {
      (along, off, confirming) = _firstFix(cands, gpsHead, speed, time);
    } else {
      final dt = _lastTime == null ? 5.0 : math.max(1.0, time.difference(_lastTime!).inMilliseconds / 1000);
      // Tras un hueco sin lecturas (parado en una parada, app en segundo
      // plano) no vale velocidad × tiempo: se mira lo que se ha movido.
      final gap = dt > 3;
      final disp = _lastLat == null ? 0.0 : distanceM(_lastLat!, _lastLon!, lat, lon);
      final expected = gap ? math.min(disp, math.max(speed, 8.0) * dt) : speed * dt;
      final reach = math.max(speed, 8.0) * dt * 1.5;
      final ahead = (gap ? math.min(reach, disp * 2.5) : reach) + 3 * acc + 60; // puerta hacia delante
      final back = 3 * acc + 40; // ruido hacia atrás
      // Metros avanzados hasta [a]. En un circular ya terminado, volver a
      // salir de la cabecera es seguir adelante, no retroceder toda la línea.
      // El margen al final es mayor tras un hueco: pudo perderse la llegada.
      final endZone = gap ? 150 : 40;
      double advance(double a) =>
          _circular && _last! > path.lengthM - endZone && a < 300 ? a + path.lengthM - _last! : a - _last!;
      double score((double, double) c) {
        final (a, d) = c;
        var s = d;
        final da = advance(a);
        if (_wasOff) {
          // Vuelve de fuera: puede entrar por cualquier punto, mejor por
          // delante de donde se salió y yendo en su sentido.
          if (da < -back) s += 60;
          if (gpsHead != null && _angle(gpsHead, path.bearingAt(a)) > math.pi / 3) s += 80;
          return s + da.abs() * 0.005;
        }
        if (da > ahead) s += (da - ahead) * 0.5 + 150;
        if (da < 0) s += -da * 0.4; // ir hacia atrás cuesta: el autobús avanza
        // Preferir avanzar lo que da la velocidad (en lazos y rotondas las dos
        // pasadas están en el mismo sitio y sólo esto las distingue).
        s += (da - expected).abs() * 0.15;
        if (da < -back) s += (-back - da) * 0.5 + 60;
        if (gpsHead != null && _angle(gpsHead, path.bearingAt(a)) > math.pi / 3) s += 80;
        return s;
      }

      final ranked = [...cands]..sort((x, y) => score(x).compareTo(score(y)));
      (along, off) = ranked.first;
      var da = advance(along);
      var accepted = false; // salto grande dado por bueno
      // Fuera del recorrido, cruzarse con un tramo ya hecho y en contra no es
      // volver a él: se espera a que encaje (o a que siga así un buen rato).
      final hold = (_wasOff || da < -math.max(ahead, back)) &&
          da < -back &&
          // Despacio no hay rumbo fiable: ante la duda, también se espera.
          (gpsHead == null ? _wasOff : _angle(gpsHead, path.bearingAt(along)) > math.pi / 3) &&
          time.difference(_holdSince ??= time).inSeconds < 90;
      if (hold) {
        along = _last!;
        off = cands.map((c) => c.$2).reduce(math.min);
      } else if (!_wasOff && (da > ahead || da < -math.max(ahead, back))) {
        // Salto grande: sólo se acepta si se repite (3 lecturas, o 2 tras un
        // hueco corto, normal en tráfico lento) o si ha pasado un rato sin
        // GPS. Mientras, se sigue en la pasada más próxima y, si no la hay
        // (lectura mala), donde estaba.
        if (_jumpAlong != null && (along - _jumpAlong!).abs() < ahead + 100) {
          _jump++;
        } else {
          _jump = 1;
          _jumpNeed = 3;
        }
        if (gap) _jumpNeed = 2;
        _jumpAlong = along;
        // Tras un rato sin GPS basta una lectura, pero sólo si es precisa.
        _far++;
        accepted = (dt > 30 && acc <= 50) || _jump >= _jumpNeed || _far >= 10;
        if (!accepted) {
          final near = cands.reduce((x, y) => (x.$1 - _last!).abs() < (y.$1 - _last!).abs() ? x : y);
          final dn = near.$1 - _last!;
          (along, off) = dn <= ahead && dn >= -back ? near : (_last!, off);
          da = advance(along);
        }
      } else {
        _far = 0;
        _jump = 0;
        _jumpAlong = null;
      }
      // Se ha recolocado, no ha ido marcha atrás: retrocede más de lo posible,
      // vuelve de fuera del recorrido o ha pasado un rato sin GPS.
      if (accepted || along < _last! - ahead || (_wasOff && !hold) || (dt > 30 && da < -back)) _restart(along);
      _wasOff = hold;
      if (!hold) _holdSince = null;
      // Circular que sale por la misma calle por la que llegó: si "retrocede"
      // desde el final y encaja con el principio, es que empieza otra vuelta.
      if (_circular && _high > path.lengthM - 150 && _high - along >= 60) {
        final start = cands
            .where((c) =>
                c.$1 < 600 &&
                c.$2 <= off + 25 &&
                // y va en el sentido de la salida, no terminando la vuelta
                (gpsHead == null || _angle(gpsHead, path.bearingAt(c.$1)) < math.pi / 3))
            .toList();
        if (start.isNotEmpty) {
          (along, off) = start.reduce((x, y) => x.$2 <= y.$2 ? x : y);
          _restart(along);
        }
      }
    }

    // Sentido contrario: retrocede de forma neta o el rumbo del GPS va opuesto
    // al del recorrido, en los dos casos sostenido unos segundos. En cuanto
    // vuelve a avanzar 60 m se olvida lo retrocedido (un desvío, una maniobra).
    var wrongWay = false;
    if (!confirming && off < maxD && !_wasOff) {
      if (_last == null) _restart(along);
      if (along > _high && acc <= 30) _high = _low = along;
      if (along < _low) _low = along;
      final diff = gpsHead == null ? null : _angle(gpsHead, path.bearingAt(along));
      if (along - _low >= 60 || (diff != null && diff < math.pi / 3)) _restart(along);
      if (_high - along >= 150 || (diff != null && diff > 2 * math.pi / 3)) {
        if (_wrongSince == null) _wrongFrom = along;
        // Si mientras tanto avanza por el recorrido, el que falla es el rumbo
        // del GPS (rebotes entre edificios), no el autobús.
        if (along - _wrongFrom > 15) {
          _wrongSince = null;
          _wrongFrom = along;
        }
        _wrongSince ??= time;
        wrongWay = time.difference(_wrongSince!).inSeconds >= 5;
        if (wrongWay && gpsHead != null) {
          // ¿Va bien, pero por el otro carril de una avenida por la que la
          // línea pasa en los dos sentidos? Entonces es que va por la otra.
          final ok = cands
              .where((c) => c.$2 <= off + 30 && _angle(gpsHead, path.bearingAt(c.$1)) < math.pi / 4)
              .toList();
          if (ok.isNotEmpty) {
            // Entre varias, la primera por delante de donde iba.
            final fwd = ok.where((c) => c.$1 > _high).toList();
            (along, off) = (fwd.isEmpty ? ok : fwd).reduce((x, y) => x.$1 <= y.$1 ? x : y);
            _restart(along);
            wrongWay = false;
          }
        }
      } else {
        _wrongSince = null;
      }
    }

    if (_departing) {
      wrongWay = false; // maniobrando en cabecera
      _wrongSince = null;
      if (along > 300) _departing = false;
    }

    var arrived = false;
    if (!confirming && !wrongWay && !_departing) {
      _from ??= along;
      final end = path.pointAt(arriveM);
      final toEnd = distanceM(lat, lon, end[0], end[1]);
      if (toEnd < _minEnd) _minEnd = toEnd;
      if (off < 60) {
        // Si la guía empezó ya cerca de cabecera, basta con hacer medio camino.
        arrived = along - _from! >= math.min(100, math.max(0, (arriveM - _from!) / 2)) &&
            along >= math.min(arriveM - (arriveM < path.lengthM ? 15 : 40), path.lengthM - 40);
      } else {
        // Muchos dan la vuelta por otra calle que la del CRTM: también ha
        // llegado si pasó por la cabecera, o casi, y ya se aleja de ella.
        arrived = along - _from! > 100 &&
            toEnd > _minEnd + 30 &&
            (_minEnd < 60 ? along >= arriveM - 150 : along >= arriveM - 80);
      }
    }

    if (!confirming) {
      _last = along;
      _lastTime = time;
      _lastLat = lat;
      _lastLon = lon;
    }

    int? next;
    for (var i = 0; i < path.stopAlong.length; i++) {
      if (path.stopAlong[i] > along - passedM) {
        next = i;
        break;
      }
    }
    Turn? turn;
    for (final t in path.turns) {
      if (t.endM > along + 5) {
        if (t.alongM - along <= 400) turn = t;
        break;
      }
    }
    return LiveFix(along, off, next, next == null ? null : (path.stopAlong[next] - along).clamp(0, 1e9),
        nextTurn: turn,
        toTurnM: turn == null ? null : math.max(0, turn.alongM - along),
        heading: path.bearingAt(along),
        confirming: confirming,
        wrongWay: wrongWay,
        arrived: arrived);
  }

  /// Primera lectura: si hay varias pasadas casi igual de cerca, se elige por
  /// el rumbo del GPS si es fiable; en un circular, el principio; si no, se
  /// espera ("confirmando").
  (double, double, bool) _firstFix(List<(double, double)> raw, double? gpsHead, double speed, DateTime time) {
    // Pasadas: se agrupan las proyecciones cercanas a lo largo del recorrido
    // y de cada grupo se queda la más próxima al punto.
    final sorted = [...raw]..sort((x, y) => x.$1.compareTo(y.$1));
    final cands = <(double, double)>[];
    var groupEnd = 0.0;
    for (final c in sorted) {
      if (cands.isNotEmpty && c.$1 - groupEnd < 80) {
        if (c.$2 < cands.last.$2) cands[cands.length - 1] = c;
      } else {
        cands.add(c);
      }
      groupEnd = c.$1;
    }
    final best = cands.reduce((x, y) => x.$2 <= y.$2 ? x : y);
    final close = cands.where((c) => c.$2 <= best.$2 + 25).toList();
    if (close.length == 1) return (best.$1, best.$2, false);
    if (gpsHead != null) {
      final ok = close.where((c) => _angle(gpsHead, path.bearingAt(c.$1)) < math.pi / 3).toList();
      if (ok.length == 1) return (ok.first.$1, ok.first.$2, false);
    }
    // Con el autobús ya en marcha: la pasada que ha avanzado hacia delante
    // desde la lectura anterior (en las otras se iría hacia atrás).
    final prev = _pending, prevTime = _pendingTime;
    _pending = close;
    _pendingTime = time;
    if (prev != null && prevTime != null) {
      final dt = math.max(1.0, time.difference(prevTime).inMilliseconds / 1000);
      final maxAdv = math.max(speed, 8.0) * dt * 1.5 + 40;
      final moved = close.where((c) => prev.any((p) => c.$1 - p.$1 > 3 && c.$1 - p.$1 < maxAdv)).toList();
      final still = close.where((c) => prev.any((p) => (c.$1 - p.$1).abs() <= 3)).toList();
      if (moved.length == 1 && still.isEmpty) return (moved.first.$1, moved.first.$2, false);
    }
    // Circular: la misma parada al principio y al final. Se empieza por el principio.
    final start = close.where((c) => c.$1 < 300).toList();
    final end = close.where((c) => c.$1 > path.lengthM - 300).toList();
    if (start.isNotEmpty && start.length + end.length == close.length) {
      return (start.first.$1, start.first.$2, false);
    }
    return (best.$1, best.$2, true);
  }

  List<(double, double)>? _pending;
  DateTime? _pendingTime;

  /// Empieza a contar desde aquí el avance y el retroceso.
  void _restart(double along) {
    _high = _low = along;
    _wrongSince = null;
  }

  void reset() {
    _from = null;
    _minEnd = double.infinity;
    _departing = false;
    _last = null;
    _lastTime = null;
    _lastLat = _lastLon = null;
    _wasOff = false;
    _holdSince = null;
    _far = 0;
    _high = _low = 0;
    _jump = 0;
    _jumpAlong = null;
    _wrongSince = null;
    _pending = null;
    _pendingTime = null;
  }
}

double _angle(double a, double b) {
  var d = (a - b).abs() % (2 * math.pi);
  if (d > math.pi) d = 2 * math.pi - d;
  return d;
}
