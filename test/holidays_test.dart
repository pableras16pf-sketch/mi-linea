import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linea_conductor/app_state.dart';
import 'package:linea_conductor/gtfs/extract.dart';
import 'package:linea_conductor/model/holidays.dart';
import 'package:linea_conductor/model/line.dart';
import 'package:linea_conductor/store/store.dart';

import 'gtfs_test.dart' show miniGtfs;

Future<AppState> stateFor(LineData line) async =>
    AppState(line, await AppStore.open(backend: MemoryBackend()));

void main() {
  test('lista oficial 2027: 12 de la Comunidad + 2 locales de Getafe', () {
    expect(officialHolidays.where((h) => h.scope == HolidayScope.regional).length, 12);
    expect(officialHolidays.where((h) => h.municipality == 'Getafe').map((h) => h.date),
        ['20270506', '20270517']);
    for (final h in officialHolidays) {
      expect(RegExp(r'^2027\d{4}$').hasMatch(h.date), isTrue);
      expect(h.source, isNotEmpty);
    }
  });

  test('Pi2: sin servicio en festivo oficial y local, normal el día siguiente', () async {
    final line = LineData.fromJson(jsonDecode(File('assets/lines/PI2.json').readAsStringSync()));
    final app = await stateFor(line);
    expect(app.config.municipality, 'Getafe');
    final sanJose = DateTime(2027, 3, 19); // viernes
    expect(line.tripsOn(sanJose), isNotEmpty); // el GTFS no lo sabe
    expect(app.tripsOn(sanJose), isEmpty);
    expect(app.holidayLabel(sanJose), 'San José');
    expect(app.tripsOn(DateTime(2027, 5, 6)), isEmpty); // local de Getafe
    expect(app.tripsOn(DateTime(2027, 5, 7)), isNotEmpty);
    expect(app.missingHolidayData(DateTime(2028, 1, 3)), isTrue);
  });

  test('otra línea sin configurar: en festivo, horario de domingo', () async {
    // Línea L1 del GTFS de prueba con un servicio de lunes a viernes y otro de domingo.
    final files = miniGtfs();
    files['trips.txt'] = '${files['trips.txt']}R2,DOM,X2,Otra,,S9\n';
    files['stop_times.txt'] = '${files['stop_times.txt']}X2,10:00:00,10:00:00,Z,1\n';
    files['calendar.txt'] = '${files['calendar.txt']}DOM,0,0,0,0,0,0,1,20261201,20271231\n';
    final line = extractLine(files, 'L1')!;
    final app = await stateFor(line);
    expect(app.config.holidayPolicy, HolidayPolicy.sundaySchedule);
    expect(app.config.policyConfirmed, isFalse);
    final juevesSanto = DateTime(2027, 3, 25); // jueves: X1 circula de lunes a jueves
    expect(line.tripsOn(juevesSanto).map((t) => t.id), ['X1']); // laborable
    expect(app.tripsOn(juevesSanto).map((t) => t.id), ['X2']); // domingo
    // Sin municipio: no aplica el local de Getafe.
    expect(app.tripsOn(DateTime(2027, 5, 6)).map((t) => t.id), ['X1']);
  });
}
