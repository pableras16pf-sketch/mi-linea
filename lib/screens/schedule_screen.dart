import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../model/line.dart';
import '../store/store.dart';

class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key});
  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  DateTime _day = today();
  final _scroll = ScrollController();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final line = app.line;
    final trips = line.tripsOn(_day);
    final isToday = _day == today();
    final now = nowSecs();
    final nextIdx = isToday ? trips.indexWhere((t) => t.departure >= now) : -1;
    final shift = app.store.shifts[ymd(_day)];
    final firstStop = line.stopById[line.patterns.first.stops.first];

    return Column(children: [
      ListTile(
        leading: const Icon(Icons.calendar_month),
        title: Text('${weekdayNames[_day.weekday - 1]} ${fmtDate(_day)}'),
        subtitle: Text('${trips.length} salidas desde ${firstStop?.name ?? 'cabecera'}'),
        trailing: TextButton(
          child: const Text('Cambiar'),
          onPressed: () async {
            final d = await showDatePicker(
                context: context,
                initialDate: _day,
                firstDate: today().subtract(const Duration(days: 30)),
                lastDate: today().add(const Duration(days: 400)));
            if (d != null) setState(() => _day = d);
          },
        ),
      ),
      if (!line.hasHolidayExceptions)
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text('Ojo: los datos del CRTM no traen festivos para esta línea. '
              'En festivo confirma el servicio con la empresa.',
              style: TextStyle(color: Colors.amber)),
        ),
      const Divider(),
      Expanded(
        child: trips.isEmpty
            ? Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('No hay servicio programado este día.'),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    child: const Text('Ir al próximo día con servicio'),
                    onPressed: () {
                      for (var i = 1; i <= 60; i++) {
                        final d = _day.add(Duration(days: i));
                        if (line.tripsOn(d).isNotEmpty) {
                          setState(() => _day = d);
                          return;
                        }
                      }
                    },
                  ),
                ]),
              )
            : ListView.builder(
                controller: _scroll,
                itemCount: trips.length,
                itemBuilder: (context, i) {
                  final t = trips[i];
                  final p = line.patternById[t.pattern]!;
                  final mine = shift?.tripIds.contains(t.id) ?? false;
                  final past = isToday && t.departure < now;
                  return ListTile(
                    selected: i == nextIdx,
                    leading: Text(hhmm(t.departure),
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                            color: past ? Colors.grey : null)),
                    title: Text(p.name, overflow: TextOverflow.ellipsis),
                    subtitle: Text('Llega ${hhmm(t.arrival)} · '
                        '${((t.arrival - t.departure) / 60).round()} min'
                        '${i == nextIdx ? ' · PRÓXIMA' : ''}'),
                    trailing: mine ? const Icon(Icons.badge, color: Colors.green) : null,
                    onTap: () => showTripSheet(context, t, _day),
                  );
                },
              ),
      ),
    ]);
  }
}

void showTripSheet(BuildContext context, TripData trip, DateTime day) {
  final app = AppScope.of(context);
  final line = app.line;
  final p = line.patternById[trip.pattern]!;
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      final key = ymd(day);
      final shift = app.store.shifts[key];
      final mine = shift?.tripIds.contains(trip.id) ?? false;
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.95,
        builder: (ctx, sc) => Column(children: [
          ListTile(
            title: Text('Salida ${hhmm(trip.departure)} · ${p.name}'),
            subtitle: Text('${fmtDate(day)} · llegada ${hhmm(trip.arrival)}'),
            trailing: FilledButton.tonal(
              child: Text(mine ? 'Quitar de mi turno' : 'Añadir a mi turno'),
              onPressed: () {
                final s = app.store.shifts.putIfAbsent(
                    key, () => Shift(date: key, tripIds: [], reliefs: []));
                mine ? s.tripIds.remove(trip.id) : s.tripIds.add(trip.id);
                app.changed();
                Navigator.pop(ctx);
              },
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              controller: sc,
              itemCount: p.stops.length,
              itemBuilder: (ctx, i) {
                final s = line.stopById[p.stops[i]]!;
                final sup = app.isSuppressed(s.id, day);
                return ListTile(
                  dense: true,
                  leading: Text(hhmm(trip.times[i]),
                      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
                  title: Text(s.name,
                      style: TextStyle(decoration: sup ? TextDecoration.lineThrough : null)),
                  trailing: sup ? const Text('SUPRIMIDA', style: TextStyle(color: Colors.red)) : null,
                );
              },
            ),
          ),
        ]),
      );
    },
  );
}
