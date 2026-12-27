// Genera assets/lines/<LINEA>.json a partir del GTFS del CRTM.
//
// Uso:
//   dart run tool/build_line.dart PI2                 (descarga urbanos)
//   dart run tool/build_line.dart 442 --interurbanos  (descarga interurbanos)
//   dart run tool/build_line.dart PI2 --zip ruta/al/gtfs.zip
import 'dart:convert';
import 'dart:io';

import 'package:linea_conductor/gtfs/download.dart';
import 'package:linea_conductor/gtfs/extract.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('Uso: dart run tool/build_line.dart LINEA [--interurbanos] [--zip fichero.zip]');
    exit(64);
  }
  final short = args.first;
  final url = args.contains('--interurbanos') ? crtmInterurbanGtfsUrl : crtmUrbanGtfsUrl;
  final zipIdx = args.indexOf('--zip');

  List<int> bytes;
  if (zipIdx >= 0) {
    bytes = await File(args[zipIdx + 1]).readAsBytes();
  } else {
    stdout.writeln('Descargando $url ...');
    final client = HttpClient();
    final req = await client.getUrl(Uri.parse(url));
    final resp = await req.close();
    if (resp.statusCode != 200) {
      stderr.writeln('Error HTTP ${resp.statusCode}');
      exit(1);
    }
    bytes = await resp.fold<List<int>>([], (a, b) => a..addAll(b));
    client.close();
  }

  final line = extractLine(unzipGtfs(bytes), short, sourceUrl: url);
  if (line == null) {
    stderr.writeln('No encuentro la línea $short');
    exit(1);
  }
  final out = File('assets/lines/${short.toUpperCase()}.json');
  await out.create(recursive: true);
  await out.writeAsString(jsonEncode(line.toJson()));
  stdout.writeln('OK ${out.path}: ${line.stops.length} paradas, '
      '${line.patterns.length} recorridos, ${line.trips.length} expediciones, '
      'versión ${line.meta.feedVersion}, datos hasta ${line.lastServiceDate}');
}
