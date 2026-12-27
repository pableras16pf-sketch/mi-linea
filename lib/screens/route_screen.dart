import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../model/line.dart';
import 'line_map.dart';
import 'stop_sheet.dart';
import '../store/store.dart';

class RouteScreen extends StatefulWidget {
  const RouteScreen({super.key});
  @override
  State<RouteScreen> createState() => _RouteScreenState();
}

class _RouteScreenState extends State<RouteScreen> {
  String? _patternId;
  var _showMap = true;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final line = app.line;
    final pattern = line.patternById[_patternId] ?? line.patterns.first;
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
                    child: Text('${p.name} (${p.stops.length} paradas)',
                        overflow: TextOverflow.ellipsis)),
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
          fitPoints: [for (final p in pattern.shape) LatLng(p[0], p[1])],
          onLongPress: (p) => addNoteDialog(context, lat: p.latitude, lon: p.longitude),
          layers: [
            PolylineLayer(polylines: [
              Polyline(
                points: [for (final p in pattern.shape) LatLng(p[0], p[1])],
                strokeWidth: 5,
                color: color,
              ),
            ]),
            MarkerLayer(markers: [
              for (final s in stops.toSet())
                Marker(
                  point: LatLng(s.lat, s.lon),
                  width: 30,
                  height: 30,
                  child: GestureDetector(
                    onTap: () => showStopSheet(context, s, pattern),
                    child: Icon(
                      app.isSuppressed(s.id, day) ? Icons.block : Icons.directions_bus,
                      color: app.isSuppressed(s.id, day) ? Colors.red : Colors.white,
                      shadows: const [Shadow(blurRadius: 4)],
                    ),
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
            ]),
          ],
        ),
        const Positioned(
          left: 8,
          bottom: 8,
          child: Card(
            child: Padding(
              padding: EdgeInsets.all(6),
              child: Text('Mantén pulsado el mapa para añadir una nota'),
            ),
          ),
        ),
      ]);
    } else {
      body = ListView.builder(
        itemCount: stops.length,
        itemBuilder: (context, i) {
          final s = stops[i];
          final sup = app.isSuppressed(s.id, day);
          final nNotes = app.store.notes.where((n) => n.stopId == s.id).length;
          final isHead = i == 0 || i == stops.length - 1;
          return ListTile(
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
}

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
List<int> passTimesAt(LineData line, PatternData p, int idx, DateTime day) => [
      for (final t in line.tripsOn(day))
        if (t.pattern == p.id && idx < t.times.length) t.times[idx]
    ];
