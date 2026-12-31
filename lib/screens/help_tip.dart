import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _prefix = 'ayuda_vista_';

/// Consejos de ayuda: uno por pantalla, se ven hasta que el conductor pulsa
/// "Entendido". Desde ⓘ se pueden volver a ver todos.
const helpTips = <String, (IconData, String)>{
  'recorrido': (
    Icons.route,
    'Toca el nombre de la línea, arriba, para cambiar de línea. Debajo eliges el sentido o la variante. '
        'Las flechas marcan hacia dónde va el autobús. Toca una parada para ver sus próximas salidas y '
        'mantén pulsado el mapa para dejar una nota.'
  ),
  'gps': (
    Icons.my_location,
    'El punto azul es tu posición. Con «Guiar» el mapa te sigue y gira con el autobús, y arriba salen '
        'el giro, la próxima parada y los metros. En cabecera la guía termina sola. Pon el móvil en un '
        'soporte y no lo toques conduciendo.',
  ),
  'pantalla_completa': (
    Icons.fullscreen,
    'Para verla a pantalla completa, sin las barras del navegador: en iPhone, botón Compartir → «Añadir a '
        'pantalla de inicio»; en Android, menú ⋮ → «Añadir a pantalla de inicio» o «Instalar». Ábrela '
        'luego desde el icono. En iPhone empieza vacía: pasa antes tus notas con «Pasar a un compañero».'
  ),
  'tramo_aprox': (
    Icons.timeline,
    'Las líneas discontinuas son tramos que el CRTM no publica dibujados: se unen las paradas en recta. '
        'El autobús va por la calle, no por la recta.'
  ),
  'horarios': (
    Icons.schedule,
    'Cambia de día con «Cambiar». Toca una salida para ver todas sus horas de paso y añadirla a tu turno. '
        'Si el día es festivo te lo avisa arriba.'
  ),
  'turno': (
    Icons.badge,
    'Aquí ves las salidas que añadiste desde Horarios, el tiempo de regulación entre una y otra y tus relevos.'
  ),
  'notas': (
    Icons.sticky_note_2,
    'Tus notas de la línea: obras, sitios donde no cabe el autobús, paradas provisionales… '
        'Puedes exportarlas y pasárselas a un compañero.'
  ),
  'errores': (
    Icons.report_problem_outlined,
    'Apunta aquí lo que no cuadra: una parada mal situada, un horario que no es, un recorrido que ha '
        'cambiado… Se guarda en tu móvil. Tócalo para cambiarlo o marcarlo como avisado o resuelto, y '
        'compártelo con el botón de arriba. Si la app falla, el fallo se apunta solo.'
  ),
  'gpx': (
    Icons.gps_fixed,
    'Importa una ruta GPX grabada (por ejemplo, de Wikiloc). La app adivina la línea y te enseña dónde '
        'se separa del recorrido oficial. Las rutas viejas pueden tener desvíos que ya no existen.'
  ),
};

/// Tarjeta de ayuda que se cierra con "Entendido" y no vuelve a salir.
class HelpTip extends StatefulWidget {
  final String id;
  const HelpTip(this.id, {super.key});
  @override
  State<HelpTip> createState() => _HelpTipState();
}

class _HelpTipState extends State<HelpTip> {
  bool? _seen;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _seen = p.getBool('$_prefix${widget.id}') ?? false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tip = helpTips[widget.id];
    if (_seen != false || tip == null) return const SizedBox.shrink();
    return Card(
      color: Colors.blueGrey.shade800,
      margin: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(tip.$1, color: Colors.lightBlueAccent),
            const SizedBox(width: 10),
            Expanded(child: Text(tip.$2, style: const TextStyle(color: Colors.white))),
          ]),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () async {
                setState(() => _seen = true);
                (await SharedPreferences.getInstance()).setBool('$_prefix${widget.id}', true);
              },
              child: const Text('Entendido', style: TextStyle(color: Colors.white)),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Vuelve a enseñar todos los consejos.
Future<void> resetHelpTips() async {
  final p = await SharedPreferences.getInstance();
  for (final id in helpTips.keys) {
    await p.remove('$_prefix$id');
  }
}
