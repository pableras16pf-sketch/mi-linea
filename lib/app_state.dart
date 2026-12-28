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
import 'model/line_index.dart';
import 'sync/avisos_server.dart';
import 'sync/sync.dart';
import 'store/store.dart';

const defaultLine = 'PI2';
const _prefCurrent = 'linea_actual';

class AppState extends ChangeNotifier {
  LineData line;
  final AppStore store;

  /// Líneas que lleva la app (assets/lines/index.json).
  final List<LineIndexEntry> index;
  final Map<String, LineData> _cache = {};

  /// Avisos de arranque (datos dañados, etc.) que la app enseña arriba.
  final List<String> warnings;
  /// Servidor de avisos compartidos (puede estar sin configurar).
  final AvisosServer server;

  AppState(this.line, this.store,
      {List<String>? warnings, List<LineIndexEntry>? index, AvisosServer? server})
      : warnings = warnings ?? [if (store.loadError != null) store.loadError!],
        index = index ?? const [],
        server = server ?? AvisosServer(const ServerConfig('', '')) {
    _cache[keyFor(line)] = line;
  }

  /// Identificador de una línea: el del índice (PI2, 446, PARLA-1...).
  /// Las de Getafe usan su número, como antes, para no perder datos guardados.
  String keyFor(LineData l) {
    for (final e in index) {
      if (e.routeId == l.routeId) return e.key;
    }
    return l.shortName.toUpperCase();
  }

  /// Identificador de la línea que se está viendo (notas, avisos, rutas...).
  String get lineKey => keyFor(line);

  /// Nombre para enseñar: "PI2", "446", "1 · Parla".
  String get lineLabel => entry?.label ?? line.shortName;

  static Future<AppState> load() async {
    final store = await AppStore.open();
    final warnings = <String>[if (store.loadError != null) store.loadError!];
    final index = await loadIndex();
    final prefs = await SharedPreferences.getInstance();
    var key = prefs.getString(_prefCurrent) ?? defaultLine;
    if (!index.any((e) => e.key == key)) key = defaultLine;
    final line = await _loadLine(key, warnings);
    var cfg = ServerConfig.fromJson(const {});
    try {
      cfg = ServerConfig.fromJson(jsonDecode(await rootBundle.loadString('assets/config/servidor.json')));
    } catch (_) {}
    return AppState(line, store, warnings: warnings, index: index, server: AvisosServer(cfg));
  }

  static Future<List<LineIndexEntry>> loadIndex() async {
    final txt = await rootBundle.loadString('assets/lines/index.json');
    return [for (final e in jsonDecode(txt) as List) LineIndexEntry.fromJson(e)];
  }

  LineIndexEntry? entryFor(String key) {
    for (final e in index) {
      if (e.key == key) return e;
    }
    return null;
  }

  LineIndexEntry? get entry => entryFor(lineKey);

  static String _key(String key) => 'linea_datos_$key';

  /// Usa la versión descargada si existe; si no, la que viene con la app.
  static Future<LineData> _loadLine(String key, List<String> warnings) async {
    final saved = (await SharedPreferences.getInstance()).getString(_key(key));
    if (saved != null) {
      try {
        return LineData.fromJson(jsonDecode(saved));
      } catch (e) {
        warnings.add('Los horarios descargados de la línea $key no se pudieron leer ($e). '
            'Se usan los que trae la app: actualízalos desde ⓘ.');
      }
    }
    final txt = await rootBundle.loadString('assets/lines/$key.json');
    return LineData.fromJson(jsonDecode(txt));
  }

  /// Datos de otra línea (para comparar una ruta GPX), sin cambiar la actual.
  Future<LineData> lineFor(String key) async {
    final c = _cache[key];
    if (c != null) return c;
    final l = await _loadLine(key, warnings);
    _cache[key] = l;
    return l;
  }

  /// Cambia la línea que se está viendo y la recuerda para la próxima vez.
  Future<void> selectLine(String key) async {
    line = await lineFor(key);
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(_prefCurrent, key);
  }

  /// Sólo las urbanas se actualizan desde la app: el GTFS de interurbanos
  /// pesa 74 MB comprimido, demasiado para un móvil o un navegador.
  bool get canRefresh => entry?.isUrban ?? true;

  /// Descarga el GTFS actual del CRTM y regenera la línea.
  Future<void> refreshFromCrtm() async {
    if (!canRefresh) {
      throw Exception('Las interurbanas se actualizan con cada versión nueva de la app');
    }
    final resp = await http.get(Uri.parse(crtmUrbanGtfsUrl));
    if (resp.statusCode != 200) {
      throw Exception('El portal del CRTM respondió ${resp.statusCode}');
    }
    final json = await compute(_extractJson, (resp.bodyBytes, line.shortName, line.routeId));
    if (json == null) throw Exception('La línea $lineLabel ya no aparece en el GTFS');
    final key = lineKey;
    await (await SharedPreferences.getInstance()).setString(_key(key), jsonEncode(json));
    line = LineData.fromJson(json);
    _cache[key] = line;
    notifyListeners();
  }

  /// Avisos pendientes (para el número rojo del botón).
  int get pendingErrors => store.errors.where((e) => e.status == 'pendiente').length;

  var _logging = false;

  /// Apunta un fallo de la app como aviso. Si ya hay uno igual sin resolver,
  /// sólo suma una repetición. No avisa a la pantalla en el momento (el fallo
  /// puede venir de un repintado): lo hace en el siguiente ciclo.
  void logAppError(Object error, StackTrace? stack) {
    if (_logging) return; // un fallo al apuntar otro fallo: no entrar en bucle
    _logging = true;
    try {
      final msg = error.toString().split('\n').first;
      final text = msg.length > 300 ? '${msg.substring(0, 300)}…' : msg;
      final now = DateTime.now();
      ErrorReport? same;
      for (final e in store.errors) {
        if (e.auto && e.status != 'resuelto' && e.text == text) {
          same = e;
          break;
        }
      }
      if (same != null) {
        same.count++;
        same.updatedAt = now;
      } else {
        final st = (stack?.toString() ?? '').split('\n').take(12).join('\n');
        store.errors.insert(
            0,
            ErrorReport(
              id: newId(),
              line: lineKey,
              kind: 'app',
              text: text,
              createdAt: now,
              auto: true,
              token: newToken(),
              detail: st,
            ));
        if (store.errors.where((e) => e.auto).length > 50) {
          store.errors.remove(store.errors.lastWhere((e) => e.auto));
        }
      }
      Future(() async {
        notifyListeners();
        await store.save();
      }).catchError((_) {});
    } finally {
      _logging = false;
    }
  }

  bool get serverReady => server.config.enabled;
  bool get inGroup => store.groupCode != null;

  var _syncing = false;
  bool get syncing => _syncing;

  /// Último problema de conexión con el servidor (null si fue bien).
  String? syncError;

  /// Última vez que se habló bien con el servidor en esta sesión.
  DateTime? lastChecked;

  /// Sincroniza los avisos compartidos. Devuelve null si no tocaba.
  Future<SyncResult?> sync() async {
    if (!serverReady || !inGroup || _syncing) return null;
    _syncing = true;
    notifyListeners();
    try {
      final r = await syncReports(store, server);
      syncError = r.sendError;
      lastChecked = DateTime.now();
      await store.save();
      return r;
    } on ServerException catch (e) {
      syncError = e.message;
      return null;
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  /// Entra en un grupo con su código. Lanza [ServerException] si no vale.
  Future<void> joinGroup(String code, String alias) async {
    final c = code.trim().toUpperCase();
    final name = await server.groupName(c);
    _leave();
    store
      ..groupCode = c
      ..groupName = name
      ..alias = alias.trim()
      ..lastSync = null;
    await changed();
    await sync();
  }

  /// Crea un grupo nuevo y entra. Devuelve el código para pasarlo.
  Future<String> createGroup(String name, String alias) async {
    final code = await server.createGroup(name.trim());
    await joinGroup(code, alias);
    return code;
  }

  Future<void> leaveGroup() async {
    _leave();
    await changed();
  }

  void _leave() {
    // Los avisos de los compañeros eran del grupo: se quitan. Los propios se
    // quedan en el móvil, sin compartir.
    store.errors.removeWhere((e) => e.shared && !e.mine);
    for (final e in store.errors) {
      e
        ..shared = false
        ..dirty = false;
    }
    store.errors.removeWhere((e) => e.deleted);
    store
      ..groupCode = null
      ..groupName = null
      ..lastSync = null;
    syncError = null;
  }

  Future<void> changed() async {
    notifyListeners();
    await store.save();
  }

  LineConfig get config => lineConfigFor(lineKey, municipality: entry?.municipality);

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

  /// Municipio de la línea cuyas fiestas locales faltan para ese año, o null.
  String? missingLocalHolidays(DateTime day) {
    final m = config.municipality;
    return m != null && !hasLocalHolidays(m, day.year) ? m : null;
  }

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

Map<String, dynamic>? _extractJson((List<int>, String, String) args) =>
    extractLine(unzipGtfs(args.$1), args.$2, routeId: args.$3, sourceUrl: crtmUrbanGtfsUrl)
        ?.toJson();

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
