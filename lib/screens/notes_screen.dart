import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../store/store.dart';
import 'route_screen.dart';
import 'help_tip.dart';

class NotesScreen extends StatelessWidget {
  const NotesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final line = app.line;
    final notes = app.store.notes.where((n) => n.line == app.lineKey).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final sups = app.store.suppressions.where((s) => s.activeOn(today())).toList();

    return ListView(children: [
      const HelpTip('notas'),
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
    final text = app.store.exportNotes(app.lineKey);
    final name = 'notas_${app.lineKey}.json';
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Pasar notas a un compañero'),
        content: const Text('Compártelo como archivo (WhatsApp, correo...) o cópialo y '
            'pégalo en un mensaje. El compañero lo importa desde "Importar notas".'),
        actions: [
          TextButton(
            child: const Text('Copiar'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (ctx.mounted) Navigator.pop(ctx);
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('Notas copiadas')));
              }
            },
          ),
          FilledButton(
            child: const Text('Compartir archivo'),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                final r = await SharePlus.instance.share(ShareParams(
                  files: [
                    XFile.fromData(Uint8List.fromList(utf8.encode(text)),
                        name: name, mimeType: 'application/json')
                  ],
                  fileNameOverrides: [name],
                  text: 'Notas de la línea ${app.lineLabel} (app Mi Línea)',
                ));
                // En algunos navegadores no se abre nada: se descarga o ni eso.
                if (r.status == ShareResultStatus.unavailable && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('Si no se ha abierto nada, busca el archivo en Descargas o usa «Copiar».')));
                }
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('Este dispositivo no deja compartir: usa "Copiar"')));
                }
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _import(BuildContext context) async {
    final app = AppScope.of(context);
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(title: const Text('Importar notas'), children: [
        SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'file'), child: const Text('Desde un archivo')),
        SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'paste'), child: const Text('Pegar texto copiado')),
      ]),
    );
    if (choice == null || !context.mounted) return;
    String? text;
    if (choice == 'file') {
      final file = await FilePicker.pickFile();
      if (file == null) return;
      text = utf8.decode(await file.readAsBytes());
    } else {
      final ctrl = TextEditingController();
      text = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Pega aquí las notas'),
          content: TextField(controller: ctrl, maxLines: 8),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Importar')),
          ],
        ),
      );
      if (text == null) return;
    }
    String msg;
    try {
      final n = app.store.importNotes(text);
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
