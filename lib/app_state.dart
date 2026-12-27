import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'gtfs/download.dart';
import 'gtfs/extract.dart';
import 'model/holidays.dart';
import 'model/line.dart';
import 'store/store.dart';

const defaultLine = 'PI2';

class AppState extends ChangeNotifier {
  LineData line;
  final AppStore store;

  /// Avisos de arranque (datos dañados, etc.) que la app enseña arriba.
  final List<String> warnings;
  AppState(this.line, this.store, {List<String>? warnings})
      : warnings = warnings ?? [if (store.loadError != null) store.loadError!];

  static Future<AppState> load() async {
    final store = await AppStore.open();
    final warnings = <String>[if (store.loadError != null) store.loadError!];
    final line = await _loadLine(defaultLine, warnings);
    return AppState(line, store, warnings: warnings);
  }

  static String _key(String short) => 'linea_datos_$short';

  /// Usa la versión descargada si existe; si no, la que viene con la app.
  static Future<LineData> _loadLine(String short, List<String> warnings) async {
    final saved = (await SharedPreferences.getInstance()).getString(_key(short));
    if (saved != null) {
      try {
        return LineData.fromJson(jsonDecode(saved));
      } catch (e) {
        warnings.add('Los horarios descargados no se pudieron leer ($e). '
            'Se usan los que trae la app: actualízalos desde ⓘ.');
      }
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
    final json = await compute(_extractJson, (resp.bodyBytes, line.shortName));
    if (json == null) throw Exception('La línea ${line.shortName} ya no aparece en el GTFS');
    await (await SharedPreferences.getInstance()).setString(_key(line.shortName), jsonEncode(json));
    line = LineData.fromJson(json);
    notifyListeners();
  }

  Future<void> changed() async {
    notifyListeners();
    await store.save();
  }

  LineConfig get config => lineConfigFor(line.shortName);

  /// Festivo oficial de ese día para esta línea (Comunidad de Madrid + local).
  OfficialHoliday? officialHoliday(DateTime day) => officialHolidayOn(day, config.municipality);

  /// Festivo marcado a mano por el conductor (otros municipios, cambios...).
  bool isUserHoliday(DateTime day) => store.holidays.contains(ymd(day));

  bool isHoliday(DateTime day) => isUserHoliday(day) || officialHoliday(day) != null;

  /// Nombre del festivo para enseñarlo, o null.
  String? holidayLabel(DateTime day) {
    final o = officialHoliday(day);
    if (o != null) return o.name;
    return isUserHoliday(day) ? 'Festivo marcado por ti' : null;
  }

  /// ¿Faltan festivos oficiales para el año de [day]?
  bool missingHolidayData(DateTime day) => !officialHolidayYears.contains(day.year);

  /// Expediciones del día teniendo en cuenta los festivos: según la línea,
  /// sin servicio o con el horario de domingo.
  List<TripData> tripsOn(DateTime day) {
    if (!isHoliday(day)) return line.tripsOn(day);
    return switch (config.holidayPolicy) {
      HolidayPolicy.noService => const [],
      HolidayPolicy.sundaySchedule => line.tripsAsWeekday(day, DateTime.sunday),
    };
  }

  Future<void> setHoliday(DateTime day, bool value) {
    value ? store.holidays.add(ymd(day)) : store.holidays.remove(ymd(day));
    return changed();
  }

  bool isSuppressed(String stopId, DateTime day) =>
      store.suppressions.any((s) => s.stopId == stopId && s.activeOn(day));
}

Map<String, dynamic>? _extractJson((List<int>, String) args) =>
    extractLine(unzipGtfs(args.$1), args.$2, sourceUrl: crtmUrbanGtfsUrl)?.toJson();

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
