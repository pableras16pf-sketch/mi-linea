import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linea_conductor/app_state.dart';
import 'package:linea_conductor/model/line.dart';
import 'package:linea_conductor/store/store.dart';

void main() {
  test('los avisos se guardan, se cambian y se vuelven a leer', () async {
    final backend = MemoryBackend();
    final s = await AppStore.open(backend: backend);
    final e = ErrorReport(
        id: 'a1', line: 'PI2', stopId: '9_123', kind: 'parada', text: 'Está tras la rotonda',
        createdAt: DateTime(2026, 12, 27, 8));
    s.errors.add(e);
    await s.save();

    final s2 = await AppStore.open(backend: backend);
    expect(s2.errors.single.text, 'Está tras la rotonda');
    expect(s2.errors.single.status, 'pendiente');

    s2.errors.single
      ..status = 'resuelto'
      ..text = 'Ya la han movido'
      ..updatedAt = DateTime(2026, 12, 28);
    await s2.save();
    final s3 = await AppStore.open(backend: backend);
    expect(s3.errors.single.status, 'resuelto');
    expect(s3.errors.single.text, 'Ya la han movido');
    expect(s3.errors.single.updatedAt, DateTime(2026, 12, 28));
    expect(s3.errors.single.stopId, '9_123');
  });

  test('datos antiguos sin avisos y valores raros no rompen la carga', () async {
    final b = MemoryBackend()..data = jsonEncode({'notes': []});
    expect((await AppStore.open(backend: b)).errors, isEmpty);
    final r = ErrorReport.fromJson({'id': 'x', 'kind': 'inventado', 'status': '??', 'createdAt': '2026-01-01T00:00:00'});
    expect(r.kind, 'otro');
    expect(r.status, 'pendiente');
  });

  test('se pasan a un compañero con las notas (sin los fallos de la app)', () async {
    final a = await AppStore.open(backend: MemoryBackend());
    a.errors.addAll([
      ErrorReport(id: '1', line: 'PI2', kind: 'horario', text: 'La de 7:10 sale 7:15', createdAt: DateTime(2026)),
      ErrorReport(id: '2', line: 'PI2', kind: 'app', text: 'Null check', createdAt: DateTime(2026), auto: true),
      ErrorReport(id: '3', line: '446', kind: 'otro', text: 'otra línea', createdAt: DateTime(2026)),
    ]);
    final b = await AppStore.open(backend: MemoryBackend());
    b.importNotes(a.exportNotes('PI2'));
    expect(b.errors.map((e) => e.id), ['1']);
    b.importNotes(a.exportNotes('PI2')); // sin duplicar
    expect(b.errors.length, 1);
    final txt = errorsAsText(a.errors, (_) => '');
    expect(txt, contains('Horario que no cuadra'));
    expect(txt, contains('La de 7:10 sale 7:15'));
  });

  test('los fallos de la app se apuntan solos y se agrupan', () async {
    final backend = MemoryBackend();
    final store = await AppStore.open(backend: backend);
    final line = LineData.fromJson(jsonDecode(File('assets/lines/PI2.json').readAsStringSync()));
    final app = AppState(line, store);
    app.logAppError(StateError('algo falló'), StackTrace.current);
    app.logAppError(StateError('algo falló'), StackTrace.current);
    app.logAppError(ArgumentError('otro'), null);
    expect(app.store.errors.length, 2);
    final first = app.store.errors.firstWhere((e) => e.text.contains('algo falló'));
    expect(first.count, 2);
    expect(first.auto, isTrue);
    expect(first.kind, 'app');
    expect(first.detail, isNotEmpty);
    expect(app.pendingErrors, 2);
    first.status = 'resuelto';
    expect(app.pendingErrors, 1);
    // Si vuelve a pasar tras resolverlo, es un aviso nuevo.
    app.logAppError(StateError('algo falló'), null);
    expect(app.store.errors.length, 3);
    await Future.delayed(const Duration(milliseconds: 10));
    // Se guardan solos.
    expect((await AppStore.open(backend: backend)).errors.length, 3);
  });
}
