// Genera los datos de todas las líneas de tool/lines.json a partir de los GTFS
// del CRTM: assets/lines/<LINEA>.json y assets/lines/index.json.
//
// Uso:
//   dart run tool/build_lines.dart                         (descarga los GTFS)
//   dart run tool/build_lines.dart --urbanos u.zip --interurbanos i.zip
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:linea_conductor/geo/simplify.dart';
import 'package:linea_conductor/gtfs/download.dart';
import 'package:linea_conductor/gtfs/extract.dart';
import 'package:linea_conductor/model/line_index.dart';

Future<List<int>> _bytes(List<String> args, String flag, String url) async {
  final i = args.indexOf(flag);
  if (i >= 0) return File(args[i + 1]).readAsBytes();
  stdout.writeln('Descargando $url ...');
  final client = HttpClient();
  try {
    final resp = await (await client.getUrl(Uri.parse(url))).close();
    if (resp.statusCode != 200) throw Exception('HTTP ${resp.statusCode} en $url');
    final b = BytesBuilder(copy: false);
    await for (final chunk in resp) {
      b.add(chunk);
    }
    return b.takeBytes();
  } finally {
    client.close();
  }
}

Future<void> main(List<String> args) async {
  final cfg = jsonDecode(await File('tool/lines.json').readAsString()) as Map<String, dynamic>;
  final wanted = [for (final l in cfg['lines'] as List) l as Map<String, dynamic>];
  final index = <LineIndexEntry>[];
  final outDir = Directory('assets/lines')..createSync(recursive: true);

  for (final kind in ['urbano', 'interurbano']) {
    final mine = wanted.where((l) => l['kind'] == kind).toList();
    if (mine.isEmpty) continue;
    final url = kind == 'urbano' ? crtmUrbanGtfsUrl : crtmInterurbanGtfsUrl;
    final bytes = await _bytes(args, kind == 'urbano' ? '--urbanos' : '--interurbanos', url);
    stdout.writeln('Leyendo GTFS $kind (${(bytes.length / 1e6).toStringAsFixed(0)} MB)...');
    final lines = extractLines(unzipGtfs(bytes), {for (final l in mine) l['routeId'] as String},
        sourceUrl: url);
    for (final l in mine) {
      final line = lines[l['routeId']];
      if (line == null) {
        stderr.writeln('AVISO: ${l['routeId']} no está en el GTFS $kind');
        continue;
      }
      final key = (l['key'] as String?) ?? line.shortName.toUpperCase();
      final json = jsonEncode(line.toJson());
      File('${outDir.path}/$key.json').writeAsStringSync(json);
      final all = [for (final p in line.patterns) ...p.shape];
      index.add(LineIndexEntry(
        key: key,
        routeId: line.routeId,
        shortName: line.shortName,
        longName: line.longName,
        kind: kind,
        color: line.color,
        municipality: l['municipality'] as String?,
        concession: l['concession'] as String?,
        lastServiceDate: line.lastServiceDate,
        shapes: [
          for (final p in line.patterns)
            [
              for (final q in simplifyPolyline(p.shape, 20))
                [_r(q[0]), _r(q[1])]
            ]
        ],
        bbox: [
          all.map((p) => p[0]).reduce((a, b) => a < b ? a : b),
          all.map((p) => p[1]).reduce((a, b) => a < b ? a : b),
          all.map((p) => p[0]).reduce((a, b) => a > b ? a : b),
          all.map((p) => p[1]).reduce((a, b) => a > b ? a : b),
        ],
      ));
      stdout.writeln('  $key: ${line.patterns.length} recorridos, ${line.trips.length} expediciones, '
          '${(json.length / 1024).round()} KB, hasta ${line.lastServiceDate}');
    }
  }
  File('${outDir.path}/index.json')
      .writeAsStringSync(jsonEncode([for (final e in index) e.toJson()]));
  stdout.writeln('OK: ${index.length} líneas en assets/lines/index.json');
}


double _r(double v) => (v * 1e5).round() / 1e5;
