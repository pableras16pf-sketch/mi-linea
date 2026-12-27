import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linea_conductor/geo/gpx.dart';
import 'package:linea_conductor/store/store.dart';

void main() {
  test('guarda y recupera todo del disco', () async {
    final dir = await Directory.systemTemp.createTemp('store');
    final s = await AppStore.open(dir: dir);
    s.notes.add(Note(
        id: 'n1', line: 'PI2', stopId: 'A', lat: 40.3, lon: -3.7, kind: 'giro',
        text: 'Giro cerrado', createdAt: DateTime(2026, 12, 1)));
    s.suppressions.add(Suppression(stopId: 'B', from: DateTime(2026, 12, 1), until: DateTime(2026, 12, 31), reason: 'Obras'));
    s.shifts['20261228'] = Shift(date: '20261228', tripIds: ['T1'], reliefs: [Relief(minuteOfDay: 600, place: 'Estación', note: '')]);
    s.tracks.add(Track(id: 't', name: 'r', author: 'Juan', importedAt: DateTime(2026), points: [TrackPoint(40.3, -3.7, DateTime.utc(2024))]));
    await s.save();

    final r = await AppStore.open(dir: dir);
    expect(r.notes.single.text, 'Giro cerrado');
    expect(r.suppressions.single.activeOn(DateTime(2026, 12, 31, 23)), isTrue);
    expect(r.suppressions.single.activeOn(DateTime(2027, 1, 1)), isFalse);
    expect(r.shifts['20261228']!.reliefs.single.place, 'Estación');
    expect(r.tracks.single.recordedAt, DateTime.utc(2024));
  });

  test('exportar e importar notas entre compañeros sin duplicar', () async {
    final a = AppStore();
    a.notes.add(Note(id: 'n1', line: 'PI2', stopId: null, lat: 1, lon: 1, kind: 'no_cabe',
        text: 'No cabe', createdAt: DateTime(2026)));
    a.notes.add(Note(id: 'n2', line: 'L1', stopId: null, lat: 1, lon: 1, kind: 'otro',
        text: 'otra línea', createdAt: DateTime(2026)));
    final json = a.exportNotes('PI2');

    final b = AppStore();
    expect(b.importNotes(json), 1);
    expect(b.importNotes(json), 0); // segunda vez no duplica
    expect(b.notes.single.text, 'No cabe');
    expect(() => b.importNotes('{"tipo":"otra"}'), throwsFormatException);
  });
}
