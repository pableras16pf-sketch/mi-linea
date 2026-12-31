import 'dart:js_interop';

@JS('matchMedia')
external _Query _matchMedia(String query);

extension type _Query._(JSObject _) implements JSObject {
  external bool get matches;
}

/// Se ve dentro del navegador, con sus barras (no abierta desde un icono de
/// la pantalla de inicio).
bool get inBrowserTab =>
    !_matchMedia('(display-mode: standalone)').matches && !_matchMedia('(display-mode: fullscreen)').matches;
