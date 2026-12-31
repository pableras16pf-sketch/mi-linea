import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../app_state.dart';
import '../geo/geo.dart';
import '../geo/live.dart';
import '../geo/route_path.dart';
import '../model/line.dart';
import '../standalone_stub.dart' if (dart.library.js_interop) '../standalone_web.dart';
import '../store/store.dart';
import 'help_tip.dart';
import 'line_map.dart';
import 'stop_sheet.dart';

class RouteScreen extends StatefulWidget {
  /// La pestaña se está viendo. Si no, el GPS, la animación y la pantalla
  /// encendida se pausan para no gastar batería.
  final bool active;
  const RouteScreen({super.key, this.active = true});
  @override
  State<RouteScreen> createState() => _RouteScreenState();
}

class _RouteScreenState extends State<RouteScreen> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  String? _patternId;
  String? _lineKey;
  var _showMap = true;

  // GPS: siempre encendido mientras se ve el mapa (punto azul). Con el botón
  // empieza la guía, que sigue el recorrido y termina sola en cabecera.
  // [_gps]: la suscripción, que se corta mientras la pestaña o la app no se ven.
  final _map = MapController();
  var _gpsOn = false;
  var _guiding = false;
  String? _arrived; // cabecera a la que se ha llegado
  Timer? _arrivedOff;
  var _starting = false; // pidiendo permisos: no admitir un segundo toque
  StreamSubscription<Position>? _gps;
  Timer? _refollow; // vuelve a seguir al autobús tras mover el mapa
  String? _suggestFor; // variante para la que se calculó la sugerencia
  PatternData? _suggest; // variante que encaja si va en sentido contrario
  Position? _pos;
  LiveGuide? _guide;
  LiveFix? _fix;
  var _follow = false;
  String? _gpsMsg;
  double _speed = 0; // m/s
  DateTime? _lastFix;

  // Lo que se ve (se anima hacia el último dato del GPS).
  LatLng? _shown;
  double _heading = 0; // grados desde el norte
  double _zoom = 16;
  late final AnimationController _anim =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..addListener(_tick);
  LatLng? _fromPos, _toPos;
  double _fromHead = 0, _toHead = 0, _fromZoom = 16, _toZoom = 16;

  bool get _navigating => _guiding && _shown != null;
  bool get _visible =>
      widget.active && (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _startGps(quiet: true));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _gps?.cancel();
    _refollow?.cancel();
    _arrivedOff?.cancel();
    _anim.dispose();
    WakelockPlus.disable().catchError((_) {});
    _setNavigating(false);
    super.dispose();
  }

  @override
  void didUpdateWidget(RouteScreen old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _syncStream();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncStream();

  /// Pone o quita la suscripción al GPS y la pantalla encendida según si el
  /// GPS está encendido y la pestaña se ve. En la web el navegador suelta la
  /// pantalla encendida al cambiar de app o recibir una llamada y no la
  /// recupera solo: por eso se vuelve a pedir al volver.
  void _syncStream() {
    final want = _gpsOn && _visible;
    if (want && _gps == null) {
      _gps = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 3),
      ).listen(_onPos, onError: (e) {
        if (mounted) setState(() => _gpsMsg = 'El GPS no responde ($e).');
      });
    } else if (!want && _gps != null) {
      _gps!.cancel();
      _gps = null;
      _anim.stop();
    }
    // La pantalla sólo se queda encendida durante la guía.
    (want && _guiding ? WakelockPlus.enable() : WakelockPlus.disable()).catchError((_) {});
    _setNavigating(want && _guiding);
  }

  AppState? _app;
  void _setNavigating(bool v) => _app?.navigating = v;

  /// Botón azul: empieza o termina la guía. El punto azul sigue en los dos casos.
  Future<void> _toggleGuide() async {
    if (_guiding) return _endGuide();
    if (!_gpsOn) await _startGps();
    if (!mounted) return;
    if (!_gpsOn) {
      // El aviso puede estar ya puesto: se cambia un momento para que se note
      // que se ha pulsado.
      final msg = _gpsMsg ?? 'Sin ubicación no se puede guiar.';
      setState(() => _gpsMsg = 'Buscando tu posición…');
      await Future.delayed(const Duration(milliseconds: 500));
      if (mounted && !_gpsOn) setState(() => _gpsMsg = msg);
      return;
    }
    _arrivedOff?.cancel();
    _guide?.reset();
    setState(() {
      _guiding = true;
      _arrived = null;
      _follow = true;
      _fix = _pos == null ? null : _update(_pos!);
    });
    _syncStream();
    _applyCamera();
  }

  /// Termina la guía y deja el mapa con el norte arriba siguiendo al punto azul.
  void _endGuide({String? arrived}) {
    _refollow?.cancel();
    _guide?.reset();
    _anim.stop();
    setState(() {
      _guiding = false;
      _fix = null;
      _follow = true;
      _arrived = arrived;
      _zoom = _toZoom = 16.5;
      if (_toPos != null) _shown = _toPos;
    });
    _syncStream();
    _applyCamera();
    _arrivedOff?.cancel();
    if (arrived != null) {
      _arrivedOff = Timer(const Duration(minutes: 1), () {
        if (mounted) setState(() => _arrived = null);
      });
    }
  }

  /// Enciende el GPS. [quiet]: al abrir la app; si no hay permiso o no hay
  /// GPS no se dice nada hasta que el conductor pulse el botón.
  Future<void> _startGps({bool quiet = false}) async {
    if (_starting || _gpsOn || !mounted) return;
    _starting = true;
    void say(String m) {
      if (mounted && !quiet) setState(() => _gpsMsg = m);
    }

    say('Buscando tu posición…');
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        say('Activa la ubicación del móvil para usar el GPS.');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        say(kIsWeb
            ? 'Para seguirte en el mapa hace falta permitir la ubicación '
                '(icono del candado junto a la dirección de la página).'
            : 'Para seguirte en el mapa hace falta permitir la ubicación '
                '(Ajustes del móvil → Aplicaciones → Mi Línea → Permisos).');
        return;
      }
      if (!mounted) return;
      _gpsOn = true;
      _syncStream();
      setState(() {});
    } catch (e) {
      say('No se pudo usar el GPS en este dispositivo ($e).');
    } finally {
      _starting = false;
    }
  }

  /// Si va en sentido contrario, busca otra variante de la línea por la que
  /// sí vaya en su sentido (para ofrecer el cambio; nunca se cambia sola).
  PatternData? _findOtherPattern(LineData line, PatternData current, double moveHeadRad) {
    final p = _pos;
    if (p == null) return null;
    PatternData? best;
    var bestD = 40.0;
    for (final q in line.patterns) {
      if (q.id == current.id) continue;
      final path = routePathOf(q, line.stopById);
      for (final (a, d) in path.candidates(p.latitude, p.longitude, 40)) {
        var diff = (path.bearingAt(a) - moveHeadRad).abs() % (2 * math.pi);
        if (diff > math.pi) diff = 2 * math.pi - diff;
        if (diff < math.pi / 3 && d < bestD) {
          bestD = d;
          best = q;
        }
      }
    }
    return best;
  }

  /// El rumbo del GPS sólo vale si el GPS da también velocidad: el navegador
  /// suele no darlo y Geolocator pone 0 (norte) en su lugar.
  bool _gpsHeadingOk(Position p) => p.heading.isFinite && p.heading >= 0 && p.speed.isFinite && p.speed > 0.5;

  LiveFix? _update(Position p) => _guide?.update(p.latitude, p.longitude,
      heading: _gpsHeadingOk(p) ? p.heading : _moveHead,
      speed: _speed,
      accuracy: p.accuracy,
      time: p.timestamp);

  String? _lastStopName;
  var _lastIsFirst = false; // circular: tras la cabecera viene otra vuelta
  String? _shownKey; // variante encuadrada en el mapa
  double? _moveHead; // rumbo del último desplazamiento claro (grados)

  void _onPos(Position p) {
    if (!mounted) return;
    final prev = _pos;

    // Velocidad: la del GPS o, si no la da (navegador), la calculada.
    var v = p.speed.isFinite && p.speed > 0 ? p.speed : 0.0;
    if (v == 0 && prev != null) {
      final dt = p.timestamp.difference(prev.timestamp).inMilliseconds / 1000;
      if (dt > 0.3) v = distanceM(prev.latitude, prev.longitude, p.latitude, p.longitude) / dt;
    }
    _speed = _speed * 0.5 + v * 0.5;
    if (prev != null && distanceM(prev.latitude, prev.longitude, p.latitude, p.longitude) > 8) {
      _moveHead = (bearing([prev.latitude, prev.longitude], [p.latitude, p.longitude]) * 180 / math.pi + 360) % 360;
    }
    final fix = _guiding ? _update(p) : null;

    // Rumbo: el del recorrido si vamos por él y en su sentido (más estable que
    // el del GPS); si no, el del GPS en marcha o el del último desplazamiento.
    var head = _toHead;
    if (fix != null && fix.offM < 40 && !fix.wrongWay && !fix.confirming) {
      head = fix.heading * 180 / math.pi;
    } else if (_gpsHeadingOk(p) && _speed > 2) {
      head = p.heading;
    } else if (_moveHead != null) {
      head = _moveHead!;
    }

    // Zoom según la velocidad: cerca en ciudad, más lejos en carretera.
    final kmh = _speed * 3.6;
    final zoom = !_guiding ? _zoom : kmh < 20 ? 17.0 : kmh < 50 ? 16.3 : kmh < 80 ? 15.6 : 15.0;

    setState(() {
      _pos = p;
      _fix = fix;
      _gpsMsg = null;
    });
    // En cabecera final la guía acaba sola y queda el punto azul.
    if (fix != null && fix.arrived) {
      _toPos = LatLng(p.latitude, p.longitude);
      _endGuide(arrived: _lastStopName);
      return;
    }
    final target = LatLng(p.latitude, p.longitude);
    if (_shown == null) {
      _shown = target;
      _heading = head;
      _zoom = zoom;
      _toPos = target;
      _toHead = head;
      _toZoom = zoom;
      _applyCamera();
      return;
    }
    _fromPos = _shown;
    _toPos = target;
    _fromHead = _heading;
    _toHead = _fromHead + _angleDiff(_fromHead, head);
    _fromZoom = _zoom;
    _toZoom = zoom;
    // La animación dura casi lo mismo que el hueco entre datos del GPS, para
    // no ir nunca por detrás aunque lleguen muy seguidos.
    final now = DateTime.now();
    final gap = _lastFix == null ? 1000 : now.difference(_lastFix!).inMilliseconds;
    _lastFix = now;
    _anim.duration = Duration(milliseconds: (gap * 0.9).clamp(100, 1000).round());
    _anim.forward(from: 0);
  }

  void _tick() {
    final t = Curves.easeInOut.transform(_anim.value);
    final a = _fromPos!, b = _toPos!;
    setState(() {
      _shown = LatLng(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t);
      _heading = _fromHead + (_toHead - _fromHead) * t;
      _zoom = _fromZoom + (_toZoom - _fromZoom) * t;
    });
    _applyCamera();
  }

  /// Cámara de navegación: el mapa gira para que la marcha vaya hacia arriba
  /// y el autobús queda en la parte de abajo, para ver más calle por delante.
  /// Sin guía, el norte queda arriba y el punto azul en el centro.
  void _applyCamera() {
    if (!_follow || _shown == null) return;
    try {
      if (!_guiding) {
        _map.moveAndRotate(_shown!, _zoom, 0);
        return;
      }
      final h = _map.camera.nonRotatedSize.height;
      final mpp = 156543.03 * math.cos(_shown!.latitude * math.pi / 180) / math.pow(2, _zoom);
      final ahead = h * 0.25 * mpp; // metros por delante del autobús
      final r = _heading * math.pi / 180;
      final center = LatLng(_shown!.latitude + ahead * math.cos(r) / 111320,
          _shown!.longitude + ahead * math.sin(r) / (111320 * math.cos(_shown!.latitude * math.pi / 180)));
      _map.moveAndRotate(center, _zoom, -_heading);
    } catch (_) {
      // El mapa aún no está pintado.
    }
  }

  double _angleDiff(double from, double to) {
    var d = (to - from) % 360;
    if (d > 180) d -= 360;
    if (d < -180) d += 360;
    return d;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    _app = app;
    final line = app.line;
    final key = app.lineKey;
    if (_lineKey != key) {
      _lineKey = key;
      _patternId = null;
    }
    final pattern = line.patternById[_patternId] ?? line.patterns.first;
    final path = routePathOf(pattern, line.stopById);
    if (_guide?.path != path) {
      _guide = LiveGuide(path,
          arriveM: LiveGuide.arrivalM(path, [for (final id in pattern.stops) line.stopById[id]!.name]));
      _fix = _pos == null || !_guiding ? null : _update(_pos!);
    }
    _lastStopName = line.stopById[pattern.stops.last]?.name;
    _lastIsFirst = pattern.stops.first == pattern.stops.last;
    if (_fix?.wrongWay ?? false) {
      if (_suggestFor != '${line.routeId}|${pattern.id}') {
        _suggestFor = '${line.routeId}|${pattern.id}';
        final h = _moveHead ?? (_pos?.heading ?? 0);
        _suggest = _findOtherPattern(line, pattern, h * math.pi / 180);
      }
    } else {
      _suggestFor = null;
      _suggest = null;
    }
    final color = lineColor(line);
    final day = today();

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(children: [
        Expanded(
          child: DropdownButton<String>(
            isExpanded: true,
            value: pattern.id,
            items: [
              for (final p in line.patterns)
                DropdownMenuItem(
                    value: p.id,
                    child: Text(patternLabel(line, p), overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _patternId = v),
          ),
        ),
        IconButton(
          tooltip: _showMap ? 'Ver lista' : 'Ver mapa',
          icon: Icon(_showMap ? Icons.list : Icons.map),
          onPressed: () => setState(() => _showMap = !_showMap),
        ),
      ]),
    );

    final stops = [for (final id in pattern.stops) line.stopById[id]!];

    Widget body;
    if (_showMap) {
      final notes = app.store.notes.where((n) => n.line == app.lineKey);
      // El mapa guarda su sitio al cambiar de línea o de variante: hay que
      // encuadrar la nueva.
      final shownKey = '${line.routeId}|${pattern.id}';
      if (_shownKey != null && _shownKey != shownKey && !_guiding) {
        _follow = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _guiding || path.points.length < 2) return;
          try {
            _map.fitCamera(CameraFit.bounds(
                bounds: LatLngBounds.fromPoints([for (final p in path.points) LatLng(p[0], p[1])]),
                padding: const EdgeInsets.all(32)));
          } catch (_) {} // el mapa aún no está en pantalla
        });
      }
      _shownKey = shownKey;
      body = Stack(children: [
        BaseMap(
          key: ValueKey('${line.routeId}|${pattern.id}'),
          controller: _map,
          onUserMove: () {
            if (_follow) setState(() => _follow = false);
            // Un toque sin querer no debe dejar de seguir al autobús: a los
            // 10 s sin tocar el mapa vuelve solo.
            _refollow?.cancel();
            if (!_guiding) return;
            _refollow = Timer(const Duration(seconds: 10), () {
              if (mounted && _guiding && !_follow) {
                setState(() => _follow = true);
                _applyCamera();
              }
            });
          },
          fitPoints: [
            for (final p in path.points) LatLng(p[0], p[1]),
            for (final s in stops) LatLng(s.lat, s.lon),
          ],
          // Navegando no: una pulsación larga sin querer abriría el teclado.
          onLongPress: _guiding ? null : (p) => addNoteDialog(context, lat: p.latitude, lon: p.longitude),
          layers: [
            ...routeLayers(path, color, arrows: !_navigating || _fix == null),
            if (_navigating && _fix != null) ...[
              // Lo ya recorrido, en gris; flechas sólo en lo que queda (3 km).
              PolylineLayer(polylines: [
                Polyline(
                  points: [for (final p in path.slice(0, _fix!.alongM)) LatLng(p[0], p[1])],
                  strokeWidth: 6,
                  color: Colors.grey.shade600,
                ),
              ]),
              RouteArrowsLayer(path: path, color: color, fromM: _fix!.alongM, toM: _fix!.alongM + 3000),
            ],
            MarkerLayer(markers: [
              for (var i = 0; i < stops.length; i++)
                if (i == stops.indexOf(stops[i]))
                  Marker(
                    point: LatLng(stops[i].lat, stops[i].lon),
                    width: i == 0 || i == stops.length - 1 ? 20 : 16,
                    height: i == 0 || i == stops.length - 1 ? 20 : 16,
                    child: GestureDetector(
                      onTap: () => showStopSheet(context, stops[i], pattern),
                      child: stopDot(
                          color: color,
                          suppressed: app.isSuppressed(stops[i].id, day),
                          head: i == 0 || i == stops.length - 1),
                    ),
                  ),
              for (final n in notes)
                Marker(
                  point: LatLng(n.lat, n.lon),
                  width: 28,
                  height: 28,
                  child: GestureDetector(
                    onTap: () => showNoteDialog(context, n),
                    child: const Icon(Icons.warning_amber_rounded,
                        color: Colors.amber, shadows: [Shadow(blurRadius: 4)]),
                  ),
                ),
              if (_shown != null && !_guiding)
                Marker(point: _shown!, width: 34, height: 34, child: const _BlueDot()),
              if (_navigating)
                Marker(
                  point: _shown!,
                  width: 40,
                  height: 40,
                  child: Transform.rotate(
                    angle: _heading * math.pi / 180,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.blueAccent,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: const [BoxShadow(blurRadius: 6, color: Colors.black)],
                      ),
                      child: const Icon(Icons.navigation, color: Colors.white, size: 22),
                    ),
                  ),
                ),
            ]),
          ],
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: Column(children: [
            if (inBrowserTab && !_guiding) const HelpTip('pantalla_completa'),
            const HelpTip('recorrido'),
            if (path.hasApprox) const HelpTip('tramo_aprox'),
            if (!_guiding) const HelpTip('gps'),
            if (_guiding || _gpsMsg != null || _arrived != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
                child: _gpsPanel(app, pattern, stops, day, path),
              ),
          ]),
        ),
        Positioned(
          right: 12,
          bottom: 16,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (_shown != null && !_follow)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: FloatingActionButton.small(
                  heroTag: 'centrar',
                  tooltip: _guiding ? 'Volver a seguirme' : 'Centrar en mi posición',
                  onPressed: () {
                    _refollow?.cancel();
                    setState(() {
                      _follow = true;
                      if (!_guiding) _zoom = _toZoom = 16.5;
                    });
                    _applyCamera();
                  },
                  child: const Icon(Icons.my_location),
                ),
              ),
            FloatingActionButton.extended(
              heroTag: 'gps',
              backgroundColor: _guiding ? Colors.grey.shade800 : Colors.blueAccent,
              foregroundColor: Colors.white,
              onPressed: _starting ? null : _toggleGuide,
              icon: Icon(_guiding ? Icons.close : Icons.navigation),
              label: Text(_guiding ? 'Terminar' : 'Guiar'),
            ),
          ]),
        ),
      ]);
    } else {
      final f = _fix;
      final next = f == null || f.wrongWay || f.confirming ? null : f.nextStop;
      body = ListView.builder(
        itemCount: stops.length,
        itemBuilder: (context, i) {
          final s = stops[i];
          final sup = app.isSuppressed(s.id, day);
          final nNotes = app.store.notes.where((n) => n.stopId == s.id).length;
          final isHead = i == 0 || i == stops.length - 1;
          return ListTile(
            selected: next == i,
            leading: CircleAvatar(
              backgroundColor: sup ? Colors.red : color,
              child: Text('${i + 1}', style: const TextStyle(color: Colors.white)),
            ),
            title: Text(s.name,
                style: TextStyle(
                  decoration: sup ? TextDecoration.lineThrough : null,
                  fontWeight: isHead ? FontWeight.bold : null,
                )),
            subtitle: Text([
              if (next == i) 'PRÓXIMA',
              if (isHead) 'Cabecera',
              if (s.code.isNotEmpty) 'Cód. ${s.code}',
              if (sup) 'SUPRIMIDA',
              if (nNotes > 0) '$nNotes nota(s)',
            ].join(' · ')),
            onTap: () => showStopSheet(context, s, pattern),
          );
        },
      );
    }
    return Column(children: [header, Expanded(child: body)]);
  }

  /// Cartel de arriba con la guía: giro, próxima parada y metros, en pequeño
  /// para dejar ver el mapa.
  Widget _gpsPanel(AppState app, PatternData pattern, List<StopData> stops, DateTime day, RoutePath path) {
    const small = TextStyle(fontSize: 13);
    const title = TextStyle(fontSize: 16, fontWeight: FontWeight.bold);
    final fix = _fix;
    final lines = <Widget>[];
    if (_gpsMsg != null) {
      lines.add(Text(_gpsMsg!, style: small));
    } else if (_arrived != null) {
      lines.add(Row(children: [
        const Icon(Icons.flag, size: 26, color: Colors.lightGreenAccent),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('En cabecera: $_arrived', maxLines: 1, overflow: TextOverflow.ellipsis, style: title),
            Text(
                _lastIsFirst
                    ? 'Guía terminada. Pulsa «Guiar» para la siguiente vuelta.'
                    : 'Guía terminada. Para volver, elige el otro sentido arriba.',
                style: small),
          ]),
        ),
      ]));
    } else if (fix != null && fix.wrongWay) {
      // Sentido contrario: la próxima parada y los giros serían falsos, así
      // que no se enseñan. Nunca se cambia de sentido solo.
      final sug = _suggest;
      lines.add(Row(children: [
        const Icon(Icons.u_turn_left, size: 28, color: Colors.redAccent),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Parece que vas en sentido contrario', style: title.copyWith(color: Colors.redAccent)),
            if (sug == null) const Text('Cambia el sentido en la lista de arriba.', style: small),
          ]),
        ),
      ]));
      if (sug != null) {
        lines.add(Padding(
          padding: const EdgeInsets.only(top: 6),
          child: SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              onPressed: () => setState(() => _patternId = sug.id),
              child: Text('Cambiar a ${patternLabel(app.line, sug)}',
                  maxLines: 2, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14)),
            ),
          ),
        ));
      }
    } else if (fix != null && fix.confirming) {
      lines.add(const Text('Confirmando sentido… avanza unos metros', style: title));
    } else if (fix != null && fix.offM > 80) {
      // Lo de la próxima parada ya no es información al momento: en segundo plano.
      final n = fix.nextStop;
      lines.add(Row(children: [
        const Icon(Icons.wrong_location_outlined, size: 26, color: Colors.orangeAccent),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Fuera del recorrido, a ${_m(fix.offM)}', style: title.copyWith(color: Colors.orangeAccent)),
            if (n != null)
              Text('Al volver: ${stops[n].name}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: small.copyWith(color: Colors.white54)),
          ]),
        ),
      ]));
    } else if (fix != null) {
      final turn = fix.offM < 60 ? fix.nextTurn : null;
      final n = fix.nextStop;
      final sup = n != null && app.isSuppressed(stops[n].id, day);
      lines.add(Row(children: [
        if (turn != null) ...[
          Semantics(
            label: turn.text,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(
                  turn.sharp
                      ? (turn.right ? Icons.turn_sharp_right : Icons.turn_sharp_left)
                      : (turn.right ? Icons.turn_right : Icons.turn_left),
                  size: 30,
                  color: Colors.lightBlueAccent),
              Text(fix.toTurnM! < 30 ? 'Ahora' : _m(fix.toTurnM!),
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.bold, color: Colors.lightBlueAccent)),
            ]),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(n == null ? 'Fin del recorrido' : stops[n].name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: title.copyWith(decoration: sup ? TextDecoration.lineThrough : null)),
            if (n != null)
              Text(
                  n + 1 < stops.length ? 'Después: ${stops[n + 1].name}' : 'Cabecera final',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: small.copyWith(color: Colors.white70)),
          ]),
        ),
        if (n != null) ...[
          const SizedBox(width: 10),
          Text(_m(fix.toNextM!), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        ],
      ]));
      if (sup) {
        lines.add(Text('Parada suprimida: no hay que parar.', style: small.copyWith(color: Colors.orangeAccent)));
      }
      // Notas por delante en el recorrido (en los próximos 200 m y a menos
      // de 40 m de la calle por la que va), no las ya pasadas ni las de otra calle.
      for (final note in app.store.notes.where((x) => x.line == app.lineKey)) {
        final ahead = path
            .candidates(note.lat, note.lon, 40)
            .any((c) => c.$1 >= fix.alongM - 10 && c.$1 <= fix.alongM + 200);
        if (ahead) {
          lines.add(Text('Nota: ${note.text}',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: small.copyWith(color: Colors.amber)));
          break;
        }
      }
    } else {
      lines.add(const Text('Esperando señal GPS…', style: small));
    }
    return Card(
      margin: EdgeInsets.zero,
      color: Colors.black.withValues(alpha: 0.85),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: lines),
      ),
    );
  }
}

/// Dónde está el autobús cuando no hay guía.
class _BlueDot extends StatelessWidget {
  const _BlueDot();
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(color: Colors.blueAccent.withValues(alpha: 0.25), shape: BoxShape.circle),
        alignment: Alignment.center,
        child: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: Colors.blueAccent,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: const [BoxShadow(blurRadius: 4)],
          ),
        ),
      );
}

/// Nombre de una variante: el rótulo del CRTM y, si empieza y acaba en sitios
/// distintos, de dónde a dónde va.
String patternLabel(LineData line, PatternData p) {
  final a = line.stopById[p.stops.first]?.name ?? '';
  final b = line.stopById[p.stops.last]?.name ?? '';
  final name = p.name.replaceFirst(RegExp('^${RegExp.escape(line.shortName)}\\s+', caseSensitive: false), '');
  final route = a == b ? 'circular' : '$a → $b';
  return '${name.isEmpty ? route : '$name · $route'} (${p.stops.length} paradas)';
}

String _m(double m) => m < 1000 ? '${(m / 10).round() * 10} m' : '${(m / 1000).toStringAsFixed(1)} km';

void showNoteDialog(BuildContext context, Note n) {
  showDialog(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(n.kind == 'no_cabe' ? 'No cabe el autobús' : 'Nota'),
      content: Text('${n.text}\n\n${fmtDate(n.createdAt)}'),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cerrar'))],
    ),
  );
}

/// Horas de paso de hoy por la parada en la posición [idx] del patrón.
List<int> passTimesAt(AppState app, PatternData p, int idx, DateTime day) => [
      for (final t in app.tripsOn(day))
        if (t.pattern == p.id && idx < t.times.length) t.times[idx]
    ];
