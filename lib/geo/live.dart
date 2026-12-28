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
  LiveFix(this.alongM, this.offM, this.nextStop, this.toNextM,
      {this.nextTurn, this.toTurnM, this.heading = 0});
}

/// Sigue la posición sobre un recorrido. Recuerda por dónde iba para no
/// saltar a la otra pasada cuando ida y vuelta van por la misma calle.
class LiveGuide {
  final RoutePath path;
  double? _last;
  LiveGuide(this.path);

  /// Cuánto margen se da antes de dar una parada por pasada.
  static const passedM = 25.0;

  LiveFix update(double lat, double lon) {
    var (along, off) = path.project(lat, lon, near: _last);
    if (_last != null && off > 150) {
      // Perdido (desvío largo o se cambió de sitio): buscar en todo el recorrido.
      (along, off) = path.project(lat, lon);
    }
    _last = along;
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
        nextTurn: turn, toTurnM: turn == null ? null : turn.alongM - along, heading: path.bearingAt(along));
  }

  void reset() => _last = null;
}
