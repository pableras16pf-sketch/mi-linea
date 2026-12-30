/// Datos de una línea extraídos del GTFS del CRTM. Sin dependencias de Flutter.
class LineMeta {
  final String publisher;
  final String feedVersion;
  final String generatedAt;
  final String sourceUrl;

  /// Versión de las correcciones que aplica la app al generar los datos
  /// ([dataRevision] en gtfs/extract.dart). 0 = anteriores a que existiera.
  final int revision;
  LineMeta({
    required this.publisher,
    required this.feedVersion,
    required this.generatedAt,
    required this.sourceUrl,
    this.revision = 0,
  });

  /// Si estos datos son más nuevos que [o] o iguales: manda la versión del
  /// CRTM y, con la misma, la de nuestras correcciones.
  bool atLeast(LineMeta o) {
    final c = feedVersion.compareTo(o.feedVersion);
    return c != 0 ? c > 0 : revision >= o.revision;
  }

  Map<String, dynamic> toJson() => {
        'publisher': publisher,
        'feedVersion': feedVersion,
        'generatedAt': generatedAt,
        'sourceUrl': sourceUrl,
        'revision': revision,
      };
  factory LineMeta.fromJson(Map<String, dynamic> j) => LineMeta(
        publisher: j['publisher'] ?? '',
        feedVersion: j['feedVersion'] ?? '',
        generatedAt: j['generatedAt'] ?? '',
        sourceUrl: j['sourceUrl'] ?? '',
        revision: (j['revision'] as num?)?.toInt() ?? 0,
      );
}

class StopData {
  final String id, code, name;
  final double lat, lon;
  StopData({
    required this.id,
    required this.code,
    required this.name,
    required this.lat,
    required this.lon,
  });
  Map<String, dynamic> toJson() =>
      {'id': id, 'code': code, 'name': name, 'lat': lat, 'lon': lon};
  factory StopData.fromJson(Map<String, dynamic> j) => StopData(
        id: j['id'],
        code: j['code'] ?? '',
        name: j['name'] ?? '',
        lat: (j['lat'] as num).toDouble(),
        lon: (j['lon'] as num).toDouble(),
      );
}

/// Un recorrido concreto: trazado + secuencia de paradas.
class PatternData {
  final String id, name, shapeId;
  final List<List<double>> shape; // [lat, lon]
  final List<String> stops;
  PatternData({
    required this.id,
    required this.name,
    required this.shapeId,
    required this.shape,
    required this.stops,
  });
  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'shapeId': shapeId, 'shape': shape, 'stops': stops};
  factory PatternData.fromJson(Map<String, dynamic> j) => PatternData(
        id: j['id'],
        name: j['name'] ?? '',
        shapeId: j['shapeId'] ?? '',
        shape: [
          for (final p in j['shape'] as List)
            [(p[0] as num).toDouble(), (p[1] as num).toDouble()]
        ],
        stops: List<String>.from(j['stops']),
      );
}

class ServiceData {
  final String id;
  final List<bool> days; // lunes..domingo
  final String start, end; // yyyymmdd
  final List<String> added, removed;
  ServiceData({
    required this.id,
    required this.days,
    required this.start,
    required this.end,
    required this.added,
    required this.removed,
  });

  bool activeOn(DateTime d) {
    final key = ymd(d);
    if (removed.contains(key)) return false;
    if (added.contains(key)) return true;
    if (start.isEmpty || end.isEmpty) return false;
    return key.compareTo(start) >= 0 &&
        key.compareTo(end) <= 0 &&
        days[d.weekday - 1];
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'days': days.map((b) => b ? 1 : 0).toList(),
        'start': start,
        'end': end,
        'added': added,
        'removed': removed,
      };
  factory ServiceData.fromJson(Map<String, dynamic> j) => ServiceData(
        id: j['id'],
        days: [for (final d in j['days'] as List) d == 1],
        start: j['start'] ?? '',
        end: j['end'] ?? '',
        added: List<String>.from(j['added'] ?? const []),
        removed: List<String>.from(j['removed'] ?? const []),
      );
}

class TripData {
  final String id, service, pattern, headsign;
  final List<int> times; // segundos desde medianoche, uno por parada del patrón
  TripData({
    required this.id,
    required this.service,
    required this.pattern,
    required this.headsign,
    required this.times,
  });
  int get departure => times.first;
  int get arrival => times.last;
  Map<String, dynamic> toJson() =>
      {'id': id, 'service': service, 'pattern': pattern, 'headsign': headsign, 'times': times};
  factory TripData.fromJson(Map<String, dynamic> j) => TripData(
        id: j['id'],
        service: j['service'],
        pattern: j['pattern'],
        headsign: j['headsign'] ?? '',
        times: List<int>.from(j['times']),
      );
}

class LineData {
  static const formatVersion = 1;
  final LineMeta meta;
  final String routeId, shortName, longName, color;
  final List<StopData> stops;
  final List<PatternData> patterns;
  final List<ServiceData> services;
  final List<TripData> trips;

  LineData({
    required this.meta,
    required this.routeId,
    required this.shortName,
    required this.longName,
    required this.color,
    required this.stops,
    required this.patterns,
    required this.services,
    required this.trips,
  });

  late final Map<String, StopData> stopById = {for (final s in stops) s.id: s};
  late final Map<String, PatternData> patternById = {for (final p in patterns) p.id: p};
  late final Map<String, ServiceData> serviceById = {for (final s in services) s.id: s};

  /// Expediciones que circulan en la fecha [d], ordenadas por salida.
  List<TripData> tripsOn(DateTime d) =>
      trips.where((t) => serviceById[t.service]?.activeOn(d) ?? false).toList()
        ..sort((a, b) => a.departure.compareTo(b.departure));

  /// Expediciones de [d] como si fuera el día de la semana [weekday]
  /// (1 = lunes ... 7 = domingo), respetando las fechas de validez.
  /// Sirve para aplicar el horario de domingo en un festivo.
  List<TripData> tripsAsWeekday(DateTime d, int weekday) {
    final key = ymd(d);
    bool ok(ServiceData s) =>
        !s.removed.contains(key) &&
        s.start.isNotEmpty &&
        key.compareTo(s.start) >= 0 &&
        key.compareTo(s.end) <= 0 &&
        s.days[weekday - 1];
    return trips.where((t) => serviceById[t.service] != null && ok(serviceById[t.service]!)).toList()
      ..sort((a, b) => a.departure.compareTo(b.departure));
  }

  /// ¿Tiene horario de domingo de verdad (un servicio que se repite cada
  /// domingo durante semanas)? Muchas líneas del CRTM no lo tienen: su
  /// domingo/festivo sólo viene como servicio de fecha suelta.
  late final bool hasRegularSunday = services.any((s) => s.days[6] && _spanDays(s) >= 14);

  /// Fechas sueltas con horario propio: servicios que duran como mucho 3 días.
  /// En el GTFS 20261205 son el 7 (puente) y el 8/12/2026 (festivo).
  late final Set<String> singleDates = () {
    final out = <String>{};
    for (final s in services) {
      final span = _spanDays(s);
      if (span < 0 || span > 3) continue;
      var d = _parse(s.start)!;
      for (var i = 0; i <= span; i++) {
        if (s.days[d.weekday - 1]) out.add(ymd(d));
        d = d.add(const Duration(days: 1));
      }
    }
    return out;
  }();

  /// Fecha cuyo horario sirve de plantilla para domingos y festivos cuando la
  /// línea no tiene domingo de verdad: la última fecha suelta que sea festivo
  /// conocido ([holidays]); si no hay, null.
  String? holidayTemplateDate(Set<String> holidays) {
    final c = singleDates.where(holidays.contains).toList()..sort();
    return c.isEmpty ? null : c.last;
  }

  /// Este laborable tiene muchas más expediciones (×1,6 o más) que los demás
  /// laborables de su semana: dos horarios superpuestos, como la 428 los
  /// viernes (136 frente a 68). Los refuerzos normales no llegan a tanto. Puede
  /// ser un error del CRTM: la app lo avisa, no lo corrige.
  bool overlapOn(DateTime d) {
    if (d.weekday > 5) return false;
    final n = tripsOn(d).length;
    var other = 0;
    final monday = d.subtract(Duration(days: d.weekday - 1));
    for (var i = 0; i < 5; i++) {
      final o = monday.add(Duration(days: i));
      if (o == d) continue;
      final c = tripsOn(o).length;
      if (c > other) other = c;
    }
    if (other == 0 || n < other * 1.6) return false;
    // Y además dos servicios con distinto patrón de días en el mismo recorrido
    // (la N807 tiene más búhos los viernes, pero en un solo horario: normal).
    final masks = <String, Map<String, int>>{};
    for (final t in trips) {
      final s = serviceById[t.service];
      if (s == null || !s.activeOn(d)) continue;
      final m = masks.putIfAbsent(t.pattern, () => {});
      m[s.days.join()] = (m[s.days.join()] ?? 0) + 1;
    }
    return masks.values.any((m) => m.values.where((c) => c >= 4).length > 1);
  }

  /// Último día con servicio en los datos (yyyymmdd), para avisar de caducidad.
  String get lastServiceDate {
    var last = '';
    for (final s in services) {
      for (final d in [s.end, ...s.added]) {
        if (d.compareTo(last) > 0) last = d;
      }
    }
    return last;
  }

  /// Los datos no traen festivos (calendar_dates vacío para esta línea).
  bool get hasHolidayExceptions =>
      services.any((s) => s.added.isNotEmpty || s.removed.isNotEmpty);

  Map<String, dynamic> toJson() => {
        'format': formatVersion,
        'meta': meta.toJson(),
        'route': {'id': routeId, 'short': shortName, 'long': longName, 'color': color},
        'stops': stops.map((e) => e.toJson()).toList(),
        'patterns': patterns.map((e) => e.toJson()).toList(),
        'services': services.map((e) => e.toJson()).toList(),
        'trips': trips.map((e) => e.toJson()).toList(),
      };

  factory LineData.fromJson(Map<String, dynamic> j) {
    final r = j['route'] as Map<String, dynamic>;
    return LineData(
      meta: LineMeta.fromJson(j['meta']),
      routeId: r['id'],
      shortName: r['short'],
      longName: r['long'] ?? '',
      color: r['color'] ?? '',
      stops: [for (final e in j['stops']) StopData.fromJson(e)],
      patterns: [for (final e in j['patterns']) PatternData.fromJson(e)],
      services: [for (final e in j['services']) ServiceData.fromJson(e)],
      trips: [for (final e in j['trips']) TripData.fromJson(e)],
    );
  }
}

int _spanDays(ServiceData s) {
  final a = _parse(s.start), b = _parse(s.end);
  if (a == null || b == null) return -1;
  return DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
}

DateTime? _parse(String v) => v.length == 8
    ? DateTime(int.parse(v.substring(0, 4)), int.parse(v.substring(4, 6)), int.parse(v.substring(6, 8)))
    : null;

/// "20261208" -> DateTime
DateTime? parseYmd(String v) => _parse(v);

String ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

/// 23400 -> "06:30"
String hhmm(int secs) {
  final h = (secs ~/ 3600) % 24;
  final m = (secs % 3600) ~/ 60;
  return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
}
