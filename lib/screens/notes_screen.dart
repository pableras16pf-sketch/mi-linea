import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../store/store.dart';
import 'route_screen.dart';

class NotesScreen extends StatelessWidget {
  const NotesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final line = app.line;
    final notes = app.store.notes.where((n) => n.line == line.shortName).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final sups = app.store.suppressions.where((s) => s.activeOn(today())).toList();

    return ListView(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.tonalIcon(
            icon: const Icon(Icons.share),
            label: const Text('Pasar a un compañero'),
            onPressed: () => _export(context),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.file_open),
            label: const Text('Importar notas'),
            onPressed: () => _import(context),
          ),
        ]),
      ),
      if (sups.isNotEmpty) ...[
        const ListTile(title: Text('Paradas suprimidas hoy')),
        for (final s in sups)
          ListTile(
            leading: const Icon(Icons.block, color: Colors.red),
            title: Text(line.stopById[s.stopId]?.name ?? s.stopId),
            subtitle: Text('${s.reason} · desde ${fmtDate(s.from)}'
                '${s.until != null ? ' hasta ${fmtDate(s.until!)}' : ''}'),
          ),
        const Divider(),
      ],
      ListTile(title: Text('Notas de la línea (${notes.length})')),
      if (notes.isEmpty)
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Aún no hay notas. Añádelas desde el mapa (mantén pulsado) '
              'o desde una parada.'),
        ),
      for (final n in notes)
        Dismissible(
          key: ValueKey(n.id),
          direction: DismissDirection.endToStart,
          background: Container(
              color: Colors.red,
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: 16),
              child: const Icon(Icons.delete)),
          onDismissed: (_) {
            app.store.notes.remove(n);
            app.changed();
          },
          child: ListTile(
            leading: const Icon(Icons.warning_amber_rounded, color: Colors.amber),
            title: Text(n.text),
            subtitle: Text([
              noteKinds[n.kind] ?? n.kind,
              if (n.stopId != null) line.stopById[n.stopId]?.name ?? '',
              fmtDate(n.createdAt),
            ].join(' · ')),
            onTap: () => showNoteDialog(context, n),
          ),
        ),
    ]);
  }

  Future<void> _export(BuildContext context) async {
    final app = AppScope.of(context);
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/notas_${app.line.shortName}.json');
    await f.writeAsString(app.store.exportNotes(app.line.shortName));
    await SharePlus.instance.share(ShareParams(
      files: [XFile(f.path)],
      text: 'Notas de la línea ${app.line.shortName} (app Mi Línea)',
    ));
  }

  Future<void> _import(BuildContext context) async {
    final app = AppScope.of(context);
    final file = await FilePicker.pickFile();
    if (file == null) return;
    final bytes = await file.readAsBytes();
    String msg;
    try {
      final n = app.store.importNotes(utf8.decode(bytes));
      await app.changed();
      msg = 'Importadas $n notas nuevas';
    } catch (e) {
      msg = 'No se pudo importar: $e';
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }
}
