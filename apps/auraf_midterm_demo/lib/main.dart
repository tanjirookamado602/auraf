import 'package:auraf/auraf_telemetry.dart';
import 'package:flutter/material.dart';

import 'tabs/live_sensors_tab.dart';
import 'tabs/m3_winners_tab.dart';
import 'tabs/token_guard_playground_tab.dart';
import 'tabs/versus_and_m4_tab.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AurafMidtermDemoApp());
}

class AurafMidtermDemoApp extends StatelessWidget {
  const AurafMidtermDemoApp({super.key, this.collector});

  final DeviceStateCollector? collector;

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF0B1120);
    const surface = Color(0xFF111827);
    const border = Color(0xFF1F2937);
    const emerald = Color(0xFF10B981);
    const sky = Color(0xFF38BDF8);

    final scheme = ColorScheme.dark(
      primary: emerald,
      onPrimary: const Color(0xFF052E16),
      secondary: sky,
      onSecondary: const Color(0xFF082F49),
      surface: surface,
      onSurface: const Color(0xFFF8FAFC),
      surfaceContainerHighest: const Color(0xFF1E293B),
      outline: border,
      error: const Color(0xFFF87171),
    );

    return MaterialApp(
      title: 'AURAF Mid-Term Demo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        scaffoldBackgroundColor: bg,
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0F172A),
          foregroundColor: Color(0xFFF8FAFC),
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: false,
        ),
        cardTheme: CardThemeData(
          color: surface,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: border),
          ),
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: const Color(0xFF0F172A),
          indicatorColor: emerald.withValues(alpha: 0.18),
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? emerald : const Color(0xFF94A3B8),
            );
          }),
          iconTheme: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return IconThemeData(
              color: selected ? emerald : const Color(0xFF94A3B8),
            );
          }),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: emerald,
            foregroundColor: const Color(0xFF052E16),
            textStyle: const TextStyle(fontWeight: FontWeight.w600),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
      ),
      home: _DemoHome(collector: collector),
    );
  }
}

class _DemoHome extends StatefulWidget {
  const _DemoHome({this.collector});

  final DeviceStateCollector? collector;

  @override
  State<_DemoHome> createState() => _DemoHomeState();
}

class _DemoHomeState extends State<_DemoHome> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      const TokenGuardPlaygroundTab(),
      const VersusAndM4Tab(),
      const M3WinnersTab(),
      LiveSensorsTab(collector: widget.collector),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: const Color(0xFF10B981).withValues(alpha: 0.5),
                ),
              ),
              child: const Text(
                'AURAF',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.0,
                  color: Color(0xFF10B981),
                ),
              ),
            ),
            const SizedBox(width: 10),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Mid-Term Evaluation',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                Text(
                  'Milestones 1–4 • Live Demo',
                  style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                ),
              ],
            ),
          ],
        ),
      ),
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
        destinations: const <NavigationDestination>[
          NavigationDestination(
            icon: Icon(Icons.compress),
            label: 'token_guard',
          ),
          NavigationDestination(
            icon: Icon(Icons.compare_arrows),
            label: 'Versus & M4',
          ),
          NavigationDestination(
            icon: Icon(Icons.emoji_events),
            label: 'M3 Winners',
          ),
          NavigationDestination(
            icon: Icon(Icons.sensors),
            label: 'Sensors',
          ),
        ],
      ),
    );
  }
}
