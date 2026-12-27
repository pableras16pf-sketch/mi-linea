import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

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

class _RouteScreenState extends State<RouteScreen> {
  String? _patternId;
  String? _lineKey;
  var _showMap = true;

  // GPS
  final _map = MapController();
  StreamSubscription<Position>? _gps;
  Position? _pos;
  LiveGuide? _guide;
  LiveFix? _fix;
  var _follow = true;
  String? _gpsMsg;

  @override
  void dispose() {
    _gps?.cancel();
    super.dispose();
  }

  Future<void> _toggleGps() async {
    if (_gps != null) {
      await _gps!.cancel();
      setState(() {
        _gps = null;
        _pos = null;
        _fix = null;
        _gpsMsg = null;
      });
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
      _gps = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 5),
      ).listen(_onPos, onError: (e) => setState(() => _gpsMsg = 'El GPS no responde ($e).'));
      setState(() {});
    } catch (e) {
      setState(() => _gpsMsg = 'No se pudo usar el GPS en este dispositivo ($e).');
    }
  }

  void _onPos(Position p) {
    if (!mounted) return;
    final fix = _guide?.update(p.latitude, p.longitude);
    setState(() {
      _pos = p;
      _fix = fix;
      _gpsMsg = null;
    });
    if (_follow) _map.move(LatLng(p.latitude, p.longitude), _map.camera.zoom < 15 ? 16 : _map.camera.zoom);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final line = app.line;
    final key = AppState.keyOf(line);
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
      final notes = app.store.notes.where((n) => n.line == line.shortName);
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
            ...routeLayers(path, color),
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
              if (_pos != null)
                Marker(
                  point: LatLng(_pos!.latitude, _pos!.longitude),
                  width: 26,
                  height: 26,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.blueAccent,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 3),
                      boxShadow: const [BoxShadow(blurRadius: 6, color: Colors.black)],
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
                    if (_pos != null) _map.move(LatLng(_pos!.latitude, _pos!.longitude), 16);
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
      for (final note in app.store.notes.where((x) => x.line == app.line.shortName)) {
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
