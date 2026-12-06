// M3 cloud tryouts from a laptop: runs the fixed prompt suite against every
// cloud candidate whose API key is set and writes one JSON line per run to
// results/m3_model_comparison/cloud_raw_runs.jsonl.
//
// Usage (from benchmark_harness/):
//   dart run tool/m3_cloud_suite.dart [--reps 3] [--candidate openai:gpt-4o-mini ...]
//       [--prompts id1,id2] [--out FILE] [--append] [--pricing prices.json]
//       [--gemini-thinking-budget N] [--dry-run]
//
// Keys come only from the environment: OPENAI_API_KEY, GEMINI_API_KEY (or
// GOOGLE_API_KEY), ANTHROPIC_API_KEY, GROQ_API_KEY, OPENROUTER_API_KEY.
// Default models can be changed with AURAF_<PROVIDER>_MODEL.
//
// Laptop runs leave energy_mah / peak_memory_mb / peak_temp_celsius empty;
// run integration_test/m3_cloud_suite_test.dart on the phone to measure them.
import 'dart:io';

import 'package:auraf_benchmark_harness/runners/cloud_apis/cloud_apis.dart';

Future<void> main(List<String> argv) async {
  final args = _Args.parse(argv);
  if (args.help) {
    stdout.writeln(File.fromUri(Platform.script)
        .readAsLinesSync()
        .takeWhile((l) => l.startsWith('//'))
        .map((l) => l.replaceFirst(RegExp(r'^// ?'), ''))
        .join('\n'));
    return;
  }

  final root = _repoRoot();
  final suite = PromptSuite.parse(
      File('${root.path}/benchmark_harness/${PromptSuite.assetPath}').readAsStringSync());
  final prompts = args.promptIds == null
      ? suite.prompts
      : suite.prompts.where((p) => args.promptIds!.contains(p.id)).toList();
  if (prompts.isEmpty) _die('no prompts selected');
  final selected = PromptSuite(
    suiteId: suite.suiteId,
    systemPrompt: suite.systemPrompt,
    temperature: suite.temperature,
    prompts: prompts,
  );

  final env = Platform.environment;
  final candidates = args.candidates.isEmpty
      ? CloudCandidate.defaults(env)
      : args.candidates.map(CloudCandidate.parse).toList();
  final clients = <CloudApiClient>[];
  for (final c in candidates) {
    final key = c.apiKey(env);
    if (key == null) {
      stderr.writeln('skip ${c.id}: ${c.apiKeyEnv} is not set');
      continue;
    }
    clients.add(c.createClient(key, geminiThinkingBudget: args.geminiThinkingBudget));
  }
  if (clients.isEmpty) {
    _die('no cloud candidate has an API key; export at least one of '
        '${CloudCandidate.keyEnvByProvider.values.join(', ')}');
  }

  final pricing = args.pricingFile == null
      ? CloudPricing()
      : CloudPricing.withJsonOverrides(File(args.pricingFile!).readAsStringSync());
  for (final c in clients) {
    if (pricing.lookup(c.providerId, c.modelId) == null) {
      stderr.writeln('warning: no price for ${c.providerId}/${c.modelId}; '
          'cost_usd will be empty (add it with --pricing)');
    }
  }

  final runner = CloudSuiteRunner(
    clients: clients,
    suite: selected,
    repetitions: args.reps,
    deviceModel: 'host:${Platform.operatingSystem}',
    pricing: pricing,
    log: stdout.writeln,
  );
  stdout.writeln('==> ${clients.map((c) => '${c.providerId}/${c.modelId}').join(', ')}');
  stdout.writeln('==> ${prompts.length} prompts x ${args.reps} reps = ${runner.totalRuns} requests');
  if (args.dryRun) return;

  final out = File(args.out ?? '${root.path}/results/m3_model_comparison/cloud_raw_runs.jsonl');
  out.parent.createSync(recursive: true);
  final sink = out.openWrite(mode: args.append ? FileMode.append : FileMode.write);
  ProcessSignal.sigint.watch().first.then((_) {
    stderr.writeln('\ninterrupted: finishing the current request');
    runner.cancel();
  });
  final runs = await runner.run(onRun: (r) => sink.writeln(r.toJsonLine()));
  await sink.close();
  for (final c in clients) {
    c.close();
  }

  final failed = runs.where((r) => r.status != RunStatus.ok).length;
  stdout.writeln('\nWrote ${runs.length} runs ($failed failed) to ${out.path}');
  exit(0); // the SIGINT watcher keeps the VM alive otherwise
}

class _Args {
  int reps = 3;
  final List<String> candidates = <String>[];
  Set<String>? promptIds;
  String? out;
  String? pricingFile;
  int? geminiThinkingBudget;
  bool append = false;
  bool dryRun = false;
  bool help = false;

  static _Args parse(List<String> argv) {
    final a = _Args();
    String value(int i) => i + 1 < argv.length ? argv[i + 1] : _die('${argv[i]} needs a value');
    for (var i = 0; i < argv.length; i++) {
      switch (argv[i]) {
        case '--reps':
          a.reps = int.tryParse(value(i)) ?? _die('--reps must be an integer');
          if (a.reps < 1) _die('--reps must be >= 1');
          i++;
        case '--candidate':
          a.candidates.add(value(i));
          i++;
        case '--prompts':
          a.promptIds = value(i).split(',').map((s) => s.trim()).toSet();
          i++;
        case '--out':
          a.out = value(i);
          i++;
        case '--pricing':
          a.pricingFile = value(i);
          i++;
        case '--gemini-thinking-budget':
          a.geminiThinkingBudget = int.tryParse(value(i)) ?? _die('bad thinking budget');
          i++;
        case '--append':
          a.append = true;
        case '--dry-run':
          a.dryRun = true;
        case '-h' || '--help':
          a.help = true;
        default:
          _die('unknown option ${argv[i]} (see --help)');
      }
    }
    return a;
  }
}

Directory _repoRoot() {
  var dir = File.fromUri(Platform.script).parent;
  for (var i = 0; i < 4; i++) {
    if (Directory('${dir.path}/benchmark_harness').existsSync()) return dir;
    dir = dir.parent;
  }
  return Directory.current.parent;
}

Never _die(String message) {
  stderr.writeln('error: $message');
  exit(2);
}
