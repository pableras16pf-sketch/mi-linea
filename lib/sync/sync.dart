import '../store/store.dart';
import 'avisos_server.dart';

class SyncResult {
  int sent = 0;
  int received = 0;

  /// Avisos nuevos de compañeros (para avisar al conductor).
  int newFromOthers = 0;

  /// Primer problema al mandar (los demás cambios sí se intentan).
  String? sendError;
}

/// Sincroniza los avisos compartidos con el servidor:
/// 1. Manda lo cambiado aquí (nuevos, editados, estado, borrados).
/// 2. Trae lo cambiado por los compañeros desde la última vez.
/// Lo que no se pudo mandar sigue marcado y se reintenta la próxima vez.
Future<SyncResult> syncReports(AppStore store, AvisosServer server) async {
  final code = store.groupCode;
  final res = SyncResult();
  if (code == null) return res;

  // 1. Mandar
  for (final e in [...store.errors.where((e) => e.shared && (e.dirty || e.deleted))]) {
    // Si el conductor lo cambia mientras se envía, sigue pendiente: no se da
    // por enviado ni se pisa luego con lo que hay en el servidor.
    final before = e.sendFingerprint;
    try {
      if (e.deleted) {
        if (e.mine) await server.delete(code, e.id, e.token!);
        store.errors.remove(e);
      } else if (e.mine) {
        await server.send(code, e);
        if (e.sendFingerprint == before) e.dirty = false;
      } else {
        await server.setStatus(code, e.id, e.status);
        if (e.sendFingerprint == before) e.dirty = false;
      }
      res.sent++;
    } on ServerException catch (err) {
      res.sendError ??= err.message;
      if (err.message.contains('ya no existe')) {
        store.errors.remove(e); // lo borró su autor
      }
    }
  }

  // 2. Traer (con 2 minutos de solape por si llegan cambios a la vez)
  final since = store.lastSync?.subtract(const Duration(minutes: 2));
  final rows = await server.fetch(code, since);
  final byId = {for (final e in store.errors) e.id: e};
  for (final r in rows) {
    final local = byId[r.id];
    if (r.deleted) {
      if (local != null) store.errors.remove(local);
      continue;
    }
    if (local != null) {
      if (local.dirty || local.deleted) continue; // lo de aquí aún no se ha mandado
      local
        ..kind = errorKinds.containsKey(r.kind) ? r.kind : 'otro'
        ..text = r.text
        ..status = errorStatuses.containsKey(r.status) ? r.status : 'pendiente'
        ..author = r.author
        ..stopName = r.stopName
        ..shared = true
        ..updatedAt = r.updatedAt;
      res.received++;
    } else {
      store.errors.add(ErrorReport(
        id: r.id,
        line: r.line,
        stopId: r.stopId,
        stopName: r.stopName,
        kind: errorKinds.containsKey(r.kind) ? r.kind : 'otro',
        text: r.text,
        status: errorStatuses.containsKey(r.status) ? r.status : 'pendiente',
        createdAt: r.createdAt,
        updatedAt: r.updatedAt,
        author: r.author,
        shared: true,
      ));
      res.received++;
      res.newFromOthers++;
    }
    if (store.lastSync == null || r.updatedAt.isAfter(store.lastSync!)) store.lastSync = r.updatedAt;
  }
  store.lastSync ??= DateTime.now().subtract(const Duration(days: 1));
  store.errors.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return res;
}
