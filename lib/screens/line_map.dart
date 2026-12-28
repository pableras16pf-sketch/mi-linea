import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../geo/route_path.dart';

/// Mapa base con teselas de OpenStreetMap y su atribución obligatoria.
class BaseMap extends StatelessWidget {
  final List<LatLng> fitPoints;
  final List<Widget> layers;
  final void Function(LatLng)? onLongPress;

  /// Dentro de una página que se desplaza: el mapa se mueve y se amplía con
  /// dos dedos, y con un dedo se desplaza la página.
  final bool insideScroll;
  final MapController? controller;

  /// Se llama cuando el conductor mueve el mapa con el dedo.
  final VoidCallback? onUserMove;
  const BaseMap(
      {super.key,
      required this.fitPoints,
      required this.layers,
      this.onLongPress,
      this.insideScroll = false,
      this.controller,
      this.onUserMove});

  @override
  Widget build(BuildContext context) {
    return FlutterMap(
      mapController: controller,
      options: MapOptions(
        onPositionChanged: onUserMove == null
            ? null
            : (_, hasGesture) {
                if (hasGesture) onUserMove!();
              },
        initialCameraFit: fitPoints.length >= 2
            ? CameraFit.bounds(
                bounds: LatLngBounds.fromPoints(fitPoints),
                padding: const EdgeInsets.all(32))
            : null,
        initialCenter: fitPoints.isNotEmpty ? fitPoints.first : const LatLng(40.305, -3.73),
        initialZoom: 14,
        onLongPress: onLongPress == null ? null : (_, p) => onLongPress!(p),
        interactionOptions: insideScroll
            ? const InteractionOptions(
                flags: InteractiveFlag.pinchZoom |
                    InteractiveFlag.pinchMove |
                    InteractiveFlag.doubleTapZoom)
            : const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'es.conductores.linea_conductor',
        ),
        ...layers,
        SimpleAttributionLayer.singleLink(
          text: '© OpenStreetMap',
          onTap: () => launchUrl(Uri.parse('https://www.openstreetmap.org/copyright')),
        ),
      ],
    );
  }
}

/// Capas para pintar un recorrido: tramos oficiales en continuo, tramos sin
/// trazado oficial en discontinuo y flechas con el sentido de la marcha.
List<Widget> routeLayers(RoutePath path, Color color, {double width = 5, bool arrows = true}) => [
      PolylineLayer(polylines: [
        for (final pc in path.pieces)
          Polyline(
            points: [for (final p in pc.points) LatLng(p[0], p[1])],
            strokeWidth: width,
            color: color,
            pattern: pc.official
                ? const StrokePattern.solid()
                : StrokePattern.dashed(segments: [width * 3, width * 2]),
          ),
      ]),
      if (arrows) RouteArrowsLayer(path: path, color: color),
    ];

/// Punto de parada pequeño (no tapa el recorrido al alejar el mapa).
Widget stopDot({required Color color, bool suppressed = false, bool head = false}) => Container(
      decoration: BoxDecoration(
        color: suppressed ? Colors.red : Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: suppressed ? Colors.white : color, width: head ? 4 : 3),
        boxShadow: const [BoxShadow(blurRadius: 2, color: Colors.black54)],
      ),
      child: suppressed ? const Icon(Icons.close, size: 10, color: Colors.white) : null,
    );

/// Flechas de sentido que se adaptan al zoom: siempre a la misma distancia en
/// pantalla (unos 110 px) y más grandes al acercar. Con [fromM]/[toM] sólo se
/// pintan en ese tramo (en navegación, el que queda por delante).
class RouteArrowsLayer extends StatelessWidget {
  final RoutePath path;
  final Color color;
  final double fromM, toM;
  const RouteArrowsLayer(
      {super.key, required this.path, required this.color, this.fromM = 0, this.toM = double.infinity});

  @override
  Widget build(BuildContext context) {
    final cam = MapCamera.of(context);
    final lat = cam.center.latitude;
    final mpp = 156543.03 * math.cos(lat * math.pi / 180) / math.pow(2, cam.zoom); // metros por píxel
    final step = math.max(40.0, 110 * mpp);
    final size = (12 + (cam.zoom - 13) * 4).clamp(12.0, 34.0);
    final b = cam.visibleBounds;
    final arrows = path.arrows(everyM: step, fromM: fromM, toM: toM).where((a) {
      final (la, lo, _) = a;
      return la >= b.south && la <= b.north && lo >= b.west && lo <= b.east;
    }).take(150);
    return MarkerLayer(markers: [
      for (final (la, lo, rad) in arrows)
        Marker(
          point: LatLng(la, lo),
          width: size + 4,
          height: size + 4,
          child: IgnorePointer(
            child: Transform.rotate(
              angle: rad,
              child: Icon(Icons.navigation,
                  size: size, color: Colors.white, shadows: [Shadow(color: color, blurRadius: 4)]),
            ),
          ),
        ),
    ]);
  }
}
