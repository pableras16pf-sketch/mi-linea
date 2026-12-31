import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linea_conductor/app_state.dart';
import 'package:linea_conductor/main.dart';
import 'package:linea_conductor/screens/info_screen.dart';
import 'package:linea_conductor/model/line.dart';
import 'package:linea_conductor/store/store.dart';

void main() {
  testWidgets('la app arranca con la Pi2 y navega por las pestañas', (tester) async {
    final line = LineData.fromJson(jsonDecode(File('assets/lines/PI2.json').readAsStringSync()));
    final store = await tester.runAsync(() => AppStore.open(backend: MemoryBackend()));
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

  test('un día marcado festivo no tiene servicio', () async {
    final line = LineData.fromJson(jsonDecode(File('assets/lines/PI2.json').readAsStringSync()));
    final state = AppState(line, await AppStore.open(backend: MemoryBackend()));
    final monday = DateTime(2027, 1, 4);
    expect(state.tripsOn(monday), isNotEmpty);
    await state.setHoliday(monday, true);
    expect(state.isHoliday(monday), isTrue);
    expect(state.tripsOn(monday), isEmpty);
    expect(line.tripsOn(monday), isNotEmpty); // el horario sigue disponible si se pide
  });

  testWidgets('avisa arriba si los datos guardados estaban dañados', (tester) async {
    final line = LineData.fromJson(jsonDecode(File('assets/lines/PI2.json').readAsStringSync()));
    final backend = MemoryBackend()..data = 'no es json';
    final store = await tester.runAsync(() => AppStore.open(backend: backend));
    await tester.pumpWidget(AppScope(state: AppState(line, store!), child: const LineaApp()));
    await tester.pump();
    expect(find.textContaining('No se pudieron leer tus datos guardados'), findsOneWidget);
    await tester.tap(find.text('Entendido'));
    await tester.pump();
    expect(find.textContaining('No se pudieron leer tus datos guardados'), findsNothing);
  });

  testWidgets('el calendario sale en español y la semana empieza en lunes', (tester) async {
    final line = LineData.fromJson(jsonDecode(File('assets/lines/PI2.json').readAsStringSync()));
    final store = await tester.runAsync(() => AppStore.open(backend: MemoryBackend()));
    await tester.pumpWidget(AppScope(state: AppState(line, store!), child: const LineaApp()));
    await tester.pump();
    await tester.tap(find.text('Horarios'));
    await tester.pump();
    await tester.tap(find.text('Cambiar').first);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Elige el día'), findsOneWidget);
    expect(find.text('Cancelar'), findsOneWidget);
    expect(find.text('Select date'), findsNothing);
    final l = tester.getTopLeft(find.text('L').first).dx, d = tester.getTopLeft(find.text('D').first).dx;
    expect(l, lessThan(d));
  });

  test('la versión que se enseña es la de la app', () {
    expect(File('pubspec.yaml').readAsStringSync(), contains('\nversion: $appVersion+'));
  });

  testWidgets('añadir una salida lo confirma y Mi turno se abre en ese día', (tester) async {
    final line = LineData.fromJson(jsonDecode(File('assets/lines/PI2.json').readAsStringSync()));
    final store = await tester.runAsync(() => AppStore.open(backend: MemoryBackend()));
    final state = AppState(line, store!);
    await tester.pumpWidget(AppScope(state: state, child: const LineaApp()));
    await tester.tap(find.text('Horarios'));
    await tester.pumpAndSettle();
    if (find.text('Ir al próximo día con servicio').evaluate().isNotEmpty) {
      await tester.tap(find.text('Ir al próximo día con servicio'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.textContaining('Llega ').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Añadir a mi turno'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Añadida al turno del ${fmtDate(state.shiftDay!)}'), findsOneWidget);
    await tester.tap(find.text('Mi turno'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Turno del ${weekdayNames[state.shiftDay!.weekday - 1]} ${fmtDate(state.shiftDay!)}'),
        findsOneWidget);
  });
}
