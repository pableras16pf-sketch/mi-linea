import '../geo/simplify.dart';
import '../model/line.dart';
import 'csv.dart';
import 'shape_fixes.dart';

/// Súbelo en uno cada vez que cambie cómo se corrigen o preparan los datos y
/// se regeneren con el mismo GTFS: así los de la app sustituyen a los que el
/// conductor descargó antes con esa misma versión del CRTM.
/// 1: horas desplazadas una hora corregidas.
/// 2: tramos rectos del CRTM corregidos (shape_fixes.dart).
/// 3: Pi2 Los Gavilanes por calles y vuelta en la glorieta de Ferrocarril.
const dataRevision = 3;

/// Extrae una línea de un GTFS (ficheros ya descomprimidos como texto).
/// [files] usa como clave el nombre del fichero: 'routes.txt', 'trips.txt', ...
/// Busca por [routeId] si se da; si no, por nombre corto ([routeShortName]).
/// Devuelve null si no encuentra la línea.
LineData? extractLine(
  Map<String, String> files,
  String routeShortName, {
  String? routeId,
  String sourceUrl = '',
  DateTime? now,
}) {
  String? id = routeId;
  if (id == null) {
    forEachCsvRow(_need(files, 'routes.txt'), (r) {
      if (id == null &&
          r['route_short_name']!.toUpperCase() == routeShortName.toUpperCase()) {
        id = r['route_id'];
      }
    });
  }
  if (id == null) return null;
  return extractLines(files, {id!}, sourceUrl: sourceUrl, now: now)[id];
}

String _need(Map<String, String> files, String name) {
  final f = files[name];
  if (f == null) throw FormatException('Falta $name en el GTFS');
  return f;
}

/// Extrae varias líneas de una sola pasada por el GTFS (el de interurbanos
/// pesa unos 300 MB descomprimido). Devuelve un mapa route_id -> línea; las
/// que no existan no aparecen.
///
/// Los trazados se simplifican a [shapeToleranceM] metros (Douglas-Peucker):
/// bastan para pintarlos y para comparar rutas GPX (tolerancia de 35 m).
Map<String, LineData> extractLines(
  Map<String, String> files,
  Set<String> routeIds, {
  String sourceUrl = '',
  DateTime? now,
  double shapeToleranceM = 3,
}) {
  // 1. Líneas
  final routes = <String, Map<String, String>>{};
  forEachCsvRow(_need(files, 'routes.txt'), (r) => routes[r['route_id']!] = r,
      filterColumn: 'route_id', filterValues: routeIds);
  if (routes.isEmpty) return {};

  // 2. Expediciones
  final trips = <String, Map<String, String>>{};
  forEachCsvRow(_need(files, 'trips.txt'), (r) => trips[r['trip_id']!] = r,
      filterColumn: 'route_id', filterValues: routes.keys.toSet());

  // 3. Horas de paso (fichero grande: sólo se trocean las filas de nuestras expediciones)
  final stopTimes = <String, List<(int, String, int)>>{};
  forEachCsvRow(_need(files, 'stop_times.txt'), (r) {
    final time = r['departure_time']!.isNotEmpty ? r['departure_time']! : r['arrival_time']!;
    stopTimes.putIfAbsent(r['trip_id']!, () => []).add(
        (int.parse(r['stop_sequence']!), r['stop_id']!, parseGtfsTime(time)));
  }, filterColumn: 'trip_id', filterValues: trips.keys.toSet());

  // 4. Patrones por línea (trazado + secuencia de paradas)
  final patterns = <String, Map<String, PatternData>>{};
  final lineTrips = <String, List<TripData>>{};
  final usedStops = <String>{};
  final usedShapes = <String>{};
  final usedServices = <String>{};
  final sortedTripIds = trips.keys.toList()..sort();
  for (final tripId in sortedTripIds) {
    final t = trips[tripId]!;
    final st = stopTimes[tripId];
    if (st == null || st.isEmpty) continue;
    final rid = t['route_id']!;
    st.sort((a, b) => a.$1.compareTo(b.$1));
    final stopIds = st.map((e) => e.$2).toList();
    final shapeId = t['shape_id'] ?? '';
    final key = '$shapeId|${stopIds.join(",")}';
    final byKey = patterns.putIfAbsent(rid, () => {});
    var p = byKey[key];
    if (p == null) {
      p = PatternData(
        id: 'p${byKey.length + 1}',
        name: (t['trip_short_name'] ?? '').isNotEmpty
            ? t['trip_short_name']!
            : (t['trip_headsign'] ?? ''),
        shapeId: shapeId,
        shape: [],
        stops: stopIds,
      );
      byKey[key] = p;
    }
    usedStops.addAll(stopIds);
    if (shapeId.isNotEmpty) usedShapes.add(shapeId);
    usedServices.add(t['service_id']!);
    lineTrips.putIfAbsent(rid, () => []).add(TripData(
      id: tripId,
      service: t['service_id']!,
      pattern: p.id,
      headsign: t['trip_headsign'] ?? '',
      times: fixHourShifts(st.map((e) => e.$3).toList()),
    ));
  }

  // 5. Paradas
  final stops = <String, StopData>{};
  forEachCsvRow(_need(files, 'stops.txt'), (r) {
    stops[r['stop_id']!] = StopData(
      id: r['stop_id']!,
      code: r['stop_code'] ?? '',
      name: r['stop_name'] ?? '',
      lat: double.parse(r['stop_lat']!),
      lon: double.parse(r['stop_lon']!),
    );
  }, filterColumn: 'stop_id', filterValues: usedStops);

  // 6. Trazados
  final shapes = <String, List<List<double>>>{};
  if (files.containsKey('shapes.txt') && usedShapes.isNotEmpty) {
    final pts = <String, List<(int, double, double)>>{};
    forEachCsvRow(files['shapes.txt']!, (r) {
      pts.putIfAbsent(r['shape_id']!, () => []).add((
        int.parse(r['shape_pt_sequence']!),
        double.parse(r['shape_pt_lat']!),
        double.parse(r['shape_pt_lon']!),
      ));
    }, filterColumn: 'shape_id', filterValues: usedShapes);
    for (final e in pts.entries) {
      e.value.sort((a, b) => a.$1.compareTo(b.$1));
      shapes[e.key] = simplifyPolyline(
          [for (final p in e.value) [p.$2, p.$3]], shapeToleranceM);
    }
  }

  // 7. Calendarios
  final services = <String, ServiceData>{};
  if (files.containsKey('calendar.txt')) {
    forEachCsvRow(files['calendar.txt']!, (r) {
      final id = r['service_id']!;
      services[id] = ServiceData(
        id: id,
        days: [
          for (final d in const [
            'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'
          ])
            r[d] == '1'
        ],
        start: r['start_date']!,
        end: r['end_date']!,
        added: [],
        removed: [],
      );
    }, filterColumn: 'service_id', filterValues: usedServices);
  }
  if (files.containsKey('calendar_dates.txt')) {
    forEachCsvRow(files['calendar_dates.txt']!, (r) {
      final id = r['service_id']!;
      final s = services.putIfAbsent(
          id,
          () => ServiceData(
              id: id, days: List.filled(7, false), start: '', end: '', added: [], removed: []));
      (r['exception_type'] == '1' ? s.added : s.removed).add(r['date']!);
    }, filterColumn: 'service_id', filterValues: usedServices);
  }

  String feedVersion = '';
  String publisher = '';
  if (files.containsKey('feed_info.txt')) {
    forEachCsvRow(files['feed_info.txt']!, (r) {
      feedVersion = r['feed_version'] ?? '';
      publisher = r['feed_publisher_name'] ?? '';
    });
  }
  final generatedAt = (now ?? DateTime.now()).toUtc().toIso8601String();

  final out = <String, LineData>{};
  for (final rid in routes.keys) {
    final pats = patterns[rid]?.values.toList() ?? [];
    if (pats.isEmpty) continue;
    for (final p in pats) {
      p.shape.addAll(shapes[p.shapeId] ?? const []);
      fixShape(p.shape);
    }
    final ts = lineTrips[rid]!..sort((a, b) => a.times.first.compareTo(b.times.first));
    final stopIds = {for (final p in pats) ...p.stops};
    final svcIds = {for (final t in ts) t.service};
    final r = routes[rid]!;
    out[rid] = LineData(
      meta: LineMeta(
          publisher: publisher,
          feedVersion: feedVersion,
          generatedAt: generatedAt,
          sourceUrl: sourceUrl,
          revision: dataRevision),
      routeId: rid,
      shortName: r['route_short_name']!,
      longName: r['route_long_name'] ?? '',
      color: r['route_color'] ?? '',
      stops: [for (final id in stopIds) if (stops[id] != null) stops[id]!],
      patterns: pats,
      services: [for (final id in svcIds) if (services[id] != null) services[id]!],
      trips: ts,
    );
  }
  return out;
}

/// "25:10:00" -> segundos desde medianoche (GTFS admite horas > 24).
int parseGtfsTime(String t) {
  final p = t.trim().split(':');
  return int.parse(p[0]) * 3600 + int.parse(p[1]) * 60 + int.parse(p[2]);
}

/// Corrige horas de paso desplazadas justo una hora, un fallo que trae el GTFS
/// del CRTM en unas pocas expediciones: una parada que va una hora por detrás
/// (o por delante) de sus vecinas. Sólo se corrige si con ±1 h la hora encaja
/// entre la anterior y la siguiente; si no, se deja como está.
List<int> fixHourShifts(List<int> t) {
  for (var i = 1; i < t.length; i++) {
    final prev = t[i - 1];
    final next = i + 1 < t.length ? t[i + 1] : null;
    final ok = next == null ? t[i] >= prev : t[i] >= prev && t[i] <= next;
    if (ok) continue;
    for (final d in const [3600, -3600]) {
      final v = t[i] + d;
      final fits = v >= prev && (next == null ? v - prev <= 3600 : v <= next);
      if (fits) {
        t[i] = v;
        break;
      }
    }
  }
  return t;
}
