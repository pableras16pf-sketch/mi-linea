import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../geo/gpx.dart';

/// Nota práctica de un conductor sobre un punto de la línea.
class Note {
  final String id;
  final String line;
  final String? stopId; // si va ligada a una parada
  final double lat, lon;
  final String kind; // atasco | giro | no_cabe | aviso | otro
  final String text;
  final DateTime createdAt;
  Note({
    required this.id,
    required this.line,
    required this.stopId,
    required this.lat,
    required this.lon,
    required this.kind,
    required this.text,
    required this.createdAt,
  });
  Map<String, dynamic> toJson() => {
        'id': id, 'line': line, 'stopId': stopId, 'lat': lat, 'lon': lon,
        'kind': kind, 'text': text, 'createdAt': createdAt.toIso8601String(),
      };
  factory Note.fromJson(Map<String, dynamic> j) => Note(
        id: j['id'],
        line: j['line'],
        stopId: j['stopId'],
        lat: (j['lat'] as num).toDouble(),
        lon: (j['lon'] as num).toDouble(),
        kind: j['kind'] ?? 'otro',
        text: j['text'] ?? '',
        createdAt: DateTime.parse(j['createdAt']),
      );
}

const noteKinds = {
  'atasco': 'Atasco',
  'giro': 'Giro complicado',
  'no_cabe': 'No cabe el autobús',
  'aviso': 'Aviso',
  'otro': 'Otro',
};

/// Aviso de error: algo que no cuadra en los datos (parada, horario,
/// recorrido...) o un fallo de la propia app. Se guarda en el móvil y se
/// puede cambiar, marcar como resuelto o borrar.
class ErrorReport {
  final String id;
  String line;
  String? stopId;
  String kind;
  String text;
  String status; // pendiente | avisado | resuelto
  final DateTime createdAt;
  DateTime updatedAt;

  /// true si lo apuntó la app sola al fallar; [detail] lleva los datos técnicos.
  final bool auto;
  final String detail;

  /// Veces que se ha repetido (sólo los automáticos).
  int count;

  /// Compartido con el grupo (servidor).
  bool shared;

  /// Clave secreta del aviso: sólo la tiene el móvil que lo creó (sirve para
  /// cambiarlo o borrarlo en el servidor). Null en avisos de compañeros.
  final String? token;

  /// Quién lo escribió (alias que elige el conductor).
  String author;

  /// Nombre de la parada, para quien no tenga esa línea cargada.
  String? stopName;

  /// Hay cambios que todavía no se han mandado al servidor.
  bool dirty;

  /// Borrado aquí; falta avisar al servidor.
  bool deleted;

  bool get mine => token != null;

  ErrorReport({
    required this.id,
    required this.line,
    this.stopId,
    required this.kind,
    required this.text,
    this.status = 'pendiente',
    required this.createdAt,
    DateTime? updatedAt,
    this.auto = false,
    this.detail = '',
    this.count = 1,
    this.shared = false,
    this.token,
    this.author = '',
    this.stopName,
    this.dirty = false,
    this.deleted = false,
  }) : updatedAt = updatedAt ?? createdAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'line': line,
        if (stopId != null) 'stopId': stopId,
        'kind': kind,
        'text': text,
        'status': status,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        if (auto) 'auto': true,
        if (detail.isNotEmpty) 'detail': detail,
        if (count > 1) 'count': count,
        if (shared) 'shared': true,
        if (token != null) 'token': token,
        if (author.isNotEmpty) 'author': author,
        if (stopName != null) 'stopName': stopName,
        if (dirty) 'dirty': true,
        if (deleted) 'deleted': true,
      };

  /// Para pasarlo a un compañero por fichero: sin la clave secreta.
  /// Sin la marca de compartido: al importarlo no debe parecer un aviso del
  /// grupo (se borraría al entrar en uno).
  Map<String, dynamic> toShareJson() => toJson()
    ..remove('token')
    ..remove('dirty')
    ..remove('deleted')
    ..remove('shared');

  /// Lo que se manda al servidor: si cambia mientras se envía, hay que
  /// volver a mandarlo.
  String get sendFingerprint => jsonEncode([kind, text, status, shared, deleted, stopId, stopName, line, author]);

  factory ErrorReport.fromJson(Map<String, dynamic> j) => ErrorReport(
        id: j['id'],
        line: j['line'] ?? '',
        stopId: j['stopId'],
        kind: errorKinds.containsKey(j['kind']) ? j['kind'] : 'otro',
        text: j['text'] ?? '',
        status: errorStatuses.containsKey(j['status']) ? j['status'] : 'pendiente',
        createdAt: DateTime.parse(j['createdAt']),
        updatedAt: j['updatedAt'] == null ? null : DateTime.parse(j['updatedAt']),
        auto: j['auto'] == true,
        detail: j['detail'] ?? '',
        count: (j['count'] as num?)?.toInt() ?? 1,
        shared: j['shared'] == true,
        token: j['token'],
        author: j['author'] ?? '',
        stopName: j['stopName'],
        dirty: j['dirty'] == true,
        deleted: j['deleted'] == true,
      );
}

const errorKinds = {
  'parada': 'Parada (mal situada, no existe, nombre mal)',
  'horario': 'Horario que no cuadra',
  'recorrido': 'Recorrido distinto al real',
  'festivo': 'Festivo o día sin servicio',
  'app': 'Fallo de la app',
  'otro': 'Otro',
};

const errorStatuses = {
  'pendiente': 'Pendiente',
  'avisado': 'Ya avisado',
  'resuelto': 'Resuelto',
};

/// Parada suprimida temporalmente (la marca el conductor).
class Suppression {
  final String stopId;
  final DateTime from;
  final DateTime? until;
  final String reason;
  Suppression({required this.stopId, required this.from, this.until, required this.reason});
  bool activeOn(DateTime d) {
    final day = DateTime(d.year, d.month, d.day);
    return !day.isBefore(DateTime(from.year, from.month, from.day)) &&
        (until == null ||
            !day.isAfter(DateTime(until!.year, until!.month, until!.day)));
  }

  Map<String, dynamic> toJson() => {
        'stopId': stopId,
        'from': from.toIso8601String(),
        'until': until?.toIso8601String(),
        'reason': reason,
      };
  factory Suppression.fromJson(Map<String, dynamic> j) => Suppression(
        stopId: j['stopId'],
        from: DateTime.parse(j['from']),
        until: j['until'] == null ? null : DateTime.parse(j['until']),
        reason: j['reason'] ?? '',
      );
}

/// Turno del día que apunta el conductor: expediciones asignadas + relevos.
class Shift {
  final String date; // yyyymmdd
  final List<String> tripIds;
  final List<Relief> reliefs;
  Shift({required this.date, required this.tripIds, required this.reliefs});
  Map<String, dynamic> toJson() => {
        'date': date,
        'tripIds': tripIds,
        'reliefs': reliefs.map((r) => r.toJson()).toList(),
      };
  factory Shift.fromJson(Map<String, dynamic> j) => Shift(
        date: j['date'],
        tripIds: List<String>.from(j['tripIds'] ?? const []),
        reliefs: [for (final r in j['reliefs'] ?? const []) Relief.fromJson(r)],
      );
}

class Relief {
  final int minuteOfDay;
  final String place;
  final String note;
  Relief({required this.minuteOfDay, required this.place, required this.note});
  Map<String, dynamic> toJson() => {'m': minuteOfDay, 'place': place, 'note': note};
  factory Relief.fromJson(Map<String, dynamic> j) =>
      Relief(minuteOfDay: j['m'], place: j['place'] ?? '', note: j['note'] ?? '');
}

/// Dónde se guarda el JSON del conductor. En el móvil y en el navegador se
/// usa SharedPreferences (en web, el almacenamiento local del navegador).
abstract class StoreBackend {
  Future<String?> read();
  Future<void> write(String data);

  /// Guarda aparte una copia de datos que no se han podido leer, para no
  /// perderlos al sobrescribir.
  Future<void> writeBackup(String data);
}

class PrefsBackend implements StoreBackend {
  static const key = 'linea_conductor_v1';
  @override
  Future<String?> read() async => (await SharedPreferences.getInstance()).getString(key);
  @override
  Future<void> write(String data) async =>
      (await SharedPreferences.getInstance()).setString(key, data);
  @override
  Future<void> writeBackup(String data) async => (await SharedPreferences.getInstance())
      .setString('${key}_danado_${DateTime.now().millisecondsSinceEpoch}', data);
}

class MemoryBackend implements StoreBackend {
  String? data;
  @override
  Future<String?> read() async => data;
  @override
  Future<void> write(String d) async => data = d;
  String? backup;
  @override
  Future<void> writeBackup(String d) async => backup = d;
}

/// Todo lo que el conductor guarda en su móvil. Un único JSON, sin servidor.
class AppStore {
  List<Note> notes = [];
  List<Suppression> suppressions = [];
  Map<String, Shift> shifts = {}; // por fecha
  List<Track> tracks = [];

  /// Festivos marcados a mano: "yyyymmdd@ámbito", donde el ámbito es el
  /// municipio (líneas urbanas) o la clave de la línea (interurbanas).
  Set<String> holidays = {};

  /// Avisos de error, los más nuevos primero.
  List<ErrorReport> errors = [];

  /// Grupo de avisos compartidos (código secreto y nombre), alias del
  /// conductor y última sincronización con el servidor.
  String? groupCode, groupName;
  String alias = '';
  DateTime? lastSync;

  /// Si los datos guardados no se pudieron leer, el motivo (para avisar).
  String? loadError;

  StoreBackend? _backend;

  static Future<AppStore> open({StoreBackend? backend}) async {
    final b = backend ?? PrefsBackend();
    final s = AppStore().._backend = b;
    final txt = await b.read();
    if (txt != null && txt.isNotEmpty) {
      try {
        s._load(jsonDecode(txt));
      } catch (e) {
        // Datos dañados: se guarda una copia aparte ANTES de que el próximo
        // cambio los sobrescriba, y se avisa al conductor.
        s._load(const {});
        try {
          await b.writeBackup(txt);
          s.loadError = 'No se pudieron leer tus datos guardados ($e). '
              'Se ha guardado una copia aparte y la app empieza de cero.';
        } catch (e2) {
          s.loadError = 'No se pudieron leer tus datos guardados ($e) ni hacer '
              'una copia ($e2). Si haces cambios, se sobrescribirán.';
        }
      }
    }
    return s;
  }

  void _load(Map<String, dynamic> j) {
    notes = [for (final e in j['notes'] ?? const []) Note.fromJson(e)];
    suppressions = [for (final e in j['suppressions'] ?? const []) Suppression.fromJson(e)];
    shifts = {
      for (final e in j['shifts'] ?? const [])
        (e['date'] as String): Shift.fromJson(e)
    };
    tracks = [for (final e in j['tracks'] ?? const []) Track.fromJson(e)];
    // Antes se guardaba sólo la fecha y valía para todas las líneas; entonces
    // la app era de líneas de Getafe, así que se pasan a Getafe.
    holidays = {
      for (final d in j['holidays'] ?? const [])
        if (d is String) d.contains('@') ? d : '$d@Getafe'
    };
    errors = [for (final e in j['errors'] ?? const []) ErrorReport.fromJson(e)];
    final g = j['grupo'] as Map<String, dynamic>?;
    groupCode = g?['codigo'];
    groupName = g?['nombre'];
    alias = g?['alias'] ?? '';
    lastSync = g?['ultima'] == null ? null : DateTime.tryParse(g!['ultima']);
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'notes': notes.map((e) => e.toJson()).toList(),
        'suppressions': suppressions.map((e) => e.toJson()).toList(),
        'shifts': shifts.values.map((e) => e.toJson()).toList(),
        'tracks': tracks.map((e) => e.toJson()).toList(),
        'holidays': (holidays.toList()..sort()),
        'errors': errors.map((e) => e.toJson()).toList(),
        'grupo': {
          if (groupCode != null) 'codigo': groupCode,
          if (groupName != null) 'nombre': groupName,
          'alias': alias,
          if (lastSync != null) 'ultima': lastSync!.toIso8601String(),
        },
      };

  Future<void> save() async {
    await _backend?.write(jsonEncode(toJson()));
  }

  /// Paquete para compartir con un compañero: notas, supresiones y avisos.
  /// Los festivos marcados a mano no se comparten: son decisión de cada uno.
  String exportNotes(String line) => const JsonEncoder.withIndent(' ').convert({
        'tipo': 'notas_linea_conductor',
        'version': 1,
        'linea': line,
        'notes': notes.where((n) => n.line == line).map((e) => e.toJson()).toList(),
        'suppressions': suppressions.map((e) => e.toJson()).toList(),
        'errors': [
          for (final e in errors)
            if (!e.auto && !e.deleted && e.line == line) e.toShareJson()
        ],
      });

  /// Importa notas de un compañero sin duplicar (por id). Devuelve cuántas añade.
  int importNotes(String jsonText) {
    final j = jsonDecode(jsonText) as Map<String, dynamic>;
    if (j['tipo'] != 'notas_linea_conductor') {
      throw const FormatException('No es un fichero de notas de esta app');
    }
    final ids = notes.map((n) => n.id).toSet();
    var added = 0;
    for (final e in j['notes'] ?? const []) {
      final n = Note.fromJson(e);
      if (ids.add(n.id)) {
        notes.add(n);
        added++;
      }
    }
    for (final e in j['suppressions'] ?? const []) {
      final s = Suppression.fromJson(e);
      final dup = suppressions.any((x) =>
          x.stopId == s.stopId && x.from == s.from && x.until == s.until);
      if (!dup) suppressions.add(s);
    }
    final errIds = errors.map((e) => e.id).toSet();
    for (final e in j['errors'] ?? const []) {
      final r = ErrorReport.fromJson(e)..shared = false; // ficheros viejos lo traían
      if (errIds.add(r.id)) {
        errors.add(r);
        added++;
      }
    }
    errors.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return added;
  }
}

String newId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${Object().hashCode.toRadixString(36)}';

/// Clave secreta aleatoria (para poder cambiar o borrar un aviso propio).
String newToken() {
  final r = Random.secure();
  return [for (var i = 0; i < 24; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
}

/// Texto legible de los avisos, para mandarlo por WhatsApp o correo.
String errorsAsText(List<ErrorReport> list, String Function(String? stopId) stopName) {
  final b = StringBuffer('Avisos de error (Mi Línea)\n');
  for (final e in list) {
    String two(int n) => n.toString().padLeft(2, '0');
    final d = e.createdAt;
    b.writeln();
    b.writeln('• ${errorKinds[e.kind]} · línea ${e.line} · ${two(d.day)}/${two(d.month)}/${d.year} '
        '${two(d.hour)}:${two(d.minute)} · ${errorStatuses[e.status]}');
    if (e.stopId != null) b.writeln('  Parada: ${stopName(e.stopId)}');
    if (e.text.isNotEmpty) b.writeln('  ${e.text}');
    if (e.count > 1) b.writeln('  Se ha repetido ${e.count} veces');
  }
  return b.toString();
}
