import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'screens/info_screen.dart';
import 'screens/notes_screen.dart';
import 'screens/route_screen.dart';
import 'screens/schedule_screen.dart';
import 'screens/shift_screen.dart';
import 'screens/tracks_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = await AppState.load();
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

class _HomeShellState extends State<HomeShell> {
  var _tab = 0;

  @override
  Widget build(BuildContext context) {
    final line = AppScope.of(context).line;
    const pages = [
      RouteScreen(),
      ScheduleScreen(),
      ShiftScreen(),
      NotesScreen(),
      TracksScreen(),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text('Línea ${line.shortName}'),
        actions: [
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
