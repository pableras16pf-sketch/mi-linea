import '../model/line.dart';
import 'csv.dart';

/// Extrae una línea de un GTFS (ficheros ya descomprimidos como texto).
/// [files] usa como clave el nombre del fichero: 'routes.txt', 'trips.txt', ...
/// Devuelve null si no se encuentra la línea [routeShortName].
LineData? extractLine(
  Map<String, String> files,
  String routeShortName, {
  String sourceUrl = '',
  DateTime? now,
}) {
  String need(String name) {
    final f = files[name];
    if (f == null) throw FormatException('Falta $name en el GTFS');
    return f;
  }

  // 1. Línea
  Map<String, String>? route;
  forEachCsvRow(need('routes.txt'), (r) {
    if (route == null &&
        r['route_short_name']!.toUpperCase() == routeShortName.toUpperCase()) {
      route = r;
    }
  });
  if (route == null) return null;
  final routeId = route!['route_id']!;

  // 2. Expediciones
  final trips = <String, Map<String, String>>{};
  forEachCsvRow(need('trips.txt'), (r) {
    trips[r['trip_id']!] = r;
  }, filterColumn: 'route_id', filterValues: {routeId});

  // 3. Horas de paso (fichero grande: filtramos la línea cruda antes de trocearla)
  final stopTimes = <String, List<(int, String, int)>>{};
  forEachCsvRow(need('stop_times.txt'), (r) {
    final t = r['trip_id']!;
    final time = r['departure_time']!.isNotEmpty
        ? r['departure_time']!
        : r['arrival_time']!;
    stopTimes.putIfAbsent(t, () => []).add(
        (int.parse(r['stop_sequence']!), r['stop_id']!, parseGtfsTime(time)));
  }, filterColumn: 'trip_id', filterValues: trips.keys.toSet());

  // 4. Patrones (trazado + secuencia de paradas)
  final patterns = <String, PatternData>{};
  final lineTrips = <TripData>[];
  final usedStops = <String>{};
  final usedShapes = <String>{};
  final usedServices = <String>{};
  final sortedTripIds = trips.keys.toList()..sort();
  for (final tripId in sortedTripIds) {
    final t = trips[tripId]!;
    final st = stopTimes[tripId];
    if (st == null || st.isEmpty) continue;
    st.sort((a, b) => a.$1.compareTo(b.$1));
    final stopIds = st.map((e) => e.$2).toList();
    final shapeId = t['shape_id'] ?? '';
    final key = '$shapeId|${stopIds.join(",")}';
    var p = patterns[key];
    if (p == null) {
      p = PatternData(
        id: 'p${patterns.length + 1}',
        name: (t['trip_short_name'] ?? '').isNotEmpty
            ? t['trip_short_name']!
            : (t['trip_headsign'] ?? ''),
        shapeId: shapeId,
        shape: [],
        stops: stopIds,
      );
      patterns[key] = p;
    }
    usedStops.addAll(stopIds);
    if (shapeId.isNotEmpty) usedShapes.add(shapeId);
    usedServices.add(t['service_id']!);
    lineTrips.add(TripData(
      id: tripId,
      service: t['service_id']!,
      pattern: p.id,
      headsign: t['trip_headsign'] ?? '',
      times: st.map((e) => e.$3).toList(),
    ));
  }
  lineTrips.sort((a, b) => a.times.first.compareTo(b.times.first));

  // 5. Paradas
  final stops = <StopData>[];
  forEachCsvRow(need('stops.txt'), (r) {
    if (usedStops.contains(r['stop_id'])) {
      stops.add(StopData(
        id: r['stop_id']!,
        code: r['stop_code'] ?? '',
        name: r['stop_name'] ?? '',
        lat: double.parse(r['stop_lat']!),
        lon: double.parse(r['stop_lon']!),
      ));
    }
  });

  // 6. Trazados
  if (files.containsKey('shapes.txt') && usedShapes.isNotEmpty) {
    final pts = <String, List<(int, double, double)>>{};
    forEachCsvRow(files['shapes.txt']!, (r) {
      final id = r['shape_id']!;
      pts.putIfAbsent(id, () => []).add((
        int.parse(r['shape_pt_sequence']!),
        double.parse(r['shape_pt_lat']!),
        double.parse(r['shape_pt_lon']!),
      ));
    }, filterColumn: 'shape_id', filterValues: usedShapes);
    for (final p in patterns.values) {
      final list = pts[p.shapeId];
      if (list == null) continue;
      list.sort((a, b) => a.$1.compareTo(b.$1));
      p.shape.addAll(list.map((e) => [e.$2, e.$3]));
    }
  }

  // 7. Calendarios
  final services = <String, ServiceData>{};
  if (files.containsKey('calendar.txt')) {
    forEachCsvRow(files['calendar.txt']!, (r) {
      final id = r['service_id']!;
      if (!usedServices.contains(id)) return;
      services[id] = ServiceData(
        id: id,
        days: [
          for (final d in const [
            'monday', 'tuesday', 'wednesday', 'thursday',
            'friday', 'saturday', 'sunday'
          ])
            r[d] == '1'
        ],
        start: r['start_date']!,
        end: r['end_date']!,
        added: [],
        removed: [],
      );
    });
  }
  if (files.containsKey('calendar_dates.txt')) {
    forEachCsvRow(files['calendar_dates.txt']!, (r) {
      final id = r['service_id']!;
      if (!usedServices.contains(id)) return;
      final s = services.putIfAbsent(
          id,
          () => ServiceData(
              id: id,
              days: List.filled(7, false),
              start: '',
              end: '',
              added: [],
              removed: []));
      (r['exception_type'] == '1' ? s.added : s.removed).add(r['date']!);
    });
  }

  String feedVersion = '';
  String publisher = '';
  if (files.containsKey('feed_info.txt')) {
    forEachCsvRow(files['feed_info.txt']!, (r) {
      feedVersion = r['feed_version'] ?? '';
      publisher = r['feed_publisher_name'] ?? '';
    });
  }

  return LineData(
    meta: LineMeta(
      publisher: publisher,
      feedVersion: feedVersion,
      generatedAt: (now ?? DateTime.now()).toUtc().toIso8601String(),
      sourceUrl: sourceUrl,
    ),
    routeId: routeId,
    shortName: route!['route_short_name']!,
    longName: route!['route_long_name'] ?? '',
    color: route!['route_color'] ?? '',
    stops: stops,
    patterns: patterns.values.toList(),
    services: services.values.toList(),
    trips: lineTrips,
  );
}

/// "25:10:00" -> segundos desde medianoche (GTFS admite horas > 24).
int parseGtfsTime(String t) {
  final p = t.trim().split(':');
  return int.parse(p[0]) * 3600 + int.parse(p[1]) * 60 + int.parse(p[2]);
}
