import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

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

/// Todo lo que el conductor guarda en su móvil. Un único JSON, sin servidor.
class AppStore {
  List<Note> notes = [];
  List<Suppression> suppressions = [];
  Map<String, Shift> shifts = {}; // por fecha
  List<Track> tracks = [];

  File? _file;

  static Future<AppStore> open({Directory? dir}) async {
    final d = dir ?? await getApplicationDocumentsDirectory();
    final s = AppStore().._file = File('${d.path}/linea_conductor.json');
    if (await s._file!.exists()) {
      try {
        s._load(jsonDecode(await s._file!.readAsString()));
      } catch (_) {
        // Fichero dañado: se conserva una copia y se empieza de cero.
        await s._file!.copy('${s._file!.path}.bak');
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
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'notes': notes.map((e) => e.toJson()).toList(),
        'suppressions': suppressions.map((e) => e.toJson()).toList(),
        'shifts': shifts.values.map((e) => e.toJson()).toList(),
        'tracks': tracks.map((e) => e.toJson()).toList(),
      };

  Future<void> save() async {
    final f = _file;
    if (f == null) return;
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(toJson()));
    await tmp.rename(f.path);
  }

  /// Paquete para compartir con un compañero: notas y supresiones de una línea.
  String exportNotes(String line) => const JsonEncoder.withIndent(' ').convert({
        'tipo': 'notas_linea_conductor',
        'version': 1,
        'linea': line,
        'notes': notes.where((n) => n.line == line).map((e) => e.toJson()).toList(),
        'suppressions': suppressions.map((e) => e.toJson()).toList(),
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
    return added;
  }
}

String newId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${Object().hashCode.toRadixString(36)}';
