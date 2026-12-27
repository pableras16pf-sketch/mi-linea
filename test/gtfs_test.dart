import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linea_conductor/gtfs/csv.dart';
import 'package:linea_conductor/gtfs/extract.dart';
import 'package:linea_conductor/model/line.dart';

Map<String, String> miniGtfs() => {
      'routes.txt': '\uFEFFroute_id,agency_id,route_short_name,route_long_name,route_type\r\n'
          'R1,A,PI2,"Getafe, circular",3\r\nR2,A,L1,Otra,3\r\n',
      'trips.txt': 'route_id,service_id,trip_id,trip_headsign,trip_short_name,shape_id\n'
          'R1,LJ,T2,Cabecera,Pi2 A,S1\nR1,LJ,T1,Cabecera,Pi2 A,S1\nR1,V,T3,Cabecera,Pi2 B,S2\nR2,LJ,X1,Otra,,S9\n',
      'stop_times.txt': 'trip_id,arrival_time,departure_time,stop_id,stop_sequence\n'
          'T1,06:30:00,06:30:00,A,1\nT1,06:40:00,06:40:00,B,2\nT1,06:50:00,06:50:00,A,3\n'
          'T2,07:30:00,07:30:00,A,1\nT2,07:41:00,07:41:00,B,2\nT2,07:52:00,07:52:00,A,3\n'
          'T3,25:10:00,25:10:00,A,1\nT3,25:20:00,25:20:00,C,2\n'
          'X1,08:00:00,08:00:00,Z,1\n',
      'stops.txt': 'stop_id,stop_code,stop_name,stop_lat,stop_lon\n'
          'A,1,Estación,40.30,-3.73\nB,2,Polígono,40.31,-3.72\nC,3,Carpetania,40.29,-3.70\nZ,9,Nada,0,0\n',
      'shapes.txt': 'shape_id,shape_pt_lat,shape_pt_lon,shape_pt_sequence\n'
          'S1,40.31,-3.72,2\nS1,40.30,-3.73,1\nS2,40.30,-3.73,1\nS2,40.29,-3.70,2\nS9,0,0,1\n',
      'calendar.txt': 'service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\n'
          'LJ,1,1,1,1,0,0,0,20261201,20271231\nV,0,0,0,0,1,0,0,20261201,20271231\n',
      'calendar_dates.txt': 'service_id,date,exception_type\nLJ,20261224,2\nV,20261226,1\n',
      'feed_info.txt': 'feed_publisher_name,feed_version\nCRTM,20261205\n',
    };

void main() {
  test('CSV con comillas y comas', () {
    expect(parseCsvLine('a,"b, c","d ""x""",'), ['a', 'b, c', 'd "x"', '']);
  });

  test('parseGtfsTime admite horas > 24', () {
    expect(parseGtfsTime('25:10:00'), 25 * 3600 + 600);
  });

  group('extractLine', () {
    final line = extractLine(miniGtfs(), 'pi2')!;

    test('sólo coge la línea pedida', () {
      expect(line.routeId, 'R1');
      expect(line.longName, 'Getafe, circular');
      expect(line.trips.map((t) => t.id), ['T1', 'T2', 'T3']); // ordenadas por salida
      expect(line.stops.map((s) => s.id).toSet(), {'A', 'B', 'C'});
      expect(line.meta.feedVersion, '20261205');
    });

    test('agrupa recorridos por trazado + paradas', () {
      expect(line.patterns.length, 2);
      final p1 = line.patternById[line.trips.first.pattern]!;
      expect(p1.stops, ['A', 'B', 'A']);
      expect(p1.shape, [
        [40.30, -3.73],
        [40.31, -3.72]
      ]); // ordenado por secuencia
    });

    test('calendario con excepciones', () {
      // jueves 24/12/2026 está suprimido; lunes 28/12 circula
      expect(line.tripsOn(DateTime(2026, 12, 24)), isEmpty);
      expect(line.tripsOn(DateTime(2026, 12, 28)).length, 2);
      // sábado 26/12 añadido para el servicio V
      expect(line.tripsOn(DateTime(2026, 12, 26)).map((t) => t.id), ['T3']);
      expect(line.tripsOn(DateTime(2026, 12, 27)), isEmpty); // domingo
      expect(line.lastServiceDate, '20271231');
      expect(line.hasHolidayExceptions, isTrue);
    });

    test('ida y vuelta por JSON', () {
      final again = LineData.fromJson(jsonDecode(jsonEncode(line.toJson())));
      expect(jsonEncode(again.toJson()), jsonEncode(line.toJson()));
    });

    test('devuelve null si no existe la línea', () {
      expect(extractLine(miniGtfs(), 'NOEXISTE'), isNull);
    });
  });

  test('el JSON de la Pi2 que va en la app se carga y tiene sentido', () {
    final line = LineData.fromJson(jsonDecode(File('assets/lines/PI2.json').readAsStringSync()));
    expect(line.shortName, 'PI2');
    expect(line.patterns, isNotEmpty);
    for (final p in line.patterns) {
      expect(p.shape.length, greaterThan(10));
    }
    for (final t in line.trips) {
      final p = line.patternById[t.pattern]!;
      expect(t.times.length, p.stops.length);
      for (var i = 1; i < t.times.length; i++) {
        expect(t.times[i] >= t.times[i - 1], isTrue, reason: t.id);
      }
    }
  });
}
