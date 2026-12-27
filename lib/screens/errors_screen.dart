import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../store/store.dart';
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
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final all = app.store.errors;
    final list = [
      for (final e in all)
        if (_filter == 'todos' ||
            (_filter == 'abiertos' && e.status != 'resuelto') ||
            (_filter == 'resuelto' && e.status == 'resuelto'))
          e
    ];
    String stopName(String? id) => id == null ? '' : (app.line.stopById[id]?.name ?? 'parada $id');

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
      body: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
        const HelpTip('errores'),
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
                if (e.updatedAt != e.createdAt) 'cambiado ${fmtDate(e.updatedAt)}',
                if (e.auto) 'apuntado por la app${e.count > 1 ? ' · ${e.count} veces' : ''}',
              ].join(' · ')),
              onTap: () => editErrorDialog(context, existing: e),
            ),
          ),
      ]),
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
            Text('Línea ${existing?.line ?? app.line.shortName}'),
            const SizedBox(height: 8),
            DropdownButton<String>(
              isExpanded: true,
              value: kind,
              items: [
                for (final e in errorKinds.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setSt(() => kind = v!),
            ),
            TextField(
              controller: text,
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
              child: const Text('Borrar', style: TextStyle(color: Colors.redAccent)),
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
        title: const Text('¿Borrar este aviso?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Borrar')),
        ],
      ),
    );
    if (ok == true) {
      app.store.errors.remove(existing);
      await app.changed();
    }
    return;
  }

  final now = DateTime.now();
  if (existing != null) {
    existing
      ..kind = kind
      ..text = text.text.trim()
      ..status = status
      ..updatedAt = now;
  } else {
    app.store.errors.insert(
        0,
        ErrorReport(
          id: newId(),
          line: app.line.shortName,
          stopId: sid,
          kind: kind,
          text: text.text.trim(),
          status: status,
          createdAt: now,
        ));
  }
  await app.changed();
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(existing == null ? 'Aviso guardado en "Avisos de error" (arriba, ⚠)' : 'Aviso cambiado')));
  }
}
