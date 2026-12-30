/// Festivos oficiales y qué hace cada línea en festivo.
///
/// El GTFS del CRTM (versión 20261205) sólo marca el 1 de enero, y sólo en
/// 30 de 117 líneas urbanas; el resto de festivos de 2027 no aparecen en
/// ninguna. Por eso la app los aplica ella misma.
library;

import 'line.dart';

enum HolidayScope { regional, local }

class OfficialHoliday {
  final String date; // yyyymmdd
  final String name;
  final HolidayScope scope;
  final String? municipality; // sólo para locales
  final String source;
  const OfficialHoliday(this.date, this.name, this.scope, this.source, [this.municipality]);
}

const _bocm2027 = 'BOCM núm. 234, 1/10/2026, Decreto 82/2026 (fiestas laborales 2027 en la Comunidad de Madrid)';
const _getafe2027 = 'Ayuntamiento de Getafe, acuerdo de Pleno anunciado el 23/9/2026 (pendiente de contrastar con la resolución de fiestas locales del BOCM)';

/// Comunidad de Madrid 2027: las 12 del anexo del Decreto 82/2026 (incluye
/// las nacionales). Las fiestas locales se añaden por municipio.
const officialHolidays = <OfficialHoliday>[
  OfficialHoliday('20270101', 'Año Nuevo', HolidayScope.regional, _bocm2027),
  OfficialHoliday('20270106', 'Epifanía del Señor', HolidayScope.regional, _bocm2027),
  OfficialHoliday('20270319', 'San José', HolidayScope.regional, _bocm2027),
  OfficialHoliday('20270325', 'Jueves Santo', HolidayScope.regional, _bocm2027),
  OfficialHoliday('20270326', 'Viernes Santo', HolidayScope.regional, _bocm2027),
  OfficialHoliday('20270501', 'Fiesta del Trabajo', HolidayScope.regional, _bocm2027),
  OfficialHoliday('20270816', 'Traslado de la Asunción de la Virgen', HolidayScope.regional, _bocm2027),
  OfficialHoliday('20271012', 'Fiesta Nacional de España', HolidayScope.regional, _bocm2027),
  OfficialHoliday('20271101', 'Todos los Santos', HolidayScope.regional, _bocm2027),
  OfficialHoliday('20271206', 'Día de la Constitución', HolidayScope.regional, _bocm2027),
  OfficialHoliday('20271208', 'Inmaculada Concepción', HolidayScope.regional, _bocm2027),
  OfficialHoliday('20271225', 'Natividad del Señor', HolidayScope.regional, _bocm2027),
  OfficialHoliday('20270506', 'Fiestas de Ntra. Sra. de los Ángeles (local)', HolidayScope.local, _getafe2027, 'Getafe'),
  OfficialHoliday('20270517', 'Fiestas de Ntra. Sra. de los Ángeles (local)', HolidayScope.local, _getafe2027, 'Getafe'),
];

/// Festivos conocidos para elegir la plantilla de domingos y festivos entre
/// las fechas sueltas del GTFS (el 8/12/2026, Inmaculada, en el 20261205).
final Set<String> knownHolidayDates = {
  '20261208',
  '20261225',
  for (final h in officialHolidays)
    if (h.scope == HolidayScope.regional) h.date,
};

/// Años para los que hay festivos oficiales cargados.
const officialHolidayYears = {2027};

/// Qué hace una línea en festivo.
enum HolidayPolicy {
  /// No circula (Pi2: confirmado por conductores de la línea).
  noService,

  /// Circula con el horario de domingo. Es lo habitual en las urbanas, pero
  /// no está verificado línea a línea: la app lo avisa.
  sundaySchedule,
}

class LineConfig {
  final String? municipality;
  final HolidayPolicy holidayPolicy;
  final bool policyConfirmed;
  const LineConfig({this.municipality, required this.holidayPolicy, this.policyConfirmed = false});
}

const _lineConfigs = <String, LineConfig>{
  'PI2': LineConfig(municipality: 'Getafe', holidayPolicy: HolidayPolicy.noService, policyConfirmed: true),
};

/// Configuración de una línea. Por defecto: horario de domingo, sin confirmar,
/// con las fiestas locales de [municipality] (null = sólo las de la Comunidad).
LineConfig lineConfigFor(String shortName, {String? municipality}) =>
    _lineConfigs[shortName.toUpperCase()] ??
    LineConfig(municipality: municipality, holidayPolicy: HolidayPolicy.sundaySchedule);

/// Festivo oficial que aplica a [day] en [municipality], o null.
OfficialHoliday? officialHolidayOn(DateTime day, String? municipality) {
  final key = ymd(day);
  for (final h in officialHolidays) {
    if (h.date != key) continue;
    if (h.scope == HolidayScope.regional) return h;
    if (municipality != null && h.municipality == municipality) return h;
  }
  return null;
}

/// ¿Hay fiestas locales cargadas de [municipality] para [year]?
bool hasLocalHolidays(String municipality, int year) => officialHolidays.any((h) =>
    h.scope != HolidayScope.regional && h.municipality == municipality && h.date.startsWith('$year'));
