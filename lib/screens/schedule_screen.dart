import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../model/holidays.dart';
import '../model/line.dart';
import '../store/store.dart';
import 'help_tip.dart';

class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key});
  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  DateTime _day = today();
  var _showAnyway = false; // ver el horario aunque el día esté marcado festivo
  final _scroll = ScrollController();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final line = app.line;
    final holiday = app.isHoliday(_day);
    final trips = holiday && _showAnyway ? line.tripsOn(_day) : app.tripsOn(_day);
    final isToday = _day == today();
    final now = nowSecs();
    final nextIdx = isToday ? trips.indexWhere((t) => t.departure >= now) : -1;
    final shift = app.store.shifts[ymd(_day)];

    return Column(children: [
      const HelpTip('horarios'),
      ListTile(
        leading: const Icon(Icons.calendar_month),
        title: Text('${weekdayNames[_day.weekday - 1]} ${fmtDate(_day)}'),
        subtitle: Text('${trips.length} expediciones'),
        trailing: TextButton(
          child: const Text('Cambiar'),
          onPressed: () async {
            final d = await showDatePicker(
                context: context,
                helpText: 'Elige el día',
                confirmText: 'Aceptar',
                initialDate: _day,
                firstDate: today().subtract(const Duration(days: 30)),
                lastDate: today().add(const Duration(days: 400)));
            if (d != null) {
              setState(() {
                _day = d;
                _showAnyway = false;
              });
            }
          },
        ),
      ),
      if (holiday)
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          color: Colors.amber.shade900,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Festivo: ${app.holidayLabel(_day)}',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              Text(_showAnyway
                  ? 'Abajo, el horario normal de este día de la semana.'
                  : app.config.holidayPolicy == HolidayPolicy.noService
                      ? 'La línea no circula en festivo'
                          '${app.config.policyConfirmed ? ' (confirmado por conductores)' : ''}.'
                      : app.line.hasRegularSunday
                          ? 'Se muestra el horario de domingo'
                              '${app.config.policyConfirmed ? '' : ' (sin confirmar para esta línea)'}.'
                          : 'Se muestra el horario de domingos y festivos (ver nota).'),
              if (app.officialHoliday(_day) case final o?)
                Text('Fuente: ${o.source}', style: const TextStyle(fontSize: 12)),
              Wrap(spacing: 8, children: [
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: () => setState(() => _showAnyway = !_showAnyway),
                  child: Text(_showAnyway ? 'Ocultar' : 'Ver horario normal'),
                ),
                if (app.isUserHoliday(_day))
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    onPressed: () {
                      _showAnyway = false;
                      app.setHoliday(_day, false);
                    },
                    child: const Text('Quitar festivo'),
                  ),
              ]),
            ]),
          ),
        )
      else
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(children: [
            Expanded(
              child: Text(
                  app.missingHolidayData(_day)
                      ? 'No hay festivos oficiales cargados para ${_day.year}. Márcalos tú.'
                      : app.missingLocalHolidays(_day) != null
                          ? 'Festivos de la Comunidad de ${_day.year} incluidos. Faltan las 2 fiestas '
                              'locales de ${app.missingLocalHolidays(_day)} (aún sin publicar): márcalas tú.'
                          : 'Festivos oficiales de ${_day.year} incluidos. '
                              'Si falta alguno, márcalo.',
                  style: const TextStyle(color: Colors.amber, fontSize: 13)),
            ),
            TextButton(
              onPressed: () => app.setHoliday(_day, true),
              child: const Text('Marcar festivo'),
            ),
          ]),
        ),
      if (_showAnyway ? null : app.scheduleNote(_day) case final note?)
        Card(
          margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          color: Colors.blueGrey.shade800,
          child: ListTile(
            leading: const Icon(Icons.info_outline, color: Colors.amber),
            title: Text(note, style: const TextStyle(fontSize: 14)),
          ),
        ),
      const Divider(),
      Expanded(
        child: trips.isEmpty
            ? Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(holiday
                      ? 'Festivo: sin servicio en esta línea según los datos.'
                      : 'No hay servicio programado este día según los datos del CRTM.'),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    child: const Text('Ir al próximo día con servicio'),
                    onPressed: () {
                      for (var i = 1; i <= 60; i++) {
                        final d = _day.add(Duration(days: i));
                        if (app.tripsOn(d).isNotEmpty) {
                          setState(() {
                            _day = d;
                            _showAnyway = false;
                          });
                          return;
                        }
                      }
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          content: Text('No hay servicio en los próximos 60 días según los datos.')));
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
                    title: Text(
                        '${line.stopById[p.stops.first]?.name ?? ''} → ${line.stopById[p.stops.last]?.name ?? ''}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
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
                app.shiftDay = day;
                app.changed();
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(SnackBar(
                      content: Text(mine
                          ? 'Quitada del turno del ${fmtDate(day)}'
                          : 'Añadida al turno del ${fmtDate(day)}: ${hhmm(trip.departure)}')));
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
