import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../app_state.dart';
import '../geo/geo.dart';
import '../geo/live.dart';
import '../geo/route_path.dart';
import '../model/line.dart';
import '../store/store.dart';
import 'help_tip.dart';
import 'line_map.dart';
import 'stop_sheet.dart';

class RouteScreen extends StatefulWidget {
  const RouteScreen({super.key});
  @override
  State<RouteScreen> createState() => _RouteScreenState();
}

class _RouteScreenState extends State<RouteScreen> with SingleTickerProviderStateMixin {
  String? _patternId;
  String? _lineKey;
  var _showMap = true;

  // GPS y modo navegación
  final _map = MapController();
  StreamSubscription<Position>? _gps;
  Position? _pos;
  LiveGuide? _guide;
  LiveFix? _fix;
  var _follow = true;
  String? _gpsMsg;
  double _speed = 0; // m/s
  DateTime? _lastFix;

  // Lo que se ve (se anima hacia el último dato del GPS).
  LatLng? _shown;
  double _heading = 0; // grados desde el norte
  double _zoom = 16;
  late final AnimationController _anim =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..addListener(_tick);
  LatLng? _fromPos, _toPos;
  double _fromHead = 0, _toHead = 0, _fromZoom = 16, _toZoom = 16;

  bool get _navigating => _gps != null && _shown != null;

  @override
  void dispose() {
    _gps?.cancel();
    _anim.dispose();
    WakelockPlus.disable().catchError((_) {});
    super.dispose();
  }

  Future<void> _toggleGps() async {
    if (_gps != null) {
      await _gps!.cancel();
      _anim.stop();
      WakelockPlus.disable().catchError((_) {});
      setState(() {
        _gps = null;
        _pos = null;
        _fix = null;
        _shown = null;
        _gpsMsg = null;
      });
      _map.rotate(0); // vuelve con el norte arriba
      return;
    }
    setState(() => _gpsMsg = 'Buscando tu posición…');
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        setState(() => _gpsMsg = 'Activa la ubicación del móvil para usar el GPS.');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        setState(() => _gpsMsg = 'Para seguirte en el mapa hace falta permitir la ubicación '
            '(en el navegador: icono del candado junto a la dirección).');
        return;
      }
      _follow = true;
      _zoom = _toZoom = 17;
      // La pantalla no se apaga mientras se navega.
      WakelockPlus.enable().catchError((_) {});
      _gps = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 3),
      ).listen(_onPos, onError: (e) => setState(() => _gpsMsg = 'El GPS no responde ($e).'));
      setState(() {});
    } catch (e) {
      setState(() => _gpsMsg = 'No se pudo usar el GPS en este dispositivo ($e).');
    }
  }

  void _onPos(Position p) {
    if (!mounted) return;
    final prev = _pos;
    final fix = _guide?.update(p.latitude, p.longitude);

    // Velocidad: la del GPS o, si no la da (navegador), la calculada.
    var v = p.speed.isFinite && p.speed > 0 ? p.speed : 0.0;
    if (v == 0 && prev != null) {
      final dt = p.timestamp.difference(prev.timestamp).inMilliseconds / 1000;
      if (dt > 0.3) v = distanceM(prev.latitude, prev.longitude, p.latitude, p.longitude) / dt;
    }
    _speed = _speed * 0.5 + v * 0.5;

    // Rumbo: el del recorrido si vamos por él (más estable que el del GPS);
    // si no, el del GPS en marcha o el del último desplazamiento.
    var head = _toHead;
    if (fix != null && fix.offM < 40) {
      head = fix.heading * 180 / math.pi;
    } else if (p.heading.isFinite && p.heading >= 0 && _speed > 2) {
      head = p.heading;
    } else if (prev != null && distanceM(prev.latitude, prev.longitude, p.latitude, p.longitude) > 8) {
      head = bearing([prev.latitude, prev.longitude], [p.latitude, p.longitude]) * 180 / math.pi;
    }

    // Zoom según la velocidad: cerca en ciudad, más lejos en carretera.
    final kmh = _speed * 3.6;
    final zoom = kmh < 20 ? 17.0 : kmh < 50 ? 16.3 : kmh < 80 ? 15.6 : 15.0;

    setState(() {
      _pos = p;
      _fix = fix;
      _gpsMsg = null;
    });
    final target = LatLng(p.latitude, p.longitude);
    if (_shown == null) {
      _shown = target;
      _heading = head;
      _zoom = zoom;
      _toPos = target;
      _toHead = head;
      _toZoom = zoom;
      _applyCamera();
      return;
    }
    _fromPos = _shown;
    _toPos = target;
    _fromHead = _heading;
    _toHead = _fromHead + _angleDiff(_fromHead, head);
    _fromZoom = _zoom;
    _toZoom = zoom;
    // La animación dura casi lo mismo que el hueco entre datos del GPS, para
    // no ir nunca por detrás aunque lleguen muy seguidos.
    final now = DateTime.now();
    final gap = _lastFix == null ? 1000 : now.difference(_lastFix!).inMilliseconds;
    _lastFix = now;
    _anim.duration = Duration(milliseconds: (gap * 0.9).clamp(100, 1000).round());
    _anim.forward(from: 0);
  }

  void _tick() {
    final t = Curves.easeInOut.transform(_anim.value);
    final a = _fromPos!, b = _toPos!;
    setState(() {
      _shown = LatLng(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t);
      _heading = _fromHead + (_toHead - _fromHead) * t;
      _zoom = _fromZoom + (_toZoom - _fromZoom) * t;
    });
    _applyCamera();
  }

  /// Cámara de navegación: el mapa gira para que la marcha vaya hacia arriba
  /// y el autobús queda en la parte de abajo, para ver más calle por delante.
  void _applyCamera() {
    if (!_follow || _shown == null) return;
    try {
      final h = _map.camera.nonRotatedSize.height;
      final mpp = 156543.03 * math.cos(_shown!.latitude * math.pi / 180) / math.pow(2, _zoom);
      final ahead = h * 0.22 * mpp; // metros por delante del autobús
      final r = _heading * math.pi / 180;
      final center = LatLng(_shown!.latitude + ahead * math.cos(r) / 111320,
          _shown!.longitude + ahead * math.sin(r) / (111320 * math.cos(_shown!.latitude * math.pi / 180)));
      _map.moveAndRotate(center, _zoom, -_heading);
    } catch (_) {
      // El mapa aún no está pintado.
    }
  }

  double _angleDiff(double from, double to) {
    var d = (to - from) % 360;
    if (d > 180) d -= 360;
    if (d < -180) d += 360;
    return d;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final line = app.line;
    final key = app.lineKey;
    if (_lineKey != key) {
      _lineKey = key;
      _patternId = null;
    }
    final pattern = line.patternById[_patternId] ?? line.patterns.first;
    final path = routePathOf(pattern, line.stopById);
    if (_guide?.path != path) {
      _guide = LiveGuide(path);
      _fix = _pos == null ? null : _guide!.update(_pos!.latitude, _pos!.longitude);
    }
    final color = lineColor(line);
    final day = today();

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(children: [
        Expanded(
          child: DropdownButton<String>(
            isExpanded: true,
            value: pattern.id,
            items: [
              for (final p in line.patterns)
                DropdownMenuItem(
                    value: p.id,
                    child: Text(patternLabel(line, p), overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _patternId = v),
          ),
        ),
        IconButton(
          tooltip: _showMap ? 'Ver lista' : 'Ver mapa',
          icon: Icon(_showMap ? Icons.list : Icons.map),
          onPressed: () => setState(() => _showMap = !_showMap),
        ),
      ]),
    );

    final stops = [for (final id in pattern.stops) line.stopById[id]!];

    Widget body;
    if (_showMap) {
      final notes = app.store.notes.where((n) => n.line == app.lineKey);
      body = Stack(children: [
        BaseMap(
          key: ValueKey('${line.routeId}|${pattern.id}'),
          controller: _map,
          onUserMove: () {
            if (_follow && _gps != null) setState(() => _follow = false);
          },
          fitPoints: [
            for (final p in path.points) LatLng(p[0], p[1]),
            for (final s in stops) LatLng(s.lat, s.lon),
          ],
          onLongPress: (p) => addNoteDialog(context, lat: p.latitude, lon: p.longitude),
          layers: [
            ...routeLayers(path, color, arrows: !_navigating || _fix == null),
            if (_navigating && _fix != null) ...[
              // Lo ya recorrido, en gris; flechas sólo en lo que queda (3 km).
              PolylineLayer(polylines: [
                Polyline(
                  points: [for (final p in path.slice(0, _fix!.alongM)) LatLng(p[0], p[1])],
                  strokeWidth: 6,
                  color: Colors.grey.shade600,
                ),
              ]),
              RouteArrowsLayer(path: path, color: color, fromM: _fix!.alongM, toM: _fix!.alongM + 3000),
            ],
            MarkerLayer(markers: [
              for (var i = 0; i < stops.length; i++)
                if (i == stops.indexOf(stops[i]))
                  Marker(
                    point: LatLng(stops[i].lat, stops[i].lon),
                    width: i == 0 || i == stops.length - 1 ? 20 : 16,
                    height: i == 0 || i == stops.length - 1 ? 20 : 16,
                    child: GestureDetector(
                      onTap: () => showStopSheet(context, stops[i], pattern),
                      child: stopDot(
                          color: color,
                          suppressed: app.isSuppressed(stops[i].id, day),
                          head: i == 0 || i == stops.length - 1),
                    ),
                  ),
              for (final n in notes)
                Marker(
                  point: LatLng(n.lat, n.lon),
                  width: 28,
                  height: 28,
                  child: GestureDetector(
                    onTap: () => showNoteDialog(context, n),
                    child: const Icon(Icons.warning_amber_rounded,
                        color: Colors.amber, shadows: [Shadow(blurRadius: 4)]),
                  ),
                ),
              if (_shown != null)
                Marker(
                  point: _shown!,
                  width: 40,
                  height: 40,
                  child: Transform.rotate(
                    angle: _heading * math.pi / 180,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.blueAccent,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: const [BoxShadow(blurRadius: 6, color: Colors.black)],
                      ),
                      child: const Icon(Icons.navigation, color: Colors.white, size: 22),
                    ),
                  ),
                ),
            ]),
          ],
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: Column(children: [
            const HelpTip('recorrido'),
            if (path.hasApprox) const HelpTip('tramo_aprox'),
            if (_gps != null) const HelpTip('gps'),
          ]),
        ),
        Positioned(
          right: 12,
          bottom: _gps != null || _gpsMsg != null ? 150 : 16,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (_gps != null && !_follow)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: FloatingActionButton.small(
                  heroTag: 'centrar',
                  tooltip: 'Volver a seguirme',
                  onPressed: () {
                    setState(() => _follow = true);
                    _applyCamera();
                  },
                  child: const Icon(Icons.center_focus_strong),
                ),
              ),
            FloatingActionButton(
              heroTag: 'gps',
              tooltip: _gps == null ? 'Seguir mi posición' : 'Dejar de seguir',
              backgroundColor: _gps == null ? null : Colors.blueAccent,
              onPressed: _toggleGps,
              child: Icon(_gps == null ? Icons.my_location : Icons.location_disabled),
            ),
          ]),
        ),
        if (_gps != null || _gpsMsg != null)
          Positioned(left: 8, right: 8, bottom: 8, child: _gpsPanel(app, pattern, stops, day)),
      ]);
    } else {
      final next = _fix?.nextStop;
      body = ListView.builder(
        itemCount: stops.length,
        itemBuilder: (context, i) {
          final s = stops[i];
          final sup = app.isSuppressed(s.id, day);
          final nNotes = app.store.notes.where((n) => n.stopId == s.id).length;
          final isHead = i == 0 || i == stops.length - 1;
          return ListTile(
            selected: next == i,
            leading: CircleAvatar(
              backgroundColor: sup ? Colors.red : color,
              child: Text('${i + 1}', style: const TextStyle(color: Colors.white)),
            ),
            title: Text(s.name,
                style: TextStyle(
                  decoration: sup ? TextDecoration.lineThrough : null,
                  fontWeight: isHead ? FontWeight.bold : null,
                )),
            subtitle: Text([
              if (next == i) 'PRÓXIMA',
              if (isHead) 'Cabecera',
              if (s.code.isNotEmpty) 'Cód. ${s.code}',
              if (sup) 'SUPRIMIDA',
              if (nNotes > 0) '$nNotes nota(s)',
            ].join(' · ')),
            onTap: () => showStopSheet(context, s, pattern),
          );
        },
      );
    }
    return Column(children: [header, Expanded(child: body)]);
  }

  /// Panel de abajo con la guía: próxima parada, siguiente, avisos útiles.
  Widget _gpsPanel(AppState app, PatternData pattern, List<StopData> stops, DateTime day) {
    final fix = _fix;
    final lines = <Widget>[];
    if (_gpsMsg != null) {
      lines.add(Text(_gpsMsg!, style: const TextStyle(fontSize: 16)));
    } else if (fix != null) {
      final turn = fix.nextTurn;
      if (turn != null && fix.offM < 60) {
        lines.add(Row(children: [
          Icon(
              turn.sharp
                  ? (turn.right ? Icons.turn_sharp_right : Icons.turn_sharp_left)
                  : (turn.right ? Icons.turn_right : Icons.turn_left),
              size: 40,
              color: Colors.lightBlueAccent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
                fix.toTurnM! < 30 ? 'Ahora: ${turn.text}' : 'En ${_m(fix.toTurnM!)}: ${turn.text}',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.lightBlueAccent)),
          ),
        ]));
        lines.add(const Divider(height: 10));
      }
      final n = fix.nextStop;
      if (n == null) {
        lines.add(const Text('Fin del recorrido', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)));
      } else {
        final s = stops[n];
        final sup = app.isSuppressed(s.id, day);
        lines.add(Text('Próxima: ${s.name}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                decoration: sup ? TextDecoration.lineThrough : null)));
        lines.add(Text(
            '${_m(fix.toNextM!)}${n == stops.length - 1 ? ' · cabecera final' : ''}'
            '${n + 1 < stops.length ? ' · después: ${stops[n + 1].name}' : ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16)));
        if (sup) {
          lines.add(const Text('Parada marcada como suprimida: no hay que parar aquí.',
              style: TextStyle(fontSize: 16, color: Colors.orangeAccent)));
        }
      }
      // Notas cerca por delante (a menos de 200 m).
      final pos = _pos!;
      for (final note in app.store.notes.where((x) => x.line == app.lineKey)) {
        if (distanceM(pos.latitude, pos.longitude, note.lat, note.lon) < 200) {
          lines.add(Text('Nota cerca: ${note.text}',
              maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, color: Colors.amber)));
          break;
        }
      }
      if (fix.offM > 80) {
        lines.add(Text(
            'Vas a ${_m(fix.offM)} del recorrido dibujado (puede ser un desvío). '
            'Si vas en el otro sentido, cámbialo arriba.',
            style: const TextStyle(fontSize: 14, color: Colors.white70)));
      }
    } else {
      lines.add(const Text('Esperando señal GPS…', style: TextStyle(fontSize: 16)));
    }
    return Card(
      color: Colors.black.withValues(alpha: 0.85),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: lines),
      ),
    );
  }
}

/// Nombre de una variante: el rótulo del CRTM y, si empieza y acaba en sitios
/// distintos, de dónde a dónde va.
String patternLabel(LineData line, PatternData p) {
  final a = line.stopById[p.stops.first]?.name ?? '';
  final b = line.stopById[p.stops.last]?.name ?? '';
  final name = p.name.replaceFirst(RegExp('^${RegExp.escape(line.shortName)}\\s+', caseSensitive: false), '');
  final route = a == b ? 'circular' : '$a → $b';
  return '${name.isEmpty ? route : '$name · $route'} (${p.stops.length} paradas)';
}

String _m(double m) => m < 1000 ? '${(m / 10).round() * 10} m' : '${(m / 1000).toStringAsFixed(1)} km';

void showNoteDialog(BuildContext context, Note n) {
  showDialog(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(n.kind == 'no_cabe' ? 'No cabe el autobús' : 'Nota'),
      content: Text('${n.text}\n\n${fmtDate(n.createdAt)}'),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cerrar'))],
    ),
  );
}

/// Horas de paso de hoy por la parada en la posición [idx] del patrón.
List<int> passTimesAt(AppState app, PatternData p, int idx, DateTime day) => [
      for (final t in app.tripsOn(day))
        if (t.pattern == p.id && idx < t.times.length) t.times[idx]
    ];
