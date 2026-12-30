import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../store/store.dart';
import '../sync/avisos_server.dart';
import 'help_tip.dart';

/// Lista de avisos de error guardados en el móvil.
class ErrorsScreen extends StatefulWidget {
  const ErrorsScreen({super.key});
  @override
  State<ErrorsScreen> createState() => _ErrorsScreenState();
}

class _ErrorsScreenState extends State<ErrorsScreen> {
  String _filter = 'abiertos'; // abiertos | todos | resuelto

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(syncAndTell(context));
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final all = app.store.errors;
    final list = [
      for (final e in all)
        if (!e.deleted &&
            (_filter == 'todos' ||
            (_filter == 'abiertos' && e.status != 'resuelto') ||
            (_filter == 'resuelto' && e.status == 'resuelto')))
          e
    ];
    String stopName(String? id) {
      if (id == null) return '';
      final own = app.line.stopById[id]?.name;
      if (own != null) return own;
      for (final e in all) {
        if (e.stopId == id && e.stopName != null) return e.stopName!;
      }
      return 'parada $id';
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Avisos de error'),
        actions: [
          IconButton(
            tooltip: 'Compartir los que se ven',
            icon: const Icon(Icons.share),
            onPressed: list.isEmpty
                ? null
                : () => _share(context, errorsAsText(list, stopName)),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: const Text('Nuevo aviso'),
        onPressed: () => editErrorDialog(context),
      ),
      body: RefreshIndicator(
        onRefresh: () => syncAndTell(context),
        child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 96),
            children: [
        const HelpTip('errores'),
        const _GroupCard(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Wrap(spacing: 8, children: [
            for (final (k, label) in const [
              ('abiertos', 'Sin resolver'),
              ('resuelto', 'Resueltos'),
              ('todos', 'Todos'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _filter == k,
                onSelected: (_) => setState(() => _filter = k),
              ),
          ]),
        ),
        if (list.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('No hay avisos aquí. Pulsa "Nuevo aviso" si algo no cuadra: '
                'una parada mal puesta, un horario que no es, un recorrido que ha cambiado…'),
          ),
        for (final e in list)
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: ListTile(
              leading: Icon(
                e.auto ? Icons.bug_report : _kindIcon(e.kind),
                color: switch (e.status) {
                  'resuelto' => Colors.green,
                  'avisado' => Colors.lightBlueAccent,
                  _ => Colors.orangeAccent,
                },
              ),
              title: Text(e.text.isEmpty ? errorKinds[e.kind]! : e.text,
                  maxLines: 3, overflow: TextOverflow.ellipsis),
              subtitle: Text([
                errorStatuses[e.status],
                'Línea ${e.line}',
                if (e.stopId != null) stopName(e.stopId),
                fmtDate(e.createdAt),
                if (e.updatedAt.difference(e.createdAt).inMinutes.abs() >= 2) 'cambiado ${fmtDate(e.updatedAt)}',
                if (e.auto) 'apuntado por la app${e.count > 1 ? ' · ${e.count} veces' : ''}',
                if (!e.mine && e.shared) 'de ${e.author.isEmpty ? 'un compañero' : e.author}',
                if (e.mine && e.shared) e.dirty ? 'pendiente de enviar' : 'compartido',
                if (!e.shared && app.inGroup) 'sólo en tu móvil',
              ].join(' · ')),
              trailing: e.shared ? Icon(e.mine ? Icons.cloud_done_outlined : Icons.group, size: 18) : null,
              onTap: () => editErrorDialog(context, existing: e),
            ),
          ),
      ]),
      ),
    );
  }

  Future<void> _share(BuildContext context, String text) async {
    try {
      await SharePlus.instance.share(ShareParams(text: text, subject: 'Avisos de error'));
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Copiado: pégalo donde quieras enviarlo')));
      }
    }
  }
}

IconData _kindIcon(String k) => switch (k) {
      'parada' => Icons.place,
      'horario' => Icons.schedule,
      'recorrido' => Icons.alt_route,
      'festivo' => Icons.event_busy,
      'app' => Icons.bug_report,
      _ => Icons.report_problem_outlined,
    };

/// Crear o cambiar un aviso. Con [existing] se edita; si no, se crea uno nuevo
/// (opcionalmente ligado a una parada).
Future<void> editErrorDialog(BuildContext context, {ErrorReport? existing, String? stopId}) async {
  final app = AppScope.of(context);
  var kind = existing?.kind ?? (stopId != null ? 'parada' : 'otro');
  var status = existing?.status ?? 'pendiente';
  final mine = existing == null || existing.mine;
  var shared = existing?.shared ?? (app.inGroup && !(existing?.auto ?? false));
  final text = TextEditingController(text: existing?.text ?? '');
  final sid = existing?.stopId ?? stopId;
  final stopName = sid == null ? null : app.line.stopById[sid]?.name;

  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSt) => AlertDialog(
        title: Text(existing == null ? 'Nuevo aviso de error' : 'Cambiar aviso'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (stopName != null) Text('Parada: $stopName', style: const TextStyle(fontWeight: FontWeight.bold)),
            Text('Línea ${app.entryFor(existing?.line ?? app.lineKey)?.label ?? existing?.line}'),
            const SizedBox(height: 8),
            if (!mine)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                    'Aviso de ${existing.author.isEmpty ? 'un compañero' : existing.author}. '
                    'Sólo puedes cambiar el estado.',
                    style: const TextStyle(color: Colors.lightBlueAccent)),
              ),
            DropdownButton<String>(
              isExpanded: true,
              value: kind,
              items: [
                for (final e in errorKinds.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: mine ? (v) => setSt(() => kind = v!) : null,
            ),
            TextField(
              controller: text,
              readOnly: !mine,
              minLines: 2,
              maxLines: 6,
              decoration: const InputDecoration(
                  labelText: '¿Qué pasa?', hintText: 'Ej.: la parada está 50 m más adelante, tras la rotonda'),
            ),
            const SizedBox(height: 12),
            const Text('Estado'),
            Wrap(spacing: 8, children: [
              for (final e in errorStatuses.entries)
                ChoiceChip(
                  label: Text(e.value),
                  selected: status == e.key,
                  onSelected: (_) => setSt(() => status = e.key),
                ),
            ]),
            if (mine && app.inGroup) ...[
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Compartir con el grupo "${app.store.groupName ?? ''}"'),
                subtitle: const Text('Lo verán todos los del grupo. No pongas nombres de personas ni matrículas.',
                    style: TextStyle(fontSize: 12)),
                value: shared,
                onChanged: (v) => setSt(() => shared = v),
              ),
            ],
            if (existing != null && existing.detail.isNotEmpty) ...[
              const SizedBox(height: 12),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Datos técnicos', style: TextStyle(fontSize: 14)),
                children: [
                  SelectableText(existing.detail, style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
                ],
              ),
            ],
          ]),
        ),
        actions: [
          if (existing != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'borrar'),
              child: Text(mine ? 'Borrar' : 'Quitar', style: const TextStyle(color: Colors.redAccent)),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'guardar'), child: const Text('Guardar')),
        ],
      ),
    ),
  );
  if (result == null || !context.mounted) return;

  if (result == 'borrar') {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(!existing!.mine
            ? '¿Quitarlo de tu móvil?'
            : existing.shared
                ? '¿Borrarlo? Se borrará también para todo el grupo.'
                : '¿Borrar este aviso?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Borrar')),
        ],
      ),
    );
    if (ok == true) {
      if (existing!.shared && existing.mine) {
        existing.deleted = true; // se borra del servidor al sincronizar
      } else {
        app.store.errors.remove(existing);
      }
      await app.changed();
      unawaited(app.sync());
    }
    return;
  }

  final now = DateTime.now();
  if (existing != null) {
    final wasShared = existing.shared;
    if (mine) {
      existing
        ..kind = kind
        ..text = text.text.trim()
        ..shared = shared
        ..author = existing.author.isEmpty ? app.store.alias : existing.author;
      if (wasShared && !shared) existing.deleted = false;
    }
    existing
      ..status = status
      ..updatedAt = now
      ..dirty = existing.shared;
    if (mine && wasShared && !shared && existing.token != null) {
      // Deja de compartirlo: se borra del servidor pero sigue en este móvil.
      final copy = ErrorReport.fromJson(existing.toJson()..['id'] = newId());
      app.store.errors.insert(0, copy..dirty = false);
      existing
        ..shared = true
        ..deleted = true;
    }
  } else {
    app.store.errors.insert(
        0,
        ErrorReport(
          id: newId(),
          line: app.lineKey,
          stopId: sid,
          kind: kind,
          text: text.text.trim(),
          status: status,
          createdAt: now,
          token: newToken(),
          shared: shared,
          dirty: shared,
          author: app.store.alias,
          stopName: stopName,
        ));
  }
  await app.changed();
  unawaited(app.sync());
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(existing == null ? 'Aviso guardado en "Avisos de error" (arriba, ⚠)' : 'Aviso cambiado')));
  }
}

/// Sincroniza y, si llegan avisos nuevos de compañeros, lo dice abajo.
Future<void> syncAndTell(BuildContext context) async {
  final app = AppScope.of(context);
  final r = await app.sync();
  if (!context.mounted) return;
  final m = ScaffoldMessenger.of(context);
  if (r != null && r.newFromOthers > 0 && !app.navigating) {
    m.showSnackBar(SnackBar(
        content: Text(r.newFromOthers == 1
            ? '1 aviso nuevo de tu grupo'
            : '${r.newFromOthers} avisos nuevos de tu grupo')));
  }
}

/// Tarjeta arriba: en qué grupo estás o cómo entrar en uno.
class _GroupCard extends StatelessWidget {
  const _GroupCard();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (!app.serverReady) {
      return const Card(
        margin: EdgeInsets.fromLTRB(8, 4, 8, 4),
        child: ListTile(
          leading: Icon(Icons.cloud_off),
          title: Text('Avisos sólo en este móvil'),
          subtitle: Text('El servidor para compartirlos con los compañeros aún no está configurado.'),
        ),
      );
    }
    if (!app.inGroup) {
      return Card(
        margin: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Comparte los avisos con tus compañeros',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const Text('Entra en el grupo de tu línea con el código que te pase un compañero, '
                'o crea uno y pásale el código a los demás.'),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(
                  icon: const Icon(Icons.login),
                  label: const Text('Tengo un código'),
                  onPressed: () => _joinDialog(context)),
              OutlinedButton.icon(
                  icon: const Icon(Icons.group_add),
                  label: const Text('Crear grupo'),
                  onPressed: () => _createDialog(context)),
            ]),
          ]),
        ),
      );
    }
    final st = app.store;
    final last = app.lastChecked;
    String two(int n) => n.toString().padLeft(2, '0');
    return Card(
      margin: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: ListTile(
        leading: app.syncing
            ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3))
            : Icon(app.syncError == null ? Icons.cloud_done : Icons.cloud_off,
                color: app.syncError == null ? Colors.green : Colors.orangeAccent),
        title: Text('Grupo: ${st.groupName}'),
        subtitle: Text([
          if (app.syncError != null) app.syncError!,
          if (app.syncError == null && last != null) 'Al día · comprobado a las ${two(last.hour)}:${two(last.minute)}',
          'Desliza hacia abajo para actualizar',
        ].join('\n')),
        isThreeLine: true,
        trailing: const Icon(Icons.more_vert),
        onTap: () => _groupMenu(context),
      ),
    );
  }
}

Future<void> _joinDialog(BuildContext context) async {
  final app = AppScope.of(context);
  final code = TextEditingController();
  final alias = TextEditingController(text: app.store.alias);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Entrar en un grupo'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
            controller: code,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Código del grupo', hintText: 'ML-XXXX-XXXX-XXXX')),
        TextField(
            controller: alias,
            decoration: const InputDecoration(
                labelText: 'Cómo te verán (opcional)', hintText: 'Ej.: Pablo T. o tu nº de conductor')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Entrar')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  await _run(context, () async {
    await app.joinGroup(code.text, alias.text);
    return 'Ya estás en el grupo "${app.store.groupName}"';
  });
}

Future<void> _createDialog(BuildContext context) async {
  final app = AppScope.of(context);
  final name = TextEditingController(text: 'Conductores ${app.lineLabel}');
  final alias = TextEditingController(text: app.store.alias);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Crear grupo'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: name, decoration: const InputDecoration(labelText: 'Nombre del grupo')),
        TextField(
            controller: alias,
            decoration: const InputDecoration(labelText: 'Cómo te verán (opcional)')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Crear')),
      ],
    ),
  );
  if (ok != true || !context.mounted || name.text.trim().isEmpty) return;
  String? code;
  await _run(context, () async {
    code = await app.createGroup(name.text, alias.text);
    return null;
  });
  if (code != null && context.mounted) await _showCode(context, code!);
}

Future<void> _showCode(BuildContext context, String code) => showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Código del grupo'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          SelectableText(code, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, letterSpacing: 1)),
          const SizedBox(height: 8),
          const Text('Pásaselo sólo a compañeros: con este código se pueden leer y escribir avisos del grupo.'),
        ]),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: code)),
            child: const Text('Copiar'),
          ),
          TextButton(
            onPressed: () => SharePlus.instance.share(ShareParams(
                text: 'Código del grupo de avisos de Mi Línea: $code\n'
                    'https://pableras16pf-sketch.github.io/mi-linea/')),
            child: const Text('Compartir'),
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Hecho')),
        ],
      ),
    );

Future<void> _groupMenu(BuildContext context) async {
  final app = AppScope.of(context);
  final what = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
            leading: const Icon(Icons.key),
            title: const Text('Ver código para pasarlo'),
            onTap: () => Navigator.pop(ctx, 'codigo')),
        ListTile(
            leading: const Icon(Icons.badge),
            title: Text('Cambiar cómo te ven (${app.store.alias.isEmpty ? 'sin nombre' : app.store.alias})'),
            onTap: () => Navigator.pop(ctx, 'alias')),
        ListTile(
            leading: const Icon(Icons.logout, color: Colors.redAccent),
            title: const Text('Salir del grupo'),
            onTap: () => Navigator.pop(ctx, 'salir')),
      ]),
    ),
  );
  if (!context.mounted) return;
  switch (what) {
    case 'codigo':
      await _showCode(context, app.store.groupCode!);
    case 'alias':
      final c = TextEditingController(text: app.store.alias);
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Cómo te ven'),
          content: TextField(controller: c, maxLength: 40),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar')),
          ],
        ),
      );
      if (ok == true) {
        app.store.alias = c.text.trim();
        await app.changed();
      }
    case 'salir':
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Salir del grupo?'),
          content: const Text('Dejarás de ver los avisos de los compañeros. Los tuyos se quedan en tu móvil '
              'y en el servidor, para el resto del grupo.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Salir')),
          ],
        ),
      );
      if (ok == true) await app.leaveGroup();
  }
}

/// Ejecuta una acción con el servidor y enseña el resultado o el problema.
Future<void> _run(BuildContext context, Future<String?> Function() f) async {
  final m = ScaffoldMessenger.of(context);
  try {
    final msg = await f();
    if (msg != null) m.showSnackBar(SnackBar(content: Text(msg)));
  } on ServerException catch (e) {
    m.showSnackBar(SnackBar(content: Text(e.message)));
  }
}
