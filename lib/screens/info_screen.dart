import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../model/holidays.dart';
import '../model/line.dart';
import 'help_tip.dart';

/// Versión de la app, para decirla al avisar de un fallo. Un test comprueba
/// que es la de pubspec.yaml.
const appVersion = '1.3.1';

class InfoScreen extends StatefulWidget {
  const InfoScreen({super.key});
  @override
  State<InfoScreen> createState() => _InfoScreenState();
}

class _InfoScreenState extends State<InfoScreen> {
  var _busy = false;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final line = app.line;
    final last = line.lastServiceDate;
    final expired = last.isNotEmpty && ymd(today()).compareTo(last) > 0;
    return Scaffold(
      appBar: AppBar(title: const Text('Datos y avisos')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Card(
          color: Color(0xFF5C1A1A),
          child: Padding(
            padding: EdgeInsets.all(12),
            child: Text('No uses la app mientras conduces. Consúltala parado: '
                'en cabecera, en el relevo o en regulación.',
                style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ),
        const SizedBox(height: 12),
        Text('Línea ${app.lineLabel}', style: Theme.of(context).textTheme.titleLarge),
        Text(line.longName),
        const SizedBox(height: 12),
        const Text('Versión de la app: $appVersion'),
        Text('Versión de los datos: ${line.meta.feedVersion}'),
        Text('Generados: ${line.meta.generatedAt.split('T').first}'),
        Text('Horarios válidos hasta: ${_fmtYmd(last)}',
            style: TextStyle(color: expired ? Colors.red : null)),
        if (expired) const Text('Los horarios han caducado: actualiza los datos.', style: TextStyle(color: Colors.red)),
        const SizedBox(height: 12),
        FilledButton.icon(
          icon: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.cloud_download),
          label: const Text('Actualizar datos del CRTM'),
          onPressed: _busy || !app.canRefresh ? null : () => _refresh(context),
        ),
        const SizedBox(height: 4),
        Text(
            app.canRefresh
                ? 'Descarga unos 9 MB. Mejor con wifi.'
                : 'Las interurbanas se actualizan con cada versión nueva de la app: '
                    'el fichero del CRTM pesa 74 MB.',
            style: const TextStyle(fontSize: 12)),
        const Divider(height: 32),
        Text('Festivos', style: Theme.of(context).textTheme.titleMedium),
        Text(app.config.holidayPolicy == HolidayPolicy.noService
            ? 'En festivo esta línea no circula'
                '${app.config.policyConfirmed ? ' (confirmado por conductores)' : ''}.'
            : app.line.hasRegularSunday
                ? 'En festivo se aplica el horario de domingo de la línea'
                    '${app.config.policyConfirmed ? '' : ' (sin confirmar para esta línea)'}.'
                : app.holidayTemplate != null
                    ? 'El CRTM no publica horario de domingo para esta línea. En domingos y '
                        'festivos se enseña el del ${fmtDate(parseYmd(app.holidayTemplate!)!)}, último '
                        'festivo de los datos (sin confirmar que siga vigente).'
                    : 'El CRTM no publica horario de domingos ni festivos para esta línea.'),
        const SizedBox(height: 4),
        for (final h in officialHolidays.where((h) =>
            h.scope == HolidayScope.regional || h.municipality == app.config.municipality))
          Text('${h.date.substring(6)}/${h.date.substring(4, 6)}/${h.date.substring(0, 4)}  ${h.name}'),
        const SizedBox(height: 4),
        Text('Fuentes: ${{
          for (final h in officialHolidays.where((h) =>
              h.scope == HolidayScope.regional || h.municipality == app.config.municipality))
            h.source
        }.join('; ')}.', style: const TextStyle(fontSize: 12)),
        if (app.missingLocalHolidays(today()) != null)
          Text(
              'Faltan las fiestas locales de ${app.missingLocalHolidays(today())} de ${today().year}: '
              'no las he encontrado publicadas. Márcalas en Horarios.',
              style: const TextStyle(fontSize: 12, color: Colors.amber)),
        if (app.store.holidays.any((h) => h.endsWith('@${app.holidayScope}')))
          Text(
              'Marcados por ti para ${app.config.municipality ?? 'esta línea'}: '
              '${app.store.holidays.where((h) => h.endsWith('@${app.holidayScope}')).length}',
              style: const TextStyle(fontSize: 12)),
        const Divider(height: 32),
        OutlinedButton.icon(
          icon: const Icon(Icons.lightbulb_outline),
          label: const Text('Volver a ver los consejos de ayuda'),
          onPressed: () async {
            await resetHelpTips();
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Los consejos saldrán otra vez en cada pantalla')));
            }
          },
        ),
        const Divider(height: 32),
        InkWell(
          onTap: () => launchUrl(Uri.parse('https://www.crtm.es')),
          child: const Text('Powered by CRTM',
              style: TextStyle(decoration: TextDecoration.underline, fontSize: 18)),
        ),
        const SizedBox(height: 8),
        const Text('Datos de horarios, paradas y recorridos: Consorcio Regional de Transportes '
            'de Madrid, Portal de Datos Abiertos (GTFS de Autobuses Urbanos y de Autobuses Interurbanos), procesados '
            'por esta app. El CRTM avisa de que son datos parciales y no garantiza su exactitud.\n\n'
            'Esta app no es oficial: no está hecha ni respaldada por el CRTM ni por ninguna '
            'empresa operadora.\n\n'
            'Mapas, y los tramos del recorrido corregidos por calles: © colaboradores de OpenStreetMap (ODbL).\n\n'
            '© 2026 El autor de Mi Línea. Todos los derechos reservados. No se permite copiar, modificar '
            'ni redistribuir la app sin su permiso. Los datos del CRTM y los mapas de OpenStreetMap '
            'conservan sus propias licencias.\n\n'
            'Notas, turnos, paradas suprimidas y rutas GPX se guardan sólo en este móvil.'),
        TextButton(
          onPressed: () => launchUrl(Uri.parse('https://www.crtm.es/licencia-de-uso')),
          child: const Text('Licencia de uso de los datos del CRTM'),
        ),
      ]),
    );
  }

  String _fmtYmd(String s) =>
      s.length == 8 ? '${s.substring(6)}/${s.substring(4, 6)}/${s.substring(0, 4)}' : '—';

  Future<void> _refresh(BuildContext context) async {
    final app = AppScope.of(context);
    setState(() => _busy = true);
    String msg;
    try {
      await app.refreshFromCrtm();
      msg = 'Datos actualizados (versión ${app.line.meta.feedVersion})';
    } catch (e) {
      msg = 'No se pudo actualizar: $e';
    }
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(content: Text(msg)));
  }
}
