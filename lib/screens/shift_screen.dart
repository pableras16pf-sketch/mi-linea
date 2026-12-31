import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../model/line.dart';
import '../store/store.dart';
import 'schedule_screen.dart';
import 'help_tip.dart';

/// "Mi turno": lo apunta el propio conductor. La app no usa datos de la empresa.
class ShiftScreen extends StatefulWidget {
  const ShiftScreen({super.key});
  @override
  State<ShiftScreen> createState() => _ShiftScreenState();
}

class _ShiftScreenState extends State<ShiftScreen> {
  DateTime _day = today();
  DateTime? _seen; // último día tocado en Horarios que ya se enseñó

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    // Tras añadir una salida en Horarios, se abre en ese día y no en hoy.
    if (app.shiftDay != null && app.shiftDay != _seen) _day = _seen = app.shiftDay!;
    final line = app.line;
    final key = ymd(_day);
    final shift = app.store.shifts[key];
    final byId = {for (final t in line.trips) t.id: t};
    final trips = [for (final id in shift?.tripIds ?? const <String>[]) if (byId[id] != null) byId[id]!]
      ..sort((a, b) => a.departure.compareTo(b.departure));
    final otherLines = (shift?.tripIds.length ?? 0) - trips.length;
    final reliefs = [...?shift?.reliefs]..sort((a, b) => a.minuteOfDay.compareTo(b.minuteOfDay));
    final isToday = _day == today();
    final now = nowSecs();
    final next = isToday ? trips.where((t) => t.departure >= now).firstOrNull : null;

    // Línea de tiempo: expediciones y relevos mezclados por hora.
    final items = <(int, Widget)>[];
    for (var i = 0; i < trips.length; i++) {
      final t = trips[i];
      final p = line.patternById[t.pattern]!;
      items.add((
        t.departure,
        ListTile(
          leading: const Icon(Icons.directions_bus),
          title: Text('${hhmm(t.departure)} → ${hhmm(t.arrival)}'),
          subtitle: Text(p.name, overflow: TextOverflow.ellipsis),
          onTap: () => showTripSheet(context, t, _day),
        )
      ));
      if (i + 1 < trips.length) {
        final reg = ((trips[i + 1].departure - t.arrival) / 60).round();
        items.add((
          t.arrival + 1,
          Padding(
            padding: const EdgeInsets.only(left: 72),
            child: Text(
              reg < 0 ? 'Se solapan ($reg min): revisa el turno' : 'Regulación en cabecera: $reg min',
              style: TextStyle(color: reg < 3 ? Colors.orange : Colors.green),
            ),
          )
        ));
      }
    }
    for (final r in reliefs) {
      items.add((
        r.minuteOfDay * 60,
        ListTile(
          leading: const Icon(Icons.swap_horiz, color: Colors.lightBlueAccent),
          title: Text('Relevo ${hhmm(r.minuteOfDay * 60)} · ${r.place}'),
          subtitle: r.note.isEmpty ? null : Text(r.note),
          trailing: IconButton(
            icon: const Icon(Icons.delete_outline),
            onPressed: () {
              shift!.reliefs.remove(r);
              app.changed();
            },
          ),
        )
      ));
    }
    items.sort((a, b) => a.$1.compareTo(b.$1));

    return ListView(children: [
      const HelpTip('turno'),
      ListTile(
        leading: const Icon(Icons.calendar_month),
        title: Text('Turno del ${weekdayNames[_day.weekday - 1]} ${fmtDate(_day)}'),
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
            if (d != null) setState(() => _day = d);
          },
        ),
      ),
      if (app.isHoliday(_day) && trips.isNotEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text('Este día está marcado como festivo y tienes salidas apuntadas: '
              'revisa el turno.',
              style: TextStyle(color: Colors.amber)),
        ),
      if (next != null && !app.isHoliday(_day))
        Card(
          margin: const EdgeInsets.all(12),
          child: ListTile(
            leading: const Icon(Icons.timer, size: 36),
            title: Text('Próxima salida ${hhmm(next.departure)}',
                style: Theme.of(context).textTheme.titleLarge),
            subtitle: Text('Faltan ${((next.departure - now) / 60).floor()} min'),
          ),
        ),
      if (otherLines > 0)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text('Además tienes $otherLines salida(s) de otras líneas: cambia de línea arriba para verlas.',
              style: const TextStyle(color: Colors.amber)),
        ),
      if (items.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Text('Turno vacío. Añade tus salidas desde "Horarios" '
              '(toca una salida → "Añadir a mi turno") y tus relevos con el botón de abajo.'),
        ),
      for (final it in items) it.$2,
      Padding(
        padding: const EdgeInsets.all(16),
        child: OutlinedButton.icon(
          icon: const Icon(Icons.swap_horiz),
          label: const Text('Añadir relevo'),
          onPressed: () => _addRelief(context, key),
        ),
      ),
    ]);
  }

  Future<void> _addRelief(BuildContext context, String key) async {
    final app = AppScope.of(context);
    final t = await showTimePicker(
        context: context, helpText: 'Elige la hora', confirmText: 'Aceptar', initialTime: TimeOfDay.now());
    if (t == null || !context.mounted) return;
    final place = TextEditingController();
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Relevo a las ${t.format(ctx)}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: place, decoration: const InputDecoration(labelText: 'Lugar')),
          TextField(controller: note, decoration: const InputDecoration(labelText: 'Nota (opcional)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar')),
        ],
      ),
    );
    if (ok != true) return;
    final s = app.store.shifts.putIfAbsent(key, () => Shift(date: key, tripIds: [], reliefs: []));
    s.reliefs.add(Relief(minuteOfDay: t.hour * 60 + t.minute, place: place.text.trim(), note: note.text.trim()));
    app.changed();
  }
}
