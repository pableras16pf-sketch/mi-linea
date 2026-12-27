/// Índice de líneas que lleva la app (assets/lines/index.json): lo justo para
/// el selector y para adivinar a qué línea corresponde una ruta GPX.
class LineIndexEntry {
  final String key; // nombre del fichero: assets/lines/<key>.json
  final String routeId, shortName, longName, kind, color;
  final String? municipality;
  final String lastServiceDate;

  /// Trazados muy simplificados (unos 15 m) para detectar la línea de un GPX.
  final List<List<List<double>>> shapes;

  /// Caja [minLat, minLon, maxLat, maxLon].
  final List<double> bbox;

  LineIndexEntry({
    required this.key,
    required this.routeId,
    required this.shortName,
    required this.longName,
    required this.kind,
    required this.color,
    required this.municipality,
    required this.lastServiceDate,
    required this.shapes,
    required this.bbox,
  });

  bool get isUrban => kind == 'urbano';

  Map<String, dynamic> toJson() => {
        'key': key,
        'routeId': routeId,
        'short': shortName,
        'long': longName,
        'kind': kind,
        'color': color,
        'municipality': municipality,
        'lastServiceDate': lastServiceDate,
        'shapes': shapes,
        'bbox': bbox,
      };

  factory LineIndexEntry.fromJson(Map<String, dynamic> j) => LineIndexEntry(
        key: j['key'],
        routeId: j['routeId'],
        shortName: j['short'],
        longName: j['long'] ?? '',
        kind: j['kind'] ?? 'urbano',
        color: j['color'] ?? '',
        municipality: j['municipality'],
        lastServiceDate: j['lastServiceDate'] ?? '',
        shapes: [
          for (final s in j['shapes'] as List)
            [for (final p in s as List) [(p[0] as num).toDouble(), (p[1] as num).toDouble()]]
        ],
        bbox: [for (final v in j['bbox'] as List) (v as num).toDouble()],
      );
}
