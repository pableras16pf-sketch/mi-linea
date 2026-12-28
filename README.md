# Mi Línea — app para conductores de línea (Getafe: urbanas e interurbanas)

App Android (y luego iPhone, con el mismo código) para el **conductor**, no para el viajero.
Funciona sin servidor y sin datos de empresa: los horarios y recorridos salen de los datos
abiertos del CRTM, y lo demás lo apunta el propio conductor en su móvil.

> **No usar mientras se conduce.** Está pensada para consultarla parado: en cabecera,
> en el relevo o en regulación.

## Recorrido, flechas y GPS

- El recorrido lleva **flechas** con el sentido de la marcha y las paradas son puntos pequeños
  (no tapan la línea al alejar el mapa).
- Si el trazado del CRTM no pasa por alguna parada, ese tramo se une en recta y se pinta
  **discontinuo**. Con los datos de 20261205 sólo le pasa a la variante Pi2 Carpetania–Los
  Gavilanes (el CRTM publica ese trazado incompleto).
- **Las flechas se adaptan al zoom**: misma separación en pantalla y más grandes al acercar.
- **Modo navegación** (botón GPS, abajo a la derecha): el mapa gira con el autobús y lo deja en la
  parte de abajo para ver más calle por delante; se mueve suave entre posiciones; el zoom cambia
  con la velocidad; lo recorrido queda en gris y las flechas sólo salen por delante; avisa de los
  giros ("En 150 m: gira a la derecha"), calculados del trazado (sin nombres de calle, que el CRTM
  no publica; en rotondas son aproximados). La pantalla no se apaga mientras está activo.
- **GPS**: un panel enseña la próxima parada,
  a cuántos metros va, la siguiente, si está suprimida y si hay una nota tuya cerca. Funciona en
  Android, iPhone y en la web (por https, pidiendo permiso de ubicación). Con la pantalla
  apagada no sigue.
- **Consejos de ayuda**: cada pantalla enseña un consejo hasta que pulsas "Entendido".
  Se pueden volver a ver desde ⓘ.

## Avisos de error

Botón ⚠ arriba (con un número rojo si hay pendientes) o "Avisar de un error" en la ficha de
cada parada. Cada aviso lleva tipo (parada, horario, recorrido, festivo, fallo de la app, otro),
texto y estado (pendiente, ya avisado, resuelto). Se guarda en el móvil, se puede cambiar o
borrar, y se comparte como texto (WhatsApp, correo…). Si la app falla, el fallo se apunta solo,
con los datos técnicos, y si se repite sólo suma una vez más. Los avisos de una línea (no los
automáticos) viajan también al exportar las notas.

**Compartidos con el grupo:** con el servidor configurado (ver
[`server/INSTALAR.md`](server/INSTALAR.md)), los conductores entran en un grupo con un código
(`ML-XXXX-XXXX-XXXX`) y los avisos que marquen como compartidos llegan a todos. La app
sincroniza al abrirse, al volver a ella, cada 3 minutos y al deslizar hacia abajo, y avisa de
los nuevos. Sólo el autor puede cambiar el texto o borrar su aviso; cualquiera del grupo puede
cambiar el estado. Sin conexión, lo cambiado se queda pendiente y se manda después.
No hay notificaciones con la app cerrada.

## Líneas

39 líneas (`tool/lines.json`). Se cambia de línea tocando el título, arriba. El selector las
agrupa por concesión del CRTM:

- **VCM-402 Madrid–Getafe–Alcorcón (20):** urbanas de Getafe 1, 2, 3A, 3B, 4, 5, 6, 7, PI1, PI2;
  interurbanas 441, 442, 443, 444, 446, 447, 448, 450, N801, N805.
- **VCM-403 Madrid–Parla–Yunclillos (17):** urbanas de Parla 1, 2, 3; interurbanas 432, 455,
  460, 461, 462, 463, 464, 466, 468, 469, 470, 471, N806, N807.
- **Otras que pasan por Getafe (2):** 428, 488.

Qué líneas forman cada concesión no viene en el GTFS del CRTM (todas figuran a nombre del
Consorcio). La relación sale de la Wikipedia (*Avanza Movilidad Integral*, edición del
26/11/2026); las páginas de Avanza no se pudieron leer. Si alguna línea sobra o falta, se
cambia en `tool/lines.json`.

Las urbanas de Parla tienen los mismos números que las de Getafe: por dentro se llaman
`PARLA-1`, `PARLA-2`, `PARLA-3` y en pantalla "1 · Parla". Las fiestas locales de Parla de 2027
no estaban publicadas: la app avisa y se marcan a mano.

Las urbanas se pueden actualizar desde la app (unos 9 MB). Las interurbanas no, porque el
fichero del CRTM pesa 74 MB: se actualizan regenerando los datos y publicando una versión nueva.

## Qué hace

| Pestaña | Qué tiene |
|---|---|
| **Recorrido** | Mapa con el trazado oficial y las paradas, o lista parada a parada (cabeceras en negrita). Los dos recorridos de la Pi2: *San Marcos–El Lomo–Carpetania* y *Carpetania–Los Gavilanes*. Al tocar una parada: próximos pasos de hoy, notas, y botón para marcarla **suprimida** (motivo y fecha de fin). Mantener pulsado el mapa → nota en ese punto. |
| **Horarios** | Salidas del día elegido, con la próxima resaltada. Al tocar una salida: horas en cada parada y "Añadir a mi turno". Festivos: ver "Festivos" más abajo. |
| **Mi turno** | Tus salidas y relevos del día, cuenta atrás hasta la próxima salida y **minutos de regulación** entre una vuelta y la siguiente (en naranja si quedan menos de 3). Lo apuntas tú, la app no lee datos de Avanza. |
| **Notas** | Notas por tipo (atasco, giro complicado, no cabe el autobús, aviso). **Pasar a un compañero**: genera un archivo `.json` para mandarlo por WhatsApp o correo; el compañero lo importa sin que se dupliquen las notas. |
| **Rutas GPX** | Importa una ruta grabada (por ejemplo, **exportada de Wikiloc**), **detecta a qué línea corresponde** y la compara con su recorrido oficial (ver abajo). |
| **ⓘ Datos** | Versión de los datos, fecha hasta la que valen los horarios, botón **Actualizar datos del CRTM**, "Powered by CRTM" y avisos legales. |

## Rutas de Wikiloc: cómo se usan

La app **no se conecta a Wikiloc** ni descarga nada de allí. El conductor exporta el GPX de su
propia ruta, o de una que un compañero le pase, y lo importa con el botón **Importar GPX**. La app:

1. Adivina la línea: compara la ruta con las 26 líneas y propone la que más coincide. El conductor puede cambiarla.
2. Dentro de esa línea, busca a cuál de sus recorridos (ida, vuelta, variantes) se parece más.
3. Te dice qué parte de la grabación va por el trazado oficial y qué parte del trazado cubre.
4. Marca en **naranja los tramos donde la grabación se separa** más de 35 m durante más de
   120 m. Puede ser un desvío por obras, un recorrido antiguo que ya cambió o un fallo del GPS.
5. Si la grabación tiene horas, calcula **cuánto se tardó entre paradas comparado con el
   horario**. Sirve para ver dónde se pierde tiempo ("+4 min").
6. Si la ruta tiene más de 6 meses, avisa de que el recorrido puede haber cambiado.

Así las rutas antiguas siguen siendo útiles: no se usan como recorrido (manda siempre el
trazado oficial del CRTM), pero sirven de pista sobre desvíos, tiempos reales y tramos
problemáticos. De ahí se pueden sacar notas.

Sobre las condiciones de Wikiloc: no he podido leerlas enteras (la web bloquea la lectura
automática). Lo que sí aparece en resúmenes de búsqueda: uso sólo personal y doméstico, y
prohibición de descargas masivas y de redistribuir contenido. Por eso la app sólo admite
importar a mano, ruta a ruta, y conviene que cada conductor importe **sus propias rutas** o
las que un compañero le dé directamente. Nada de descargar en bloque rutas de otros usuarios.

## Festivos

El GTFS del CRTM (versión 20261205) sólo marca el 1 de enero, y sólo en 30 de las 117 líneas
urbanas; los demás festivos de 2027 no aparecen en ninguna línea. Por eso la app los aplica ella
misma (`lib/model/holidays.dart`):

- **Comunidad de Madrid 2027** (12 días, incluye los nacionales): 1 y 6 ene, 19, 25 y 26 mar,
  1 may, 16 ago, 12 oct, 1 nov, 6, 8 y 25 dic. Fuente: BOCM núm. 234 de 1/10/2026,
  Decreto 82/2026 (comprobado en el texto del BOCM).
- **Getafe, locales 2027**: 6 y 17 de mayo. Fuente: acuerdo del Pleno anunciado por el
  Ayuntamiento el 23/9/2026. Falta contrastarlo con la resolución de fiestas locales del BOCM.
- **Qué hace cada línea en festivo**: la Pi2 no circula (confirmado por conductores de la línea).
  Las urbanas de Getafe aplican también los dos festivos locales; las interurbanas sólo los de la
  Comunidad. Las demás líneas, por defecto, usan el horario de domingo, y la app avisa de que eso no está
  confirmado para esa línea. Se configura en `lineConfigFor`.
- **Festivos marcados a mano**: para otros municipios, años sin datos o cambios. Se pasan a los
  compañeros junto con las notas.
- **Cada año** hay que añadir los festivos nuevos: la Comunidad publica su decreto hacia
  septiembre u octubre, y los locales salen después en el BOCM.

## Datos

- Fuente: Portal de Datos Abiertos del CRTM (datos.crtm.es), conjuntos *GTFS Red de Autobuses
  Urbanos* y *GTFS Red de Autobuses Interurbanos*. Licencia: https://www.crtm.es/licencia-de-uso
  (permite uso comercial; obliga a poner "Powered by CRTM" con enlace y a mantener los datos
  actualizados; prohíbe dar a entender que el CRTM respalda la app). El CRTM avisa de que son
  "datos parciales".
- Los datos que van dentro de la app: `assets/lines/` (versión 20261205 de los dos GTFS,
  horarios hasta finales de 2027 o principios de 2028 según la línea). La Pi2 sólo tiene
  servicio de lunes a viernes.
- Mapas: teselas de OpenStreetMap. Su política limita el uso intensivo por apps. Para un
  grupo pequeño de conductores vale; si la app crece, hay que pasar a un proveedor de mapas
  propio o de pago.

### Regenerar los datos o añadir otra línea

Las líneas están en `tool/lines.json` (route_id del GTFS, urbano/interurbano y municipio
para los festivos locales). Para regenerar todo:

```bash
dart run tool/build_lines.dart                                  # descarga los dos GTFS (~83 MB)
dart run tool/build_lines.dart --urbanos u.zip --interurbanos i.zip   # con zips ya descargados
```

Genera `assets/lines/<LINEA>.json` y `assets/lines/index.json`, que se usa para el selector y para
detectar la línea de un GPX. Tarda unos segundos. Los trazados se simplifican a 3 m.

## Compilar

Requisitos: Flutter 3.50 (stable) y Android SDK.

```bash
flutter pub get
flutter test                 # 42 pruebas: GTFS, 26 líneas, detección de línea, calendario, festivos oficiales, GPX/desvíos, notas, datos dañados, arranque de la app
flutter build apk --release  # → build/app/outputs/flutter-apk/app-release.apk
```

El APK de release va firmado con la clave de depuración: vale para instalarlo a mano en el
móvil ("instalar apps desconocidas"). Para Google Play hace falta una clave propia
(`android/key.properties`) y una cuenta de desarrollador de Google Play (pago único).

## Probarla en el navegador (sin Android)

```bash
flutter build web --release --no-web-resources-cdn
```

Genera `build/web/`, que se puede servir en cualquier hosting estático.

**Versión web publicada:** https://pableras16pf-sketch.github.io/mi-linea/
La publica sola el flujo `.github/workflows/pages.yml` en cada push a `main`, tras pasar
`flutter analyze` y los tests. Para que funcione, en GitHub hay que activar una vez
*Settings → Pages → Build and deployment → Source: GitHub Actions*. Las notas, el turno y las rutas se guardan en el navegador de cada uno. Si la página
se abre dentro de un visor que bloquea conexiones externas, como la vista previa de Claude,
no carga el fondo del mapa (el recorrido y las paradas sí) y no funciona el botón de
actualizar datos.

## iPhone

El código es el mismo (Flutter). Hace falta:
1. Un Mac con Xcode, o un servicio de compilación en la nube (Codemagic, GitHub Actions con macOS).
2. Cuenta Apple Developer (cuota anual).
3. `flutter build ipa` → subir a TestFlight para probarla con compañeros → App Store.

No hay que tocar la lógica. Como mucho, iconos y textos de permisos.

## Estructura

```
lib/gtfs/      lectura del GTFS y descarga desde el CRTM (Dart puro)
lib/model/     modelo de línea: paradas, recorridos, calendario, expediciones
lib/geo/       distancias, lectura de GPX y comparación con el recorrido oficial
lib/store/     notas, supresiones, turno y rutas: un JSON en el móvil
lib/screens/   pantallas
tool/          script para generar los datos de una línea
assets/lines/  datos de línea ya preparados
```

## Pendiente (siguientes fases)

- Avisos compartidos en directo entre conductores (necesita servidor, moderación y caducidad).
- Selector de línea en la app (el código ya admite cualquier línea del GTFS).
- Mapa sin conexión (descargar teselas de la zona).
- Interurbanos: incidencias de la DGT (NAP, DATEX II) para A-4, M-40, M-45...
- Tiempo real: sólo si el CRTM lo publica como dato abierto (hoy no aparece en su portal).
