import 'dart:convert';

import 'package:http/http.dart' as http;

import '../store/store.dart';

/// Dónde está el servidor. Se lee de assets/config/servidor.json o, para
/// pruebas, de --dart-define=SERVIDOR_URL=... --dart-define=SERVIDOR_CLAVE=...
class ServerConfig {
  final String url, key;
  const ServerConfig(this.url, this.key);
  bool get enabled => url.isNotEmpty && key.isNotEmpty;

  static ServerConfig fromJson(Map<String, dynamic> j) {
    const u = String.fromEnvironment('SERVIDOR_URL');
    const k = String.fromEnvironment('SERVIDOR_CLAVE');
    if (u.isNotEmpty && k.isNotEmpty) return const ServerConfig(u, k);
    return ServerConfig(((j['url'] ?? '') as String).replaceAll(RegExp(r'/+$'), ''), (j['clave'] ?? '') as String);
  }
}

class ServerException implements Exception {
  final String message;
  ServerException(this.message);
  @override
  String toString() => message;
}

/// Aviso tal como llega del servidor.
class RemoteReport {
  final String id, line, kind, text, status, author;
  final String? stopId, stopName;
  final DateTime createdAt, updatedAt;
  final bool deleted;
  RemoteReport.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        line = j['linea'] ?? '',
        stopId = j['parada'],
        stopName = j['parada_nombre'],
        kind = j['tipo'] ?? 'otro',
        text = j['texto'] ?? '',
        status = j['estado'] ?? 'pendiente',
        author = j['autor'] ?? '',
        createdAt = DateTime.parse(j['creado']).toLocal(),
        updatedAt = DateTime.parse(j['actualizado']).toLocal(),
        deleted = j['borrado'] == true;
}

/// Habla con las funciones de server/supabase.sql.
class AvisosServer {
  final ServerConfig config;
  final http.Client client;
  AvisosServer(this.config, {http.Client? client}) : client = client ?? http.Client();

  Future<dynamic> _rpc(String fn, Map<String, dynamic> args) async {
    if (!config.enabled) throw ServerException('El servidor de avisos aún no está configurado');
    http.Response r;
    try {
      r = await client
          .post(Uri.parse('${config.url}/rest/v1/rpc/$fn'),
              headers: {
                'apikey': config.key,
                // Las claves "anon" antiguas son JWT (empiezan por eyJ) y van
                // también aquí; las nuevas "publishable" (sb_publishable_...)
                // sólo en apikey.
                if (config.key.startsWith('eyJ')) 'Authorization': 'Bearer ${config.key}',
                'Content-Type': 'application/json',
              },
              body: jsonEncode(args))
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      throw ServerException('Sin conexión con el servidor de avisos');
    }
    final body = r.body.isEmpty ? null : jsonDecode(utf8.decode(r.bodyBytes));
    if (r.statusCode >= 200 && r.statusCode < 300) return body;
    final msg = body is Map ? (body['message'] ?? '') : '';
    if (r.statusCode == 401) throw ServerException('El servidor rechazó la clave de la app');
    if (r.statusCode == 404 && msg.toString().isEmpty) {
      throw ServerException('El servidor no tiene instaladas las funciones de avisos');
    }
    if (r.statusCode >= 500 || r.statusCode == 503) {
      throw ServerException('El servidor de avisos no responde (puede estar en pausa)');
    }
    throw ServerException(msg.toString().isEmpty ? 'Error del servidor (${r.statusCode})' : msg.toString());
  }

  Future<String> createGroup(String name) async => (await _rpc('crear_grupo', {'p_nombre': name})) as String;

  Future<String> groupName(String code) async =>
      (await _rpc('grupo_nombre', {'p_codigo': code})) as String;

  Future<void> send(String code, ErrorReport e) => _rpc('enviar_aviso', {
        'p_codigo': code,
        'p_id': e.id,
        'p_token': e.token,
        'p_linea': e.line,
        'p_parada': e.stopId,
        'p_parada_nombre': e.stopName,
        'p_tipo': e.kind,
        'p_texto': e.text,
        'p_estado': e.status,
        'p_autor': e.author,
        'p_creado': e.createdAt.toUtc().toIso8601String(),
      });

  Future<void> setStatus(String code, String id, String status) =>
      _rpc('cambiar_estado', {'p_codigo': code, 'p_id': id, 'p_estado': status});

  Future<void> delete(String code, String id, String token) =>
      _rpc('borrar_aviso', {'p_codigo': code, 'p_id': id, 'p_token': token});

  Future<List<RemoteReport>> fetch(String code, DateTime? since) async {
    final rows = await _rpc('leer_avisos', {
      'p_codigo': code,
      'p_desde': since?.toUtc().toIso8601String(),
    }) as List;
    return [for (final r in rows) RemoteReport.fromJson(r as Map<String, dynamic>)];
  }
}
