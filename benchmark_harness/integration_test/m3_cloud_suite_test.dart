import 'package:auraf/auraf_telemetry.dart';
import 'package:auraf_benchmark_harness/runners/cloud_apis/cloud_apis.dart';
import 'package:auraf_benchmark_harness/runners/cloud_apis/harness_adapters.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// M3 cloud tryouts on the phone: same suite and clients as
/// `tool/m3_cloud_suite.dart`, plus the M2 State Collector around every
/// request (35 °C cool-down first, then energy / peak RSS / peak temperature
/// at 10 Hz). The JSONL comes back to the host through `reportData`.
///
/// Run with `scripts/run_m3_ranking.sh --cloud-on-phone`. API keys are passed
/// as --dart-define from the host environment: they end up inside this debug
/// build, so never share the APK it produces.
const _keys = <String, String>{
  'OPENAI_API_KEY': String.fromEnvironment('OPENAI_API_KEY'),
  'GEMINI_API_KEY': String.fromEnvironment('GEMINI_API_KEY'),
  'ANTHROPIC_API_KEY': String.fromEnvironment('ANTHROPIC_API_KEY'),
  'GROQ_API_KEY': String.fromEnvironment('GROQ_API_KEY'),
  'OPENROUTER_API_KEY': String.fromEnvironment('OPENROUTER_API_KEY'),
  'AURAF_OPENAI_MODEL': String.fromEnvironment('AURAF_OPENAI_MODEL'),
  'AURAF_GEMINI_MODEL': String.fromEnvironment('AURAF_GEMINI_MODEL'),
  'AURAF_ANTHROPIC_MODEL': String.fromEnvironment('AURAF_ANTHROPIC_MODEL'),
  'AURAF_GROQ_MODEL': String.fromEnvironment('AURAF_GROQ_MODEL'),
  'AURAF_OPENROUTER_MODELS': String.fromEnvironment('AURAF_OPENROUTER_MODELS'),
};
const _candidates = String.fromEnvironment('AURAF_M3_CANDIDATES');
const _reps = int.fromEnvironment('AURAF_REPS', defaultValue: 3);
const _cooldown = String.fromEnvironment('AURAF_COOLDOWN_C', defaultValue: '35');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('M3 cloud API suite with on-device telemetry', (tester) async {
    final env = <String, String>{
      for (final e in _keys.entries)
        if (e.value.isNotEmpty) e.key: e.value,
    };
    final candidates = _candidates.isEmpty
        ? CloudCandidate.defaults(env)
        : _candidates.split(',').map((s) => CloudCandidate.parse(s.trim())).toList();
    final clients = <CloudApiClient>[
      for (final c in candidates)
        if (c.apiKey(env) != null) c.createClient(c.apiKey(env)!),
    ];
    expect(clients, isNotEmpty, reason: 'no API key was passed with --dart-define');

    final collector = DeviceStateCollector();
    final device = await collector.describeDevice();
    final suite = PromptSuite.parse(await rootBundle.loadString(PromptSuite.assetPath));
    final runner = CloudSuiteRunner(
      clients: clients,
      suite: suite,
      repetitions: _reps,
      deviceModel: device.deviceModel,
      probe: CollectorRunProbe(
        collector,
        cooldownThresholdCelsius: double.tryParse(_cooldown) ?? 35,
      ),
      log: debugPrint,
    );

    final lines = StringBuffer();
    final runs = await runner.run(onRun: (r) => lines.writeln(r.toJsonLine()));
    expect(runs.length, runner.totalRuns);

    binding.reportData = <String, Object?>{
      'files': <String, String>{
        'm3_model_comparison/cloud_raw_runs.jsonl': lines.toString(),
      },
    };
  }, timeout: Timeout.none);
}
