import 'dart:math' as math;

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

  LiveFix(this.alongM, this.offM, this.nextStop, this.toNextM,
      {this.nextTurn, this.toTurnM, this.heading = 0, this.confirming = false, this.wrongWay = false});
}

/// Sigue la posición sobre un recorrido con continuidad: entre las pasadas
/// cercanas (ida y vuelta por la misma calle, lazos) se queda con la que
/// sigue a la posición anterior, sin saltos mayores de lo que el autobús
/// puede haber recorrido desde la última lectura. El rumbo del GPS sólo
/// desempata, y sólo en marcha (por debajo de ~15 km/h es poco fiable).
class LiveGuide {
  final RoutePath path;
  LiveGuide(this.path);

  double? _last; // metros recorridos en la última lectura aceptada
  DateTime? _lastTime;
  double _maxAlong = 0; // lo más lejos que ha llegado
  int _jump = 0; // lecturas seguidas que apuntan lejos de donde iba
  double? _jumpAlong;
  DateTime? _wrongSince;

  /// Cuánto margen se da antes de dar una parada por pasada.
  static const passedM = 25.0;

  /// Velocidad (m/s) a partir de la cual el rumbo del GPS se tiene en cuenta.
  static const headingSpeed = 4.0;

  /// [heading]: rumbo del GPS en grados (null si no lo da); [speed] en m/s;
  /// [accuracy]: precisión del GPS en metros; [time]: hora de la lectura.
  LiveFix update(double lat, double lon,
      {double? heading, double speed = 0, double accuracy = 10, DateTime? time}) {
    time ??= DateTime.now();
    final acc = accuracy.isFinite && accuracy > 0 ? math.min(accuracy, 60.0) : 10.0;
    final maxD = math.max(60.0, 3 * acc + 30);
    final gpsHead = heading != null && heading >= 0 && speed >= headingSpeed ? heading * math.pi / 180 : null;
    final cands = path.candidates(lat, lon, maxD);

    double along, off;
    var confirming = false;
    if (cands.isEmpty) {
      // Fuera del recorrido (desvío, cochera): se toma la pasada más cercana
      // sin saltar lejos de donde iba si se sabe.
      (along, off) = path.project(lat, lon, near: _last);
      if (_last != null && off > 150) (along, off) = path.project(lat, lon);
    } else if (_last == null) {
      (along, off, confirming) = _firstFix(cands, gpsHead, speed, time);
    } else {
      final dt = _lastTime == null ? 5.0 : math.max(1.0, time.difference(_lastTime!).inMilliseconds / 1000);
      final ahead = math.max(speed, 8.0) * dt * 1.5 + 3 * acc + 60; // puerta hacia delante
      final back = 3 * acc + 40; // ruido hacia atrás
      double score((double, double) c) {
        final (a, d) = c;
        var s = d;
        final da = a - _last!;
        if (da > ahead) s += (da - ahead) * 0.5 + 150;
        if (da < 0) s += -da * 0.4; // ir hacia atrás cuesta: el autobús avanza
        // Preferir avanzar lo que da la velocidad (en lazos y rotondas las dos
        // pasadas están en el mismo sitio y sólo esto las distingue).
        s += (da - speed * dt).abs() * 0.15;
        if (da < -back) s += (-back - da) * 0.5 + 60;
        if (gpsHead != null && _angle(gpsHead, path.bearingAt(a)) > math.pi / 3) s += 80;
        return s;
      }

      final ranked = [...cands]..sort((x, y) => score(x).compareTo(score(y)));
      (along, off) = ranked.first;
      final da = along - _last!;
      if (da > ahead || da < -back - 300) {
        // Salto grande: sólo se acepta si se repite (se cambió de sitio, se
        // cortó el GPS). Mientras, se sigue en la pasada más próxima.
        if (_jumpAlong != null && (along - _jumpAlong!).abs() < ahead + 100) {
          _jump++;
        } else {
          _jump = 1;
        }
        _jumpAlong = along;
        if (_jump < 3) {
          final near = cands.reduce((x, y) => (x.$1 - _last!).abs() < (y.$1 - _last!).abs() ? x : y);
          if ((near.$1 - _last!).abs() <= ahead + back) (along, off) = near;
        }
      } else {
        _jump = 0;
        _jumpAlong = null;
      }
    }

    // Sentido contrario: vuelve atrás de forma neta o el rumbo del GPS va
    // opuesto al del recorrido, sostenido unos segundos.
    var wrongWay = false;
    if (!confirming && off < maxD) {
      if (along > _maxAlong) _maxAlong = along;
      final backNet = _maxAlong - along;
      final opposite = gpsHead != null && _angle(gpsHead, path.bearingAt(along)) > 2 * math.pi / 3;
      final forwardOk = gpsHead != null && _angle(gpsHead, path.bearingAt(along)) < math.pi / 3;
      if (forwardOk) {
        _wrongSince = null;
        if (backNet > 0 && _last != null && along >= _last!) _maxAlong = along;
      } else if (backNet >= 150 || opposite) {
        _wrongSince ??= time;
        wrongWay = backNet >= 150 || time.difference(_wrongSince!).inSeconds >= 5;
      } else {
        _wrongSince = null;
      }
    }

    if (!confirming) {
      _last = along;
      _lastTime = time;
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
      if (t.alongM > along + 5) {
        if (t.alongM - along <= 400) turn = t;
        break;
      }
    }
    return LiveFix(along, off, next, next == null ? null : (path.stopAlong[next] - along).clamp(0, 1e9),
        nextTurn: turn,
        toTurnM: turn == null ? null : turn.alongM - along,
        heading: path.bearingAt(along),
        confirming: confirming,
        wrongWay: wrongWay);
  }

  /// Primera lectura: si hay varias pasadas casi igual de cerca, se elige por
  /// el rumbo del GPS si es fiable; en un circular, el principio; si no, se
  /// espera ("confirmando").
  (double, double, bool) _firstFix(List<(double, double)> raw, double? gpsHead, double speed, DateTime time) {
    // Pasadas: se agrupan las proyecciones cercanas a lo largo del recorrido
    // y de cada grupo se queda la más próxima al punto.
    final sorted = [...raw]..sort((x, y) => x.$1.compareTo(y.$1));
    final cands = <(double, double)>[];
    for (final c in sorted) {
      if (cands.isNotEmpty && c.$1 - _groupEnd < 80) {
        if (c.$2 < cands.last.$2) cands[cands.length - 1] = c;
      } else {
        cands.add(c);
      }
      _groupEnd = c.$1;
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

  double _groupEnd = 0;
  List<(double, double)>? _pending;
  DateTime? _pendingTime;

  void reset() {
    _last = null;
    _lastTime = null;
    _maxAlong = 0;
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
