import 'package:auraf/auraf_telemetry.dart';
import 'package:flutter/material.dart';

class LiveSensorsTab extends StatefulWidget {
  const LiveSensorsTab({super.key, this.collector});

  final DeviceStateCollector? collector;

  @override
  State<LiveSensorsTab> createState() => _LiveSensorsTabState();
}

class _LiveSensorsTabState extends State<LiveSensorsTab> {
  late final DeviceStateCollector _collector =
      widget.collector ?? DeviceStateCollector();
  TelemetrySample? _sample;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final sampled = await _collector.sample();
      if (!mounted) return;
      setState(() {
        _sample = sampled;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _sample;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Expanded(
              child: Text(
                'M2 Live Device StateCollector',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: _loading ? null : _refresh,
              icon: const Icon(Icons.refresh),
              label: const Text('Sample'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text('Sensor error: $_error'),
            ),
          )
        else if (s != null) ...<Widget>[
          _sensorTile(
            'Battery Level',
            '${s.batteryLevelPercent.toStringAsFixed(0)}%',
            Icons.battery_full,
          ),
          _sensorTile(
            'Temperature',
            '${s.temperatureCelsius.toStringAsFixed(1)} C',
            Icons.thermostat,
          ),
          _sensorTile(
            'Available RAM',
            '${s.availableRamMb.toStringAsFixed(0)} MB',
            Icons.memory,
          ),
          _sensorTile(
            'Network Condition',
            s.networkCondition.name,
            Icons.wifi,
          ),
          _sensorTile(
            'Thermal Status',
            '${s.thermalStatus}',
            Icons.speed,
          ),
        ],
      ],
    );
  }

  Widget _sensorTile(String label, String value, IconData icon) {
    return Card(
      child: ListTile(
        leading: Icon(icon),
        title: Text(label),
        trailing: Text(
          value,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
      ),
    );
  }
}
