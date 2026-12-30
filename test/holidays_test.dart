import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linea_conductor/app_state.dart';
import 'package:linea_conductor/gtfs/extract.dart';
import 'package:linea_conductor/model/holidays.dart';
import 'package:linea_conductor/model/line.dart';
import 'package:linea_conductor/model/line_index.dart';
import 'package:linea_conductor/store/store.dart';

import 'gtfs_test.dart' show miniGtfs;

Future<AppState> stateFor(LineData line) async =>
    AppState(line, await AppStore.open(backend: MemoryBackend()));

void main() {
  mainDomingos();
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

List<LineIndexEntry> _index() => [
      for (final e in jsonDecode(File('assets/lines/index.json').readAsStringSync()) as List)
        LineIndexEntry.fromJson(e)
    ];

LineData _read(String key) => LineData.fromJson(jsonDecode(File('assets/lines/$key.json').readAsStringSync()));

Future<AppState> _app(String key, [AppStore? store]) async =>
    AppState(_read(key), store ?? await AppStore.open(backend: MemoryBackend()), index: _index());

void mainDomingos() {
  test('VCM sin domingo propio: domingos y festivos con la plantilla del 8/12/2026', () async {
    final app = await _app('441');
    expect(app.line.hasRegularSunday, isFalse);
    final reyes = DateTime(2027, 1, 6); // festivo, miércoles
    expect(app.tripsOn(reyes).length, 116);
    expect(app.scheduleNote(reyes), contains('08/12/2026'));
    final domingo = DateTime(2027, 1, 10);
    expect(app.line.tripsOn(domingo), isEmpty); // el GTFS no trae domingo
    expect(app.tripsOn(domingo).length, 116);
    expect(app.scheduleNote(domingo), contains('Sin confirmar'));
    // Un laborable normal no lleva nota.
    expect(app.scheduleNote(DateTime(2027, 1, 12)), isNull);
  });

  test('nocturnas: la nota avisa de que la madrugada del domingo puede ser distinta', () async {
    final domingo = DateTime(2027, 1, 10);
    expect((await _app('N807')).scheduleNote(domingo), contains('Línea nocturna'));
    expect((await _app('441')).scheduleNote(domingo), isNot(contains('nocturna')));
  });

  test('datos descargados o de la app: gana el GTFS más nuevo y, si es el mismo, la corrección', () {
    LineMeta m(String feed, int rev) =>
        LineMeta(publisher: '', feedVersion: feed, generatedAt: '', sourceUrl: '', revision: rev);
    expect(m('20261205', 0).atLeast(m('20261205', 1)), isFalse); // descargados sin corregir
    expect(m('20261205', 1).atLeast(m('20261205', 1)), isTrue);
    expect(m('20270110', 0).atLeast(m('20261205', 1)), isTrue);
    expect(m('20261101', 1).atLeast(m('20261205', 1)), isFalse);
    expect(_read('441').meta.revision, dataRevision);
    expect(LineMeta.fromJson({'feedVersion': '20261205'}).revision, 0); // copias antiguas
  });

  test('líneas que no circularon el 8/12/2026: sin servicio, diciéndolo', () async {
    final app = await _app('5');
    final domingo = DateTime(2027, 1, 10);
    expect(app.tripsOn(domingo), isEmpty);
    expect(app.scheduleNote(domingo), contains('Sin servicio según los datos del 08/12/2026'));
  });

  test('428 con domingo propio; los viernes, aviso de horarios superpuestos', () async {
    final app = await _app('428');
    expect(app.line.hasRegularSunday, isTrue);
    expect(app.tripsOn(DateTime(2027, 1, 10)), isNotEmpty);
    expect(app.scheduleNote(DateTime(2027, 1, 10)), isNull);
    expect(app.line.overlapOn(DateTime(2027, 1, 8)), isTrue); // viernes
    expect(app.scheduleNote(DateTime(2027, 1, 8)), contains('superpuestos'));
    expect(app.line.overlapOn(DateTime(2027, 1, 7)), isFalse); // jueves
  });

  test('ninguna otra línea tiene horarios superpuestos ni horas que vayan hacia atrás', () {
    for (final e in _index()) {
      final l = _read(e.key);
      for (var i = 0; i < 7; i++) {
        final d = DateTime(2027, 1, 11).add(Duration(days: i));
        expect(l.overlapOn(d), e.key == '428' && d.weekday == 5, reason: '${e.key} $d');
      }
      for (final t in l.trips) {
        for (var i = 1; i < t.times.length; i++) {
          expect(t.times[i], greaterThanOrEqualTo(t.times[i - 1]), reason: '${e.key} ${t.id}');
        }
      }
    }
  });

  test('horas desplazadas una hora: se corrigen sólo si encajan', () {
    expect(fixHourShifts([100, 200, 300 - 3600, 400]), [100, 200, 300, 400]);
    expect(fixHourShifts([100, 200 + 3600, 300]), [100, 200, 300]);
    expect(fixHourShifts([40000, 40300, 40000 - 3600 + 700]), [40000, 40300, 40700]); // llegada final
    expect(fixHourShifts([100, 50, 300]), [100, 50, 300]); // no encaja: se deja
  });

  test('festivo marcado a mano: por municipio en urbanas y por línea en interurbanas', () async {
    final store = await AppStore.open(backend: MemoryBackend());
    final d = DateTime(2027, 6, 10); // jueves
    final getafe = await _app('1', store);
    await getafe.setHoliday(d, true);
    expect((await _app('PI2', store)).isUserHoliday(d), isTrue); // otra urbana de Getafe
    expect((await _app('PARLA-1', store)).isUserHoliday(d), isFalse);
    expect((await _app('441', store)).isUserHoliday(d), isFalse); // interurbana: no hereda
    final i441 = await _app('441', store);
    await i441.setHoliday(d, true);
    expect((await _app('441', store)).isUserHoliday(d), isTrue);
    expect((await _app('442', store)).isUserHoliday(d), isFalse);
  });

  test('festivos antiguos sin ámbito pasan a Getafe y no viajan al exportar', () async {
    final b = MemoryBackend();
    await b.write(jsonEncode({'holidays': ['20270610']}));
    final store = await AppStore.open(backend: b);
    expect(store.holidays, {'20270610@Getafe'});
    final txt = store.exportNotes('PI2');
    expect(txt, isNot(contains('20270610')));
    final other = await AppStore.open(backend: MemoryBackend());
    other.importNotes(jsonEncode({'tipo': 'notas_linea_conductor', 'holidays': ['20270611']}));
    expect(other.holidays, isEmpty);
  });
}
