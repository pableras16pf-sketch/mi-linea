import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:linea_conductor/store/store.dart';
import 'package:linea_conductor/sync/avisos_server.dart';
import 'package:linea_conductor/sync/sync.dart';

/// Imitación en memoria de server/supabase.sql, con las mismas reglas.
class FakeSupabase {
  final groups = <String, String>{}; // código -> nombre
  final rows = <String, Map<String, dynamic>>{};
  var clock = DateTime.utc(2026, 12, 27, 8);
  var calls = 0;

  /// Se llama antes de atender cada función (para simular cambios a mitad).
  void Function(String fn)? before;

  http.Client client(String key) => MockClient((req) async {
        calls++;
        before?.call(req.url.path.split('/').last);
        if (req.headers['apikey'] != key) return http.Response('{"message":"Invalid API key"}', 401);
        final fn = req.url.path.split('/').last;
        final a = jsonDecode(req.body) as Map<String, dynamic>;
        String? err(String m) => throw _E(m);
        try {
          String group() {
            final c = (a['p_codigo'] as String).trim().toUpperCase();
            return groups.containsKey(c) ? c : err('Código de grupo no válido')!;
          }
          DateTime tick() => clock = clock.add(const Duration(seconds: 1));
          Object? out;
          switch (fn) {
            case 'crear_grupo':
              final c = 'ML-${groups.length.toString().padLeft(4, '0')}-AAAA-BBBB';
              groups[c] = a['p_nombre'];
              out = c;
            case 'grupo_nombre':
              out = groups[group()];
            case 'enviar_aviso':
              final g = group();
              final r = rows[a['p_id']];
              if (r != null && (r['g'] != g || r['token'] != a['p_token'])) {
                err('Sólo quien creó el aviso puede cambiarlo');
              }
              rows[a['p_id']] = {
                'g': g, 'token': a['p_token'], 'id': a['p_id'], 'linea': a['p_linea'],
                'parada': a['p_parada'], 'parada_nombre': a['p_parada_nombre'], 'tipo': a['p_tipo'],
                'texto': a['p_texto'], 'estado': a['p_estado'], 'autor': a['p_autor'],
                'creado': r?['creado'] ?? a['p_creado'], 'actualizado': tick().toIso8601String(),
                'borrado': false,
              };
              out = clock.toIso8601String();
            case 'cambiar_estado':
              final r = rows[a['p_id']];
              if (r == null || r['g'] != group() || r['borrado'] == true) err('El aviso ya no existe');
              r!['estado'] = a['p_estado'];
              r['actualizado'] = tick().toIso8601String();
              out = clock.toIso8601String();
            case 'borrar_aviso':
              final r = rows[a['p_id']];
              if (r == null || r['g'] != group() || r['token'] != a['p_token']) {
                err('Sólo quien creó el aviso puede borrarlo');
              }
              r!['borrado'] = true;
              r['texto'] = '';
              r['actualizado'] = tick().toIso8601String();
              out = clock.toIso8601String();
            case 'leer_avisos':
              final g = group();
              final since = a['p_desde'] == null ? null : DateTime.parse(a['p_desde']);
              out = [
                for (final r in rows.values)
                  if (r['g'] == g && (since == null || DateTime.parse(r['actualizado']).isAfter(since)))
                    {...r}
                      ..remove('g')
                      ..remove('token')
              ];
          }
          return http.Response.bytes(utf8.encode(jsonEncode(out)), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        } on _E catch (e) {
          return http.Response.bytes(utf8.encode(jsonEncode({'message': e.m})), 400);
        }
      });
}

class _E {
  final String m;
  _E(this.m);
}

/// Un móvil: su almacén y su conexión.
class Phone {
  final AppStore store;
  final AvisosServer server;
  Phone(this.store, this.server);
  Future<SyncResult> sync() => syncReports(store, server);
  ErrorReport add(String text, {String kind = 'parada'}) {
    final e = ErrorReport(
        id: newId(), line: 'PI2', kind: kind, text: text, createdAt: DateTime.now(),
        token: newToken(), shared: true, dirty: true, author: store.alias);
    store.errors.insert(0, e);
    return e;
  }
}

Future<void> twoPhones(AvisosServer Function() connect) async {
  final a = Phone(await AppStore.open(backend: MemoryBackend()), connect());
  final b = Phone(await AppStore.open(backend: MemoryBackend()), connect());
  final code = await a.server.createGroup('Conductores Pi2');
  expect(await b.server.groupName(code.toLowerCase()), 'Conductores Pi2');
  a.store
    ..groupCode = code
    ..alias = 'Ana';
  b.store
    ..groupCode = code
    ..alias = 'Beto';

  // A crea un aviso; B lo recibe.
  final e = a.add('La parada DIESEL está tras la rotonda');
  expect((await a.sync()).sent, 1);
  expect(e.dirty, isFalse);
  final rb = await b.sync();
  expect(rb.newFromOthers, 1);
  final eb = b.store.errors.single;
  expect(eb.text, 'La parada DIESEL está tras la rotonda');
  expect(eb.author, 'Ana');
  expect(eb.mine, isFalse);

  // B lo marca resuelto; A lo ve.
  eb
    ..status = 'resuelto'
    ..dirty = true;
  await b.sync();
  await a.sync();
  expect(a.store.errors.single.status, 'resuelto');
  expect((await a.sync()).newFromOthers, 0); // nada nuevo la segunda vez

  // A cambia el texto; B lo ve. B no puede cambiar el texto en el servidor.
  e
    ..text = 'Está 30 m después de la rotonda'
    ..dirty = true;
  await a.sync();
  await b.sync();
  expect(b.store.errors.single.text, 'Está 30 m después de la rotonda');
  final r = await b.server.send(code, ErrorReport(
          id: e.id, line: 'PI2', kind: 'otro', text: 'HACK', createdAt: DateTime.now(), token: newToken()))
      .then((_) => 'aceptado', onError: (err) => '$err');
  expect(r, contains('Sólo quien creó'));

  // A lo borra; desaparece también en B.
  e.deleted = true;
  await a.sync();
  expect(a.store.errors, isEmpty);
  await b.sync();
  expect(b.store.errors, isEmpty);

  // Un código falso no ve nada.
  final bad = await a.server.fetch('ML-FALSO', null).then((_) => 'ok', onError: (err) => '$err');
  expect(bad, contains('Código de grupo no válido'));

  // Sin conexión: el aviso queda pendiente y se manda después.
  final c = Phone(a.store, AvisosServer(const ServerConfig('http://127.0.0.1:1', 'x')));
  final p = c.add('Obras en Av. de la Paz');
  final off = await c.sync().then((_) => 'ok', onError: (err) => '$err');
  expect(off, contains('Sin conexión'));
  expect(p.dirty, isTrue);
  await a.sync();
  expect(p.dirty, isFalse);
  await b.sync();
  expect(b.store.errors.single.text, 'Obras en Av. de la Paz');
}

void main() {
  test('dos móviles comparten avisos (servidor imitado)', () async {
    final fake = FakeSupabase();
    await twoPhones(() => AvisosServer(const ServerConfig('https://x.supabase.co', 'k'), client: fake.client('k')));
  });

  test('una corrección hecha mientras se envía no se pierde', () async {
    final fake = FakeSupabase();
    AvisosServer connect() => AvisosServer(const ServerConfig('https://x.supabase.co', 'k'), client: fake.client('k'));
    final a = Phone(await AppStore.open(backend: MemoryBackend()), connect());
    final b = Phone(await AppStore.open(backend: MemoryBackend()), connect());
    final code = await a.server.createGroup('G');
    a.store.groupCode = code;
    b.store.groupCode = code;
    final e = a.add('Parada 50 m más adelante');
    // Mientras se manda, el conductor lo corrige.
    fake.before = (fn) {
      if (fn == 'enviar_aviso' && e.text.startsWith('Parada 50')) {
        e
          ..text = 'Parada 100 m más adelante, tras la rotonda'
          ..dirty = true;
      }
    };
    await a.sync();
    fake.before = null;
    expect(e.text, 'Parada 100 m más adelante, tras la rotonda');
    expect(e.dirty, isTrue); // sigue pendiente: lo enviado era lo viejo
    await a.sync();
    expect(e.dirty, isFalse);
    await b.sync();
    expect(b.store.errors.single.text, 'Parada 100 m más adelante, tras la rotonda');
  });

  test('los avisos exportados a fichero no entran como del grupo', () async {
    final st = await AppStore.open(backend: MemoryBackend());
    st.errors.add(ErrorReport(id: 'x1', line: 'PI2', kind: 'otro', text: 't', createdAt: DateTime(2026),
        token: newToken(), shared: true));
    final txt = st.exportNotes('PI2');
    final st2 = await AppStore.open(backend: MemoryBackend());
    st2.importNotes(txt);
    expect(st2.errors.single.shared, isFalse);
  });

  test('la clave pública mala se rechaza con un mensaje claro', () async {
    final fake = FakeSupabase();
    final s = AvisosServer(const ServerConfig('https://x.supabase.co', 'mala'), client: fake.client('buena'));
    expect(() => s.createGroup('x'), throwsA(predicate((e) => '$e'.contains('rechazó la clave'))));
  });

  test('sin servidor configurado no se intenta nada', () async {
    final s = AvisosServer(ServerConfig.fromJson({'url': '', 'clave': ''}));
    expect(s.config.enabled, isFalse);
    final st = await AppStore.open(backend: MemoryBackend())..groupCode = 'ML-1';
    expect(() => syncReports(st, s), throwsA(isA<ServerException>()));
  });

  test('la clave secreta no viaja al exportar notas y se guarda en el móvil', () async {
    final backend = MemoryBackend();
    final st = await AppStore.open(backend: backend);
    st
      ..groupCode = 'ML-1'
      ..groupName = 'G'
      ..alias = 'Ana';
    st.errors.add(ErrorReport(id: 'x1', line: 'PI2', kind: 'otro', text: 't', createdAt: DateTime(2026),
        token: newToken(), shared: true));
    expect(st.exportNotes('PI2'), isNot(contains(st.errors.single.token!)));
    await st.save();
    final st2 = await AppStore.open(backend: backend);
    expect(st2.groupCode, 'ML-1');
    expect(st2.alias, 'Ana');
    expect(st2.errors.single.token, st.errors.single.token);
    expect(st2.errors.single.token!.length, 48);
  });

  // Prueba contra un servidor real (PostgreSQL con server/supabase.sql).
  // Sólo corre si se da SERVIDOR_PRUEBA_URL y SERVIDOR_PRUEBA_CLAVE.
  final url = Platform.environment['SERVIDOR_PRUEBA_URL'];
  final key = Platform.environment['SERVIDOR_PRUEBA_CLAVE'];
  test('dos móviles comparten avisos (servidor real)', () async {
    await twoPhones(() => AvisosServer(ServerConfig(url!, key!)));
  }, skip: url == null || key == null ? 'sin servidor de prueba' : false);
}
