import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../model/line.dart';
import '../store/store.dart';
import 'route_screen.dart';
import 'errors_screen.dart';

void showStopSheet(BuildContext context, StopData stop, PatternData pattern) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _StopSheet(stop: stop, pattern: pattern),
  );
}

class _StopSheet extends StatelessWidget {
  final StopData stop;
  final PatternData pattern;
  const _StopSheet({required this.stop, required this.pattern});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final day = today();
    final now = nowSecs();
    final idxs = [for (var i = 0; i < pattern.stops.length; i++) if (pattern.stops[i] == stop.id) i];
    final times = <int>{for (final i in idxs) ...passTimesAt(app, pattern, i, day)}.toList()..sort();
    final next = times.where((t) => t >= now).take(6).toList();
    final sup = app.store.suppressions.where((s) => s.stopId == stop.id && s.activeOn(day)).toList();
    final notes = app.store.notes.where((n) => n.stopId == stop.id).toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.55,
      maxChildSize: 0.9,
      builder: (context, sc) => ListView(controller: sc, padding: const EdgeInsets.all(16), children: [
        Text(stop.name, style: Theme.of(context).textTheme.titleLarge),
        if (stop.code.isNotEmpty) Text('Código de parada ${stop.code}'),
        const SizedBox(height: 12),
        if (sup.isNotEmpty)
          Card(
            color: Colors.red.shade900,
            child: ListTile(
              leading: const Icon(Icons.block),
              title: const Text('Parada suprimida'),
              subtitle: Text('${sup.first.reason}\n'
                  'Desde ${fmtDate(sup.first.from)}'
                  '${sup.first.until != null ? ' hasta ${fmtDate(sup.first.until!)}' : ''}'),
            ),
          ),
        Text('Próximos pasos hoy (horario teórico)', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(
            app.isHoliday(day) && times.isEmpty
                ? 'Hoy es festivo (${app.holidayLabel(day)}): sin servicio según los datos.'
                : next.isEmpty
                    ? 'No hay más pasos hoy en este recorrido.'
                    : next.map(hhmm).join('   '),
            style: Theme.of(context).textTheme.headlineSmall),
        const Divider(height: 24),
        Text('Notas', style: Theme.of(context).textTheme.titleSmall),
        if (notes.isEmpty) const Text('Sin notas.'),
        for (final n in notes)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.warning_amber_rounded, color: Colors.amber),
            title: Text(n.text),
            subtitle: Text('${noteKinds[n.kind] ?? n.kind} · ${fmtDate(n.createdAt)}'),
          ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(
            icon: const Icon(Icons.add_comment),
            label: const Text('Añadir nota'),
            onPressed: () => addNoteDialog(context, lat: stop.lat, lon: stop.lon, stopId: stop.id),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.report_problem_outlined),
            label: const Text('Avisar de un error'),
            onPressed: () => editErrorDialog(context, stopId: stop.id),
          ),
          if (sup.isEmpty)
            OutlinedButton.icon(
              icon: const Icon(Icons.block),
              label: const Text('Marcar suprimida'),
              onPressed: () => _suppressDialog(context, stop),
            )
          else
            OutlinedButton.icon(
              icon: const Icon(Icons.check),
              label: const Text('Quitar supresión'),
              onPressed: () {
                app.store.suppressions.removeWhere((s) => s.stopId == stop.id && s.activeOn(day));
                app.changed();
                Navigator.pop(context);
              },
            ),
        ]),
      ]),
    );
  }
}

Future<void> _suppressDialog(BuildContext context, StopData stop) async {
  final app = AppScope.of(context);
  final reason = TextEditingController();
  DateTime? until;
  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSt) => AlertDialog(
        title: const Text('Parada suprimida'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: reason,
            decoration: const InputDecoration(labelText: 'Motivo (obras, desvío...)'),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: Text(until == null ? 'Sin fecha de fin' : 'Hasta ${fmtDate(until!)}')),
            TextButton(
              child: const Text('Fecha fin'),
              onPressed: () async {
                final d = await showDatePicker(
                    context: ctx,
                    helpText: 'Elige el día',
                    confirmText: 'Aceptar',
                    firstDate: today(),
                    lastDate: today().add(const Duration(days: 730)));
                if (d != null) setSt(() => until = d);
              },
            ),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              app.store.suppressions.add(Suppression(
                  stopId: stop.id, from: today(), until: until, reason: reason.text.trim()));
              app.changed();
              Navigator.pop(ctx);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  );
}

Future<void> addNoteDialog(BuildContext context,
    {required double lat, required double lon, String? stopId}) async {
  final app = AppScope.of(context);
  final text = TextEditingController();
  var kind = 'giro';
  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSt) => AlertDialog(
        title: const Text('Nueva nota'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButton<String>(
            isExpanded: true,
            value: kind,
            items: [
              for (final e in noteKinds.entries) DropdownMenuItem(value: e.key, child: Text(e.value))
            ],
            onChanged: (v) => setSt(() => kind = v!),
          ),
          TextField(
            controller: text,
            autofocus: true,
            maxLines: 3,
            decoration: const InputDecoration(
                hintText: 'Ej.: giro cerrado, abrirse por la izquierda; atasco 7:45-8:15'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              if (text.text.trim().isEmpty) return;
              app.store.notes.add(Note(
                id: newId(),
                line: app.lineKey,
                stopId: stopId,
                lat: lat,
                lon: lon,
                kind: kind,
                text: text.text.trim(),
                createdAt: DateTime.now(),
              ));
              app.changed();
              Navigator.pop(ctx);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  );
}
