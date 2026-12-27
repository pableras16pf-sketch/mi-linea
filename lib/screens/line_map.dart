import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Mapa base con teselas de OpenStreetMap y su atribución obligatoria.
class BaseMap extends StatelessWidget {
  final List<LatLng> fitPoints;
  final List<Widget> layers;
  final void Function(LatLng)? onLongPress;
  const BaseMap({super.key, required this.fitPoints, required this.layers, this.onLongPress});

  @override
  Widget build(BuildContext context) {
    return FlutterMap(
      options: MapOptions(
        initialCameraFit: fitPoints.length >= 2
            ? CameraFit.bounds(
                bounds: LatLngBounds.fromPoints(fitPoints),
                padding: const EdgeInsets.all(32))
            : null,
        initialCenter: fitPoints.isNotEmpty ? fitPoints.first : const LatLng(40.305, -3.73),
        initialZoom: 14,
        onLongPress: onLongPress == null ? null : (_, p) => onLongPress!(p),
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
