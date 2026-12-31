/// Tramos que el CRTM publica como una recta que cruza edificios, cambiados
/// por el camino real por las calles.
///
/// Sólo se añaden aquí tramos comprobados por un conductor de la línea. La
/// geometría es de © colaboradores de OpenStreetMap (ODbL).
class ShapeFix {
  /// Extremos de la recta del CRTM (latitud, longitud).
  final List<double> from, to;

  /// Puntos que van entre los dos.
  final List<List<double>> via;
  const ShapeFix(this.from, this.to, this.via);
}

const shapeFixes = [
  // Pi2, Edison-Franklin → Pº John Lennon-Est. Getafe Industrial: calle
  // Edison, calle Diesel, rotonda y paseo de John Lennon. Comprobado con el
  // vídeo de un conductor en servicio el 31/12/2026.
  ShapeFix([40.302076751645, -3.69637588972873], [40.3051598030119, -3.70956891528284], [
    [40.302103, -3.696565],
    [40.302522, -3.699647],
    [40.302551, -3.699871],
    [40.30282, -3.701904],
    [40.302844, -3.7023],
    [40.302881, -3.702557],
    [40.30295, -3.702529],
    [40.303019, -3.702464],
    [40.303813, -3.7021],
    [40.303856, -3.702078],
    [40.303947, -3.701993],
    [40.30399, -3.701902],
    [40.304026, -3.701744],
    [40.304036, -3.701671],
    [40.304058, -3.701603],
    [40.304092, -3.701543],
    [40.304134, -3.701494],
    [40.304191, -3.701456],
    [40.304253, -3.701438],
    [40.304316, -3.70144],
    [40.304377, -3.701463],
    [40.304433, -3.701508],
    [40.304475, -3.701563],
    [40.304506, -3.70163],
    [40.304524, -3.701705],
    [40.304528, -3.701783],
    [40.304518, -3.70186],
    [40.304481, -3.70196],
    [40.304458, -3.70211],
    [40.304449, -3.702276],
    [40.30446, -3.702462],
    [40.304466, -3.702546],
    [40.304616, -3.70365],
    [40.304908, -3.70579],
    [40.305038, -3.707015],
    [40.305053, -3.707334],
    [40.305058, -3.707677],
    [40.305026, -3.708432],
    [40.305007, -3.708913],
    [40.305016, -3.709142],
    [40.305035, -3.709252],
    [40.305053, -3.709317],
    [40.305069, -3.709407],
    [40.305116, -3.709471],
    [40.305141, -3.709534],
  ]),
];

/// Aplica [shapeFixes] a un trazado. Si el CRTM corrige el suyo, la recta ya
/// no estará y no se cambia nada.
void fixShape(List<List<double>> shape) {
  bool same(List<double> a, List<double> b) => (a[0] - b[0]).abs() < 1e-6 && (a[1] - b[1]).abs() < 1e-6;
  for (final f in shapeFixes) {
    for (var i = shape.length - 2; i >= 0; i--) {
      if (same(shape[i], f.from) && same(shape[i + 1], f.to)) {
        shape.insertAll(i + 1, [for (final p in f.via) [...p]]);
      }
    }
  }
}
