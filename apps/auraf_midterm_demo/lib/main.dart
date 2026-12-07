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
    return MaterialApp(
      title: 'AURAF Mid-Term Demo (M1-M4)',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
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
        title: const Text('AURAF Mid-Term Demo (M1–M4)'),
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
