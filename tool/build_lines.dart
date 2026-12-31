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
import 'package:linea_conductor/model/holidays.dart';
import 'package:linea_conductor/model/line.dart';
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
  final warnings = <String>[];
  final stale = <String>[]; // cambian con el mismo GTFS y la misma revisión
  final templates = <String, int>{};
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
      final file = File('${outDir.path}/$key.json');
      if (file.existsSync() && needsRevision(file.readAsStringSync(), json)) stale.add(key);
      file.writeAsStringSync(json);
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
      warnings.addAll(validateLine(key, line));
      final tpl = line.holidayTemplateDate(knownHolidayDates);
      if (tpl != null) templates[tpl] = (templates[tpl] ?? 0) + 1;
      stdout.writeln('  $key: ${line.patterns.length} recorridos, ${line.trips.length} expediciones, '
          '${(json.length / 1024).round()} KB, hasta ${line.lastServiceDate}');
    }
  }
  // Plantilla de domingos y festivos común: la fecha suelta más repetida.
  final tpl = templates.isEmpty
      ? null
      : (templates.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
  final out = [
    for (final e in index) {...e.toJson(), 'holidayTemplate': ?tpl}
  ];
  File('${outDir.path}/index.json').writeAsStringSync(jsonEncode(out));
  stdout.writeln('Plantilla de domingos y festivos: ${tpl ?? 'ninguna'}');
  if (warnings.isNotEmpty) {
    stdout.writeln('\nAVISOS DE LOS DATOS (${warnings.length}):');
    for (final w in warnings) {
      stdout.writeln('  - $w');
    }
  }
  stdout.writeln('OK: ${index.length} líneas en assets/lines/index.json');
  if (stale.isNotEmpty) {
    stderr.writeln('\nERROR: con el mismo GTFS han cambiado los datos de ${stale.join(', ')}. '
        'Sube dataRevision en lib/gtfs/extract.dart y vuelve a generarlos: si no, quien ya '
        'tenga descargados los de antes no recibirá los nuevos.');
    exitCode = 1;
  }
}

/// Si los datos nuevos cambian respecto a los guardados sin que haya subido
/// la versión del CRTM ni [dataRevision].
bool needsRevision(String oldJson, String newJson) {
  final a = jsonDecode(oldJson) as Map<String, dynamic>, b = jsonDecode(newJson) as Map<String, dynamic>;
  final ma = LineMeta.fromJson(a.remove('meta')), mb = LineMeta.fromJson(b.remove('meta'));
  return ma.feedVersion == mb.feedVersion && ma.revision >= mb.revision && jsonEncode(a) != jsonEncode(b);
}

/// Revisa los datos de una línea por tipo de día, en una semana normal de los
/// datos: sin domingo propio, días sin servicio, horarios superpuestos y horas
/// de paso que van hacia atrás.
List<String> validateLine(String key, LineData line) {
  final out = <String>[];
  final start = parseYmd(line.services.map((s) => s.start).where((v) => v.isNotEmpty).reduce((a, b) => a.compareTo(b) < 0 ? a : b));
  if (start == null) return ['$key: sin fechas de servicio'];
  // Una semana normal: cinco semanas después del inicio (lejos del puente
  // de diciembre y de los viernes que el CRTM excluye).
  var monday = start.add(const Duration(days: 35));
  monday = monday.subtract(Duration(days: monday.weekday - 1));
  final counts = [for (var i = 0; i < 7; i++) line.tripsOn(monday.add(Duration(days: i))).length];
  if (!line.hasRegularSunday) {
    final tpl = line.holidayTemplateDate(knownHolidayDates);
    out.add('$key: sin horario de domingo propio; plantilla de festivo: '
        '${tpl == null ? 'ninguna' : '$tpl (${line.tripsOn(parseYmd(tpl)!).length} expediciones)'}');
  }
  const names = ['L', 'M', 'X', 'J', 'V', 'S', 'D'];
  for (var i = 0; i < 5; i++) {
    final d = monday.add(Duration(days: i));
    if (counts[i] == 0) out.add('$key: ${names[i]} ${ymd(d)} sin servicio');
    if (line.overlapOn(d)) out.add('$key: ${names[i]} ${ymd(d)} con horarios superpuestos ($counts)');
  }
  var back = 0;
  for (final t in line.trips) {
    for (var i = 1; i < t.times.length; i++) {
      if (t.times[i] < t.times[i - 1]) {
        back++;
        break;
      }
    }
  }
  if (back > 0) out.add('$key: $back expediciones con alguna hora de paso que va hacia atrás');
  return out;
}

double _r(double v) => (v * 1e5).round() / 1e5;
