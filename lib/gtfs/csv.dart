/// Lector CSV mínimo para ficheros GTFS (RFC 4180: comillas y comas dentro de campos).
List<String> parseCsvLine(String line) {
  final out = <String>[];
  final sb = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < line.length && line[i + 1] == '"') {
          sb.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        sb.write(c);
      }
    } else if (c == '"') {
      inQuotes = true;
    } else if (c == ',') {
      out.add(sb.toString());
      sb.clear();
    } else {
      sb.write(c);
    }
  }
  out.add(sb.toString());
  return out;
}

/// Recorre un fichero CSV con cabecera y llama a [onRow] con cada fila como mapa.
/// Sólo crea el mapa si [prefilter] (sobre la línea cruda) es nulo o devuelve true.
void forEachCsvRow(
  String content,
  void Function(Map<String, String> row) onRow, {
  bool Function(String rawLine)? prefilter,
  String? filterColumn,
  Set<String>? filterValues,
}) {
  var text = content;
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  List<String>? header;
  var filterIdx = -1;
  var start = 0;
  while (start < text.length) {
    var end = text.indexOf('\n', start);
    if (end < 0) end = text.length;
    var line = text.substring(start, end);
    start = end + 1;
    if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
    if (line.isEmpty) continue;
    if (header == null) {
      header = parseCsvLine(line).map((h) => h.trim()).toList();
      filterIdx = filterColumn == null ? -1 : header.indexOf(filterColumn);
      continue;
    }
    if (prefilter != null && !prefilter(line)) continue;
    final List<String> values;
    if (filterIdx >= 0 && filterValues != null) {
      // Camino rápido: sin comillas basta con partir por comas.
      values = line.contains('"') ? parseCsvLine(line) : line.split(',');
      if (filterIdx >= values.length ||
          !filterValues.contains(values[filterIdx].trim())) {
        continue;
      }
    } else {
      values = parseCsvLine(line);
    }
    final row = <String, String>{};
    for (var i = 0; i < header.length; i++) {
      row[header[i]] = i < values.length ? values[i].trim() : '';
    }
    onRow(row);
  }
}
