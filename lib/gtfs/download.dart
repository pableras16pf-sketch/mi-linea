import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

import '../model/line.dart';
import 'extract.dart';

/// GTFS "Red de Autobuses Urbanos" del Portal de Datos Abiertos del CRTM
/// (datos.crtm.es, item 357e63c2904f43aeb5d8a267a64346d8). Licencia:
/// https://www.crtm.es/licencia-de-uso  — exige "Powered by CRTM".
const crtmUrbanGtfsUrl =
    'https://www.arcgis.com/sharing/rest/content/items/357e63c2904f43aeb5d8a267a64346d8/data';
const crtmInterurbanGtfsUrl =
    'https://www.arcgis.com/sharing/rest/content/items/885399f83408473c8d815e40c5e702b7/data';

const _neededFiles = {
  'routes.txt', 'trips.txt', 'stop_times.txt', 'stops.txt', 'shapes.txt',
  'calendar.txt', 'calendar_dates.txt', 'feed_info.txt',
};

/// Descomprime un GTFS en memoria (sólo los ficheros que usamos).
Map<String, String> unzipGtfs(List<int> zipBytes) {
  final archive = ZipDecoder().decodeBytes(zipBytes);
  final files = <String, String>{};
  for (final f in archive.files) {
    final name = f.name.split('/').last;
    if (f.isFile && _neededFiles.contains(name)) {
      files[name] = utf8.decode(f.content, allowMalformed: true);
    }
  }
  return files;
}

/// Descarga el GTFS y extrae la línea. Lanza excepción si falla la red o
/// no aparece la línea.
Future<LineData> downloadLine(String routeShortName,
    {String url = crtmUrbanGtfsUrl, http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final resp = await c.get(Uri.parse(url));
    if (resp.statusCode != 200) {
      throw Exception('El servidor respondió ${resp.statusCode}');
    }
    final line = extractLine(unzipGtfs(resp.bodyBytes), routeShortName,
        sourceUrl: url);
    if (line == null) {
      throw Exception('La línea $routeShortName no está en el GTFS');
    }
    return line;
  } finally {
    if (client == null) c.close();
  }
}
