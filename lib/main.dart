import 'dart:async';

import 'package:flutter/foundation.dart' show FlutterError, PlatformDispatcher;
import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'model/line_index.dart';
import 'screens/errors_screen.dart';
import 'screens/info_screen.dart';
import 'screens/notes_screen.dart';
import 'screens/route_screen.dart';
import 'screens/schedule_screen.dart';
import 'screens/shift_screen.dart';
import 'screens/tracks_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = await AppState.load();
  // Los fallos de la app se apuntan solos en "Avisos de error".
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    previous?.call(details);
    state.logAppError(details.exception, details.stack);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    state.logAppError(error, stack);
    return true;
  };
  runApp(AppScope(state: state, child: const LineaApp()));
}

class LineaApp extends StatelessWidget {
  const LineaApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Tema oscuro por defecto y letra algo mayor: se consulta en cabecera,
    // a menudo con poca luz o de un vistazo.
    final scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFFE60003), brightness: Brightness.dark);
    return MaterialApp(
      title: 'Mi Línea',
      debugShowCheckedModeBanner: false,
      // Siempre en español (calendario, reloj, botones), tenga el móvil el
      // idioma que tenga. La semana empieza en lunes.
      locale: const Locale('es', 'ES'),
      supportedLocales: const [Locale('es', 'ES')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(colorScheme: scheme, useMaterial3: true),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: MediaQuery.of(context).textScaler.clamp(minScaleFactor: 1.1)),
        child: child!,
      ),
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  var _tab = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Avisos del grupo: al abrir la app y cada 3 minutos mientras está abierta.
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
    _timer = Timer.periodic(const Duration(minutes: 3), (_) => _sync());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sync();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _sync() {
    if (mounted) syncAndTell(context);
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      RouteScreen(active: _tab == 0),
      const ScheduleScreen(),
      const ShiftScreen(),
      const NotesScreen(),
      const TracksScreen(),
    ];
    return Scaffold(
      appBar: AppBar(
        title: InkWell(
          onTap: () => showLinePicker(context),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text('Línea ${AppScope.of(context).lineLabel}'),
            const Icon(Icons.arrow_drop_down),
          ]),
        ),
        actions: [
          IconButton(
            tooltip: 'Avisos de error',
            icon: Badge(
              isLabelVisible: AppScope.of(context).pendingErrors > 0,
              label: Text('${AppScope.of(context).pendingErrors}'),
              child: const Icon(Icons.report_problem_outlined),
            ),
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const ErrorsScreen())),
          ),
          IconButton(
            tooltip: 'Datos y avisos',
            icon: const Icon(Icons.info_outline),
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const InfoScreen())),
          ),
        ],
      ),
      body: Column(children: [
        for (final w in AppScope.of(context).warnings)
          MaterialBanner(
            backgroundColor: Colors.red.shade900,
            leading: const Icon(Icons.error_outline),
            content: Text(w),
            actions: [
              TextButton(
                onPressed: () => setState(() => AppScope.of(context).warnings.remove(w)),
                child: const Text('Entendido'),
              ),
            ],
          ),
        Expanded(child: IndexedStack(index: _tab, children: pages)),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.route), label: 'Recorrido'),
          NavigationDestination(icon: Icon(Icons.schedule), label: 'Horarios'),
          NavigationDestination(icon: Icon(Icons.badge_outlined), label: 'Mi turno'),
          NavigationDestination(icon: Icon(Icons.sticky_note_2_outlined), label: 'Notas'),
          NavigationDestination(icon: Icon(Icons.gps_fixed), label: 'Rutas GPX'),
        ],
      ),
    );
  }
}

/// Lista de líneas para elegir: urbanas de Getafe e interurbanas.
Future<void> showLinePicker(BuildContext context) async {
  final app = AppScope.of(context);
  final current = app.lineKey;
  final key = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      maxChildSize: 0.95,
      builder: (ctx, sc) => ListView(controller: sc, children: [
        for (final (title, filter) in <(String, bool Function(LineIndexEntry))>[
          ('VCM-402 · Urbanas de Getafe', (e) => e.concession == 'VCM-402' && e.isUrban),
          ('VCM-402 · Interurbanas (Madrid-Getafe-Alcorcón)', (e) => e.concession == 'VCM-402' && !e.isUrban),
          ('VCM-403 · Urbanas de Parla', (e) => e.concession == 'VCM-403' && e.isUrban),
          ('VCM-403 · Interurbanas (Madrid-Parla-Yunclillos)', (e) => e.concession == 'VCM-403' && !e.isUrban),
          ('Otras líneas que pasan por Getafe', (e) => e.concession == null),
        ])
          if (app.index.any(filter)) ...[
            ListTile(title: Text(title, style: Theme.of(ctx).textTheme.titleMedium)),
            for (final e in app.index.where(filter))
              ListTile(
                selected: e.key == current,
                leading: CircleAvatar(
                  backgroundColor: _color(e.color),
                  child: Text(e.shortName,
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                ),
                title: Text(e.longName, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: e.municipality != null && e.isUrban ? Text('Urbana de ${e.municipality}') : null,
                onTap: () => Navigator.pop(ctx, e.key),
              ),
          ],
      ]),
    ),
  );
  if (key != null && key != current) await app.selectLine(key);
}

Color _color(String hex) {
  final v = int.tryParse(hex, radix: 16);
  return v == null ? const Color(0xFF8EBF42) : Color(0xFF000000 | v);
}
