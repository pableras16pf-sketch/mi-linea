import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linea_conductor/app_state.dart';
import 'package:linea_conductor/geo/detect.dart';
import 'package:linea_conductor/geo/geo.dart';
import 'package:linea_conductor/geo/gpx.dart';
import 'package:linea_conductor/geo/simplify.dart';
import 'package:linea_conductor/model/line.dart';
import 'package:linea_conductor/model/line_index.dart';
import 'package:linea_conductor/store/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<LineIndexEntry> readIndex() => [
      for (final e in jsonDecode(File('assets/lines/index.json').readAsStringSync()))
        LineIndexEntry.fromJson(e)
    ];

LineData readLine(String key) =>
    LineData.fromJson(jsonDecode(File('assets/lines/$key.json').readAsStringSync()));

/// Puntos cada ~10 m a lo largo de un trazado, con hora.
List<TrackPoint> walk(List<List<double>> shape) {
  final out = <TrackPoint>[];
  var t = DateTime.utc(2026, 12, 15, 7);
  for (var i = 0; i < shape.length - 1; i++) {
    final a = shape[i], b = shape[i + 1];
    final n = (distanceM(a[0], a[1], b[0], b[1]) / 10).ceil().clamp(1, 100000);
    for (var j = 0; j < n; j++) {
      final f = j / n;
      out.add(TrackPoint(a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f, t));
      t = t.add(const Duration(seconds: 2));
    }
  }
  return out;
}

void main() {
  test('el índice tiene las líneas de VCM-402 y VCM-403 y cada una su fichero', () {
    final index = readIndex();
    expect(index.length, 39);
    expect(index.where((e) => e.concession == 'VCM-402').length, 20);
    expect(index.where((e) => e.concession == 'VCM-403').length, 17);
    expect(index.where((e) => e.isUrban && e.municipality == 'Getafe').length, 10);
    expect(index.where((e) => e.isUrban && e.municipality == 'Parla').map((e) => e.key),
        ['PARLA-1', 'PARLA-2', 'PARLA-3']);
    expect(index.map((e) => e.key).toSet().length, index.length, reason: 'claves repetidas');
    expect(index.map((e) => e.routeId).toSet().length, index.length);
    for (final e in index) {
      final l = readLine(e.key);
      expect(l.routeId, e.routeId);
      expect(l.patterns, isNotEmpty, reason: e.key);
      for (final t in l.trips) {
        expect(t.times.length, l.patternById[t.pattern]!.stops.length, reason: e.key);
      }
    }
  });

  test('simplificar un trazado conserva extremos y quita puntos alineados', () {
    final line = [for (var i = 0; i <= 100; i++) [40.3, -3.74 + i * 0.0001]];
    expect(simplifyPolyline(line, 3), [line.first, line.last]);
    final bent = [...line, [40.31, -3.73]];
    expect(simplifyPolyline(bent, 3).length, 3);
  });

  test('detecta la línea de una ruta grabada', () {
    final index = readIndex();
    for (final key in ['446', 'PI2', '450']) {
      final shape = readLine(key).patterns.first.shape;
      final m = detectLines(walk(shape), index);
      expect(m.first.line.key, key);
      expect(m.first.pct, greaterThan(90));
    }
  });

  test('una ruta lejos de Getafe no se parece a ninguna', () {
    final far = [for (var i = 0; i < 200; i++) TrackPoint(41.65, -0.88 + i * 0.0002)]; // Zaragoza
    expect(detectLines(far, readIndex()).first.pct, 0);
  });

  test('la ruta guarda su línea', () {
    final t = Track(id: '1', name: 'x', author: '', importedAt: DateTime(2026), points: [TrackPoint(1, 2)], lineKey: '446');
    expect(Track.fromJson(jsonDecode(jsonEncode(t.toJson()))).lineKey, '446');
    final old = Track.fromJson({'id': '1', 'importedAt': '2026-01-01T00:00:00.000', 'points': []});
    expect(old.lineKey, isNull);
  });

  testWidgets('cambiar de línea: carga, recuerda y aplica sus festivos', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final app = (await tester.runAsync(() async {
      final store = await AppStore.open(backend: MemoryBackend());
      final index = await AppState.loadIndex();
      return AppState(readLine('PI2'), store, index: index);
    }))!;
    expect(app.config.municipality, 'Getafe');
    await tester.runAsync(() => app.selectLine('446'));
    expect(app.line.shortName, '446');
    expect(app.config.municipality, isNull); // interurbana: sólo festivos de la Comunidad
    expect(app.canRefresh, isFalse);
    expect(app.officialHoliday(DateTime(2027, 5, 6)), isNull); // local de Getafe no aplica
    expect(app.officialHoliday(DateTime(2027, 3, 19))?.name, 'San José');
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs!.getString('linea_actual'), '446');
    await tester.runAsync(() => app.selectLine('4'));
    expect(app.config.municipality, 'Getafe');
    expect(app.canRefresh, isTrue);

    // La 1 de Parla no se confunde con la 1 de Getafe.
    await tester.runAsync(() => app.selectLine('1'));
    expect(app.lineKey, '1');
    expect(app.lineLabel, '1');
    await tester.runAsync(() => app.selectLine('PARLA-1'));
    expect(app.line.shortName, '1');
    expect(app.lineKey, 'PARLA-1');
    expect(app.lineLabel, '1 · Parla');
    expect(app.config.municipality, 'Parla');
    expect(app.officialHoliday(DateTime(2027, 5, 17)), isNull); // local de Getafe no aplica en Parla
    expect(app.missingLocalHolidays(DateTime(2027, 6, 1)), 'Parla');
    expect(app.canRefresh, isTrue);
    await tester.runAsync(() => app.selectLine('PI2'));
    expect(app.missingLocalHolidays(DateTime(2027, 6, 1)), isNull);
  });
}
