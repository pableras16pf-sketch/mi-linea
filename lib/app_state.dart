import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' as http;
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'gtfs/download.dart';
import 'gtfs/extract.dart';
import 'model/line.dart';
import 'store/store.dart';

const defaultLine = 'PI2';

class AppState extends ChangeNotifier {
  LineData line;
  final AppStore store;
  AppState(this.line, this.store);

  static Future<AppState> load() async {
    final store = await AppStore.open();
    final line = await _loadLine(defaultLine);
    return AppState(line, store);
  }

  static Future<File> _downloadedFile(String short) async {
    final d = await getApplicationDocumentsDirectory();
    return File('${d.path}/lines/$short.json');
  }

  /// Usa la versión descargada si existe; si no, la que viene con la app.
  static Future<LineData> _loadLine(String short) async {
    final f = await _downloadedFile(short);
    if (await f.exists()) {
      try {
        return LineData.fromJson(jsonDecode(await f.readAsString()));
      } catch (_) {/* cae a la de la app */}
    }
    final txt = await rootBundle.loadString('assets/lines/$short.json');
    return LineData.fromJson(jsonDecode(txt));
  }

  /// Descarga el GTFS actual del CRTM y regenera la línea.
  Future<void> refreshFromCrtm() async {
    final resp = await http.get(Uri.parse(crtmUrbanGtfsUrl));
    if (resp.statusCode != 200) {
      throw Exception('El portal del CRTM respondió ${resp.statusCode}');
    }
    final bytes = resp.bodyBytes;
    final short = line.shortName;
    final json = await Isolate.run(() =>
        extractLine(unzipGtfs(bytes), short, sourceUrl: crtmUrbanGtfsUrl)
            ?.toJson());
    if (json == null) throw Exception('La línea $short ya no aparece en el GTFS');
    final f = await _downloadedFile(short);
    await f.create(recursive: true);
    await f.writeAsString(jsonEncode(json));
    line = LineData.fromJson(json);
    notifyListeners();
  }

  Future<void> changed() async {
    notifyListeners();
    await store.save();
  }

  bool isSuppressed(String stopId, DateTime day) =>
      store.suppressions.any((s) => s.stopId == stopId && s.activeOn(day));
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
      : super(notifier: state);
  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

Color lineColor(LineData l) {
  final v = int.tryParse(l.color, radix: 16);
  return v == null ? const Color(0xFFE60003) : Color(0xFF000000 | v);
}

int nowSecs() {
  final n = DateTime.now();
  return n.hour * 3600 + n.minute * 60 + n.second;
}

DateTime today() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

String fmtDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

const weekdayNames = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
