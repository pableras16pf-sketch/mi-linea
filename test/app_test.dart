import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linea_conductor/app_state.dart';
import 'package:linea_conductor/main.dart';
import 'package:linea_conductor/model/line.dart';
import 'package:linea_conductor/store/store.dart';

void main() {
  testWidgets('la app arranca con la Pi2 y navega por las pestañas', (tester) async {
    final line = LineData.fromJson(jsonDecode(File('assets/lines/PI2.json').readAsStringSync()));
    final dir = Directory.systemTemp.createTempSync('app');
    final store = await tester.runAsync(() => AppStore.open(dir: dir));
    final state = AppState(line, store!);
    await tester.pumpWidget(AppScope(state: state, child: const LineaApp()));
    await tester.pump();
    expect(find.text('Línea PI2'), findsOneWidget);

    // Lista de paradas
    await tester.tap(find.byTooltip('Ver lista'));
    await tester.pump();
    expect(find.textContaining('FERROCARRIL-EST.GETAFE CENTRO'), findsWidgets);

    for (final tab in ['Horarios', 'Mi turno', 'Notas', 'Rutas GPX']) {
      await tester.tap(find.text(tab));
      await tester.pump();
    }
    expect(find.text('Importar GPX'), findsOneWidget);
  });
}
