import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../geo/gpx.dart';
import '../model/line.dart';
import '../store/store.dart';
import 'line_map.dart';

/// Rutas grabadas por compañeros (GPX exportado de Wikiloc u otra app de GPS).
/// Se importan a mano, una a una: la app no se conecta a Wikiloc.
class TracksScreen extends StatelessWidget {
  const TracksScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final tracks = [...app.store.tracks]
      ..sort((a, b) => (b.recordedAt ?? b.importedAt).compareTo(a.recordedAt ?? a.importedAt));
    return ListView(children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text('Importa el GPX de una ruta grabada (por ejemplo, exportado desde '
            'Wikiloc). La app la compara con el recorrido oficial del CRTM y te '
            'marca dónde se separa y cuánto se tardó entre paradas.'),
      ),
      Padding(
        padding: const EdgeInsets.all(12),
        child: FilledButton.icon(
          icon: const Icon(Icons.upload_file),
          label: const Text('Importar GPX'),
          onPressed: () => _import(context),
        ),
      ),
      for (final t in tracks)
        ListTile(
          leading: const Icon(Icons.timeline),
          title: Text(t.name.isEmpty ? 'Ruta sin nombre' : t.name),
          subtitle: Text([
            if (t.author.isNotEmpty) 'De ${t.author}',
            t.recordedAt != null ? 'Grabada ${fmtDate(t.recordedAt!.toLocal())}' : 'Sin fecha de grabación',
            '${t.points.length} puntos',
          ].join(' · ')),
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => TrackDetailScreen(track: t))),
        ),
    ]);
  }

  Future<void> _import(BuildContext context) async {
    final app = AppScope.of(context);
    final file = await FilePicker.pickFile();
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (!context.mounted) return;
    ({String name, List<TrackPoint> points}) gpx;
    try {
      gpx = parseGpx(utf8.decode(bytes, allowMalformed: true));
      if (gpx.points.length < 2) throw const FormatException('El GPX no tiene puntos');
    } catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('No es un GPX válido: $e')));
      return;
    }
    final author = TextEditingController();
    final name = TextEditingController(text: gpx.name.isNotEmpty ? gpx.name : file.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Guardar ruta'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Nombre')),
          TextField(
              controller: author,
              decoration: const InputDecoration(labelText: '¿Quién la grabó? (opcional)')),
          const SizedBox(height: 8),
          const Text('Importa sólo rutas tuyas o que el compañero te haya pasado.',
              style: TextStyle(fontSize: 12)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar')),
        ],
      ),
    );
    if (ok != true) return;
    app.store.tracks.add(Track(
      id: newId(),
      name: name.text.trim(),
      author: author.text.trim(),
      importedAt: DateTime.now(),
      points: gpx.points,
    ));
    await app.changed();
  }
}

class TrackDetailScreen extends StatelessWidget {
  final Track track;
  const TrackDetailScreen({super.key, required this.track});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final line = app.line;
    final cmp = compareTrack(track, line);
    final pattern = cmp.pattern;
    final pts = [for (final p in track.points) LatLng(p.lat, p.lon)];
    final rec = track.recordedAt;
    final ageDays = rec == null ? null : DateTime.now().difference(rec).inDays;

    // Tiempo programado entre paradas: mediana de las expediciones del patrón.
    Map<String, int> scheduledFromStart = {};
    if (pattern != null) {
      final ts = line.trips.where((t) => t.pattern == pattern.id).toList();
      if (ts.isNotEmpty) {
        final mid = ts[ts.length ~/ 2];
        for (var i = 0; i < pattern.stops.length; i++) {
          scheduledFromStart.putIfAbsent(pattern.stops[i], () => mid.times[i] - mid.times.first);
        }
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(track.name.isEmpty ? 'Ruta' : track.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Borrar ruta',
            onPressed: () {
              app.store.tracks.removeWhere((t) => t.id == track.id);
              app.changed();
              Navigator.pop(context);
            },
          ),
        ],
      ),
      body: ListView(children: [
        SizedBox(
          height: 320,
          child: BaseMap(fitPoints: pts, layers: [
            if (pattern != null)
              PolylineLayer(polylines: [
                Polyline(
                    points: [for (final p in pattern.shape) LatLng(p[0], p[1])],
                    strokeWidth: 7,
                    color: lineColor(line).withValues(alpha: 0.6)),
              ]),
            PolylineLayer(polylines: [
              Polyline(points: pts, strokeWidth: 3, color: Colors.lightGreenAccent),
              for (final s in cmp.offRoute)
                Polyline(points: pts.sublist(s.from, s.to + 1), strokeWidth: 5, color: Colors.orange),
            ]),
          ]),
        ),
        const Padding(
          padding: EdgeInsets.all(8),
          child: Text('Rojo: recorrido oficial CRTM · Verde: ruta grabada · Naranja: tramos donde se separa'),
        ),
        if (ageDays != null && ageDays > 180)
          Card(
            color: Colors.orange.shade900,
            margin: const EdgeInsets.all(12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text('Grabada hace ${(ageDays / 30).round()} meses: el recorrido puede '
                  'haber cambiado. Fíate del trazado oficial y usa esta ruta sólo como pista.'),
            ),
          ),
        ListTile(
          title: Text('Coincide con: ${pattern?.name ?? '—'}'),
          subtitle: Text('${cmp.onRoutePct.toStringAsFixed(0)} % de la grabación va por el recorrido oficial · '
              'cubre el ${cmp.coveragePct.toStringAsFixed(0)} % del trazado oficial'),
        ),
        if (cmp.offRoute.isNotEmpty) ...[
          const ListTile(title: Text('Tramos fuera del recorrido oficial')),
          for (final s in cmp.offRoute)
            ListTile(
              dense: true,
              leading: const Icon(Icons.alt_route, color: Colors.orange),
              title: Text('${s.lengthM.round()} m, hasta ${s.maxDistanceM.round()} m del trazado'),
              subtitle: Text('${_when(track, s.from)} · puede ser un desvío, un recorrido antiguo o error de GPS'),
            ),
        ],
        if (cmp.passages.length >= 2) ...[
          const ListTile(title: Text('Tiempos entre paradas (grabado vs. horario)')),
          for (var i = 1; i < cmp.passages.length; i++)
            _passageTile(line, cmp.passages[i - 1], cmp.passages[i], scheduledFromStart),
        ] else
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('La grabación no tiene horas o no pasa cerca de las paradas: '
                'no se pueden calcular tiempos.'),
          ),
        const SizedBox(height: 24),
      ]),
    );
  }

  String _when(Track t, int idx) {
    final time = t.points[idx].time;
    return time == null ? 'sin hora' : 'a las ${hhmm(time.toLocal().hour * 3600 + time.toLocal().minute * 60)}';
  }

  Widget _passageTile(LineData line, StopPassage a, StopPassage b, Map<String, int> sched) {
    final real = b.time.difference(a.time).inSeconds;
    final plan = (sched[b.stopId] != null && sched[a.stopId] != null)
        ? sched[b.stopId]! - sched[a.stopId]!
        : null;
    final diff = plan == null ? null : ((real - plan) / 60).round();
    return ListTile(
      dense: true,
      title: Text('${line.stopById[a.stopId]?.name} → ${line.stopById[b.stopId]?.name}'),
      subtitle: Text('Grabado ${(real / 60).toStringAsFixed(1)} min'
          '${plan != null ? ' · horario ${(plan / 60).toStringAsFixed(1)} min' : ''}'),
      trailing: diff == null || diff.abs() < 2
          ? null
          : Text(diff > 0 ? '+$diff min' : '$diff min',
              style: TextStyle(color: diff > 0 ? Colors.orange : Colors.green)),
    );
  }
}
