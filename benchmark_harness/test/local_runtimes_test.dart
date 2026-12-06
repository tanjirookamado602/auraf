import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:auraf/auraf_telemetry.dart';
import 'package:auraf_benchmark_harness/runners/local_runtimes/local_runtimes.dart';
import 'package:auraf_benchmark_harness/src/benchmark/inference_backends.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

class _ScriptedSession implements LocalRuntimeSession {
  _ScriptedSession({
    required this.runtime,
    this.loadError,
    this.tokensToEmit = const <String>['Hello', ' world', '!'],
    this.reportedPromptTokens = 12,
    this.reportedCompletionTokens = 3,
    this.tokenizeFallbackCount = 3,
    this.chunkDelay = const Duration(milliseconds: 5),
    this.streamError,
    this.hangOnGenerate = false,
  });

  final LocalRuntimeEngine runtime;
  final Object? loadError;
  final List<String> tokensToEmit;
  final int? reportedPromptTokens;
  final int? reportedCompletionTokens;
  final int tokenizeFallbackCount;
  final Duration chunkDelay;
  final Object? streamError;
  final bool hangOnGenerate;

  int loadCalls = 0;
  int generateCalls = 0;
  int cancelCalls = 0;
  int disposeCalls = 0;

  @override
  Future<void> load(LocalModelCandidate candidate, String filePath) async {
    loadCalls++;
    if (loadError != null) throw loadError!;
  }

  @override
  Stream<LocalTokenChunk> generateStream({
    required String prompt,
    required int maxTokens,
    double temperature = 0.0,
  }) async* {
    generateCalls++;
    if (hangOnGenerate) {
      await Future<void>.delayed(const Duration(seconds: 5));
    }

    for (var i = 0; i < tokensToEmit.length; i++) {
      await Future<void>.delayed(chunkDelay);
      if (streamError != null) throw streamError!;
      final isLast = i == tokensToEmit.length - 1;
      yield LocalTokenChunk(
        text: tokensToEmit[i],
        promptTokens: isLast ? reportedPromptTokens : null,
        completionTokens: isLast ? reportedCompletionTokens : null,
        finishReason: isLast ? 'stop' : null,
      );
    }
  }

  @override
  Future<int?> countTokens(String text) async => tokenizeFallbackCount;

  @override
  Future<String> getBackendName() async => '${runtime.wireName}-mock';

  @override
  void cancel() {
    cancelCalls++;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

class _FakeRuntimeDriver implements LocalRuntimeDriver {
  _FakeRuntimeDriver(this.sessionsByCandidate);

  final Map<String, _ScriptedSession> sessionsByCandidate;
  final List<_ScriptedSession> created = <_ScriptedSession>[];

  @override
  LocalRuntimeSession createSession(LocalRuntimeEngine runtime) {
    final matching = sessionsByCandidate.values
        .where((s) => s.runtime == runtime && !created.contains(s))
        .toList();
    final session = matching.isNotEmpty
        ? matching.first
        : _ScriptedSession(runtime: runtime);
    created.add(session);
    return session;
  }
}

class _MapAssetBundle extends CachingAssetBundle {
  _MapAssetBundle(this.files);

  final Map<String, String> files;

  @override
  Future<ByteData> load(String key) async {
    final value = files[key];
    if (value == null) throw FlutterError('Asset not found: $key');
    final bytes = utf8.encode(value);
    return ByteData.sublistView(Uint8List.fromList(bytes));
  }

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    final value = files[key];
    if (value == null) throw FlutterError('Asset not found: $key');
    return value;
  }
}

void main() {
  group('LocalModelCatalog', () {
    test('fullTryoutCandidates covers >=4 SLM families, 2 quants, and 2 runtimes', () {
      final all = LocalModelCatalog.fullTryoutCandidates();
      final families = all.map((c) => c.modelId).toSet();
      final runtimes = all.map((c) => c.runtime).toSet();
      expect(families.length, greaterThanOrEqualTo(4));
      expect(runtimes, containsAll(LocalRuntimeEngine.values));
      final llamaCpp = all.where((c) => c.runtime == LocalRuntimeEngine.llamaCpp);
      final liteRt = all.where((c) => c.runtime == LocalRuntimeEngine.liteRtLm);
      expect(llamaCpp.map((c) => c.modelId).toSet().length, 4);
      expect(llamaCpp.length, 8);
      expect(liteRt.length, greaterThanOrEqualTo(4));
      for (final c in all) {
        expect(c.downloadHint, startsWith('https://'));
      }
    });

    test('resolveModelPath locates existing candidate files across searchDirs', () async {
      final dir = await Directory.systemTemp.createTemp('auraf_m3_models_');
      try {
        final smoke = LocalModelCatalog.smokeCandidates().first;
        final file = File('${dir.path}/${smoke.fileName}');
        await file.writeAsString('stub-gguf');

        final resolved = await LocalModelCatalog.resolveModelPath(
          smoke,
          searchDirs: <String>[dir.path],
        );
        expect(resolved, file.path);

        final missing = await LocalModelCatalog.resolveModelPath(
          LocalModelCatalog.smokeCandidates().last,
          searchDirs: <String>[dir.path],
        );
        expect(missing, isNull);
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });

  group('M3PromptLoader', () {
    test('prefers Hammas M3 prompt suite when present and falls back to M2', () async {
      final m3Bundle = _MapAssetBundle(<String, String>{
        'assets/prompts/m3_prompts.json': jsonEncode([
          <String, Object?>{
            'prompt_id': 'm3_qa_01',
            'category': 'factual_qa',
            'prompt_text': 'What is 2+2?',
            'reference_answer': '4',
            'eval_type': 'exact_match',
            'expected_response_tokens': 32,
          },
        ]),
      });
      final m3 = await M3PromptLoader.loadDefault(bundle: m3Bundle);
      expect(m3, hasLength(1));
      expect(m3.first.promptId, 'm3_qa_01');
      expect(m3.first.referenceAnswer, '4');
      expect(m3.first.evalType, 'exact_match');

      final fallbackBundle = _MapAssetBundle(<String, String>{
        'packages/auraf/assets/prompts.json': jsonEncode([
          <String, Object?>{
            'id': 'prof_05k_01',
            'split': 'profiling',
            'target_tokens': 512,
            'category': 'code',
            'description': 'short',
            'prompt': 'Explain Flutter isolates.',
            'expected_response_tokens': 128,
          },
          <String, Object?>{
            'id': 'prof_8k_01',
            'split': 'profiling',
            'target_tokens': 8192,
            'category': 'doc',
            'description': 'too long for mobile prefill',
            'prompt': 'Very long prompt',
            'expected_response_tokens': 256,
          },
        ]),
      });
      final m2Fallback = await M3PromptLoader.loadDefault(
        bundle: fallbackBundle,
        maxTargetTokens: 2048,
      );
      expect(m2Fallback, hasLength(1));
      expect(m2Fallback.first.promptId, 'prof_05k_01');
    });
  });

  group('LocalRuntimeInferenceBackend', () {
    test('measures TTFT, output text, usage tokens, and implements InferenceBackend', () async {
      final dir = await Directory.systemTemp.createTemp('auraf_m3_backend_');
      try {
        final candidate = LocalModelCatalog.smokeCandidates().first;
        final modelFile = File('${dir.path}/${candidate.fileName}');
        await modelFile.writeAsString('dummy');

        final session = _ScriptedSession(
          runtime: candidate.runtime,
          reportedPromptTokens: 20,
          reportedCompletionTokens: 6,
        );
        final backend = LocalRuntimeInferenceBackend(
          candidate: candidate,
          driver: _FakeRuntimeDriver({candidate.candidateId: session}),
          searchDirs: <String>[dir.path],
        );
        final InferenceBackend asContract = backend;
        final res = await asContract.generate(
          prompt: 'Say hi',
          contextTokens: 32,
          outputTokens: 64,
        );
        expect(res.succeeded, isTrue);
        expect(res.ttftMs, greaterThan(0));
        expect(res.totalLatencyMs, greaterThanOrEqualTo(res.ttftMs));
        expect(res.outputTokens, 6);
        expect((res as LocalInferenceResult).generatedText, 'Hello world!');
        expect(res.promptTokens, 20);
        expect(res.disqualified, isFalse);

        // Second generate reuses loaded session instead of reloading model.
        await backend.generate(prompt: 'Again', contextTokens: 16, outputTokens: 16);
        expect(session.loadCalls, 1);
        expect(session.generateCalls, 2);

        await backend.dispose();
        expect(session.disposeCalls, 1);
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test('falls back to countTokens when runtime usage is null (e.g. LiteRT-LM)', () async {
      final dir = await Directory.systemTemp.createTemp('auraf_m3_litert_');
      try {
        final candidate = LocalModelCatalog.smokeCandidates().last;
        final modelFile = File('${dir.path}/${candidate.fileName}');
        await modelFile.writeAsString('dummy');

        final session = _ScriptedSession(
          runtime: candidate.runtime,
          reportedPromptTokens: null,
          reportedCompletionTokens: null,
          tokenizeFallbackCount: 9,
        );
        final backend = LocalRuntimeInferenceBackend(
          candidate: candidate,
          driver: _FakeRuntimeDriver({candidate.candidateId: session}),
          searchDirs: <String>[dir.path],
        );
        final res = await backend.generate(
          prompt: 'Hi',
          contextTokens: 32,
          outputTokens: 64,
        );
        expect(res.succeeded, isTrue);
        expect(res.outputTokens, 9);
        expect(res.promptTokens, 9);
        await backend.dispose();
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test('disqualifies cleanly on missing file, OOM, and timeout', () async {
      final missingBackend = LocalRuntimeInferenceBackend(
        candidate: LocalModelCatalog.smokeCandidates().first,
        driver: _FakeRuntimeDriver({}),
        searchDirs: const <String>['/nonexistent/auraf/path'],
      );
      final missingRes = await missingBackend.generate(
        prompt: 'Hi',
        contextTokens: 16,
        outputTokens: 16,
      );
      expect(missingRes.succeeded, isFalse);
      expect(missingRes.disqualified, isTrue);
      expect(missingRes.disqualificationTag, 'model_missing');

      final dir = await Directory.systemTemp.createTemp('auraf_m3_fail_');
      try {
        final cand = LocalModelCatalog.smokeCandidates().first;
        await File('${dir.path}/${cand.fileName}').writeAsString('x');

        final oomSession = _ScriptedSession(
          runtime: cand.runtime,
          loadError: const LocalRuntimeException(
            LocalFailureKind.oom,
            'Out of memory allocating KV cache',
          ),
        );
        final oomBackend = LocalRuntimeInferenceBackend(
          candidate: cand,
          driver: _FakeRuntimeDriver({'oom': oomSession}),
          searchDirs: <String>[dir.path],
        );
        final oomRes = await oomBackend.generate(
          prompt: 'Hi',
          contextTokens: 16,
          outputTokens: 16,
        );
        expect(oomRes.disqualified, isTrue);
        expect(oomRes.disqualificationTag, 'oom');

        final errSession = _ScriptedSession(
          runtime: cand.runtime,
          tokensToEmit: const <String>['partial'],
          streamError: const LocalRuntimeException(
            LocalFailureKind.inferenceError,
            'decode crashed',
          ),
        );
        final errBackend = LocalRuntimeInferenceBackend(
          candidate: cand,
          driver: _FakeRuntimeDriver({'err': errSession}),
          searchDirs: <String>[dir.path],
        );
        final errRes = await errBackend.generate(
          prompt: 'Hi',
          contextTokens: 16,
          outputTokens: 16,
        );
        expect(errRes.disqualified, isTrue);
        expect(errRes.disqualificationTag, 'inference_error');

        final slowSession = _ScriptedSession(
          runtime: cand.runtime,
          hangOnGenerate: true,
        );
        final timeoutBackend = LocalRuntimeInferenceBackend(
          candidate: cand,
          driver: _FakeRuntimeDriver({'slow': slowSession}),
          searchDirs: <String>[dir.path],
          timeout: const Duration(milliseconds: 30),
        );
        final timeoutRes = await timeoutBackend.generate(
          prompt: 'Hi',
          contextTokens: 16,
          outputTokens: 16,
        );
        expect(timeoutRes.disqualified, isTrue);
        expect(timeoutRes.disqualificationTag, 'timeout');
        expect(slowSession.cancelCalls, 1);
        expect(slowSession.disposeCalls, 1);
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });

  group('M3LocalBenchmarkRunner & M3RawExporter', () {
    test('runs candidates, handles thermal/missing disqualifications, and exports 18-col CSV', () async {
      final dir = await Directory.systemTemp.createTemp('auraf_m3_runner_');
      try {
        final llamaCand = LocalModelCatalog.smokeCandidates()[0];
        final litertCand = LocalModelCatalog.smokeCandidates()[2];
        final missingCand = LocalModelCatalog.smokeCandidates()[1];

        await File('${dir.path}/${llamaCand.fileName}').writeAsString('g');
        await File('${dir.path}/${litertCand.fileName}').writeAsString('l');

        final collector = DeviceStateCollector(
          source: FakeTelemetrySource(reading: () => fakeReading(tempC: 31.5, rssMb: 320)),
        );
        final s1 = _ScriptedSession(
          runtime: llamaCand.runtime,
          reportedCompletionTokens: 15,
          chunkDelay: const Duration(milliseconds: 10),
        );
        final s2 = _ScriptedSession(
          runtime: litertCand.runtime,
          reportedCompletionTokens: 20,
          chunkDelay: const Duration(milliseconds: 4),
        );
        final driver = _FakeRuntimeDriver({'c1': s1, 'c2': s2});

        final prompts = <M3EvalPrompt>[
          const M3EvalPrompt(
            promptId: 'p1',
            category: 'qa',
            promptText: 'Prompt 1',
            expectedResponseTokens: 32,
            targetTokens: 128,
            referenceAnswer: 'Hello world!',
          ),
        ];

        final runner = M3LocalBenchmarkRunner(
          collector: collector,
          driver: driver,
          candidates: <LocalModelCandidate>[llamaCand, missingCand, litertCand],
          prompts: prompts,
          config: M3LocalBenchmarkConfig(
            repetitions: 1,
            interRunGap: Duration.zero,
            searchDirs: <String>[dir.path],
          ),
        );

        final raw = await runner.runAll();
        expect(raw, hasLength(3));
        expect(s1.disposeCalls, greaterThanOrEqualTo(1));
        expect(s2.disposeCalls, greaterThanOrEqualTo(1));

        final summary = M3RawExporter.aggregateLocalCandidates(
          raw,
          qualityScoresByCandidate: {
            llamaCand.candidateId: 0.80,
            litertCand.candidateId: 0.90,
          },
        );
        expect(summary, hasLength(3));
        // Qualified higher-TPS & higher-quality candidate ranks above disqualified.
        expect(summary.first.candidateId, litertCand.candidateId);
        expect(summary.last.disqualified, isTrue);
        expect(summary.last.weightedScore, 0.0);

        final rankedCsv = M3RawExporter.toRankedCsv(summary);
        final lines = rankedCsv.trim().split('\n');
        expect(lines.first, M3CandidateSummaryRow.rankedCsvHeader);
        expect(lines.first.split(',').length, 18);
        expect(lines, hasLength(4));
        for (final row in lines.skip(1)) {
          expect(row.split(',').length, 18);
        }

        final jsonl = M3RawExporter.toJsonLines(raw).trim().split('\n');
        expect(jsonl, hasLength(3));
        final firstObj = jsonDecode(jsonl.first) as Map<String, Object?>;
        expect(firstObj['response_text'], 'Hello world!');

        // Single-line CSV guarantee even when response_text contains newlines.
        final multiline = M3RawExporter.toRawCsv([
          M3RawRunEntry(
            candidateId: 'c1',
            promptId: 'p1',
            repetition: 1,
            runtime: LocalRuntimeEngine.liteRtLm,
            modelId: 'm1',
            quantization: 'int4',
            deviceModel: 'test',
            ttftMs: 10,
            totalLatencyMs: 20,
            tokensPerSec: 15,
            peakMemoryMb: 100,
            energyMah: 0.1,
            tempCelsius: 30,
            promptTokens: 8,
            outputTokens: 4,
            responseText: 'line1\nline2, "quoted"',
            succeeded: true,
            disqualified: false,
          ),
        ]).trim().split('\n');
        expect(multiline, hasLength(2));
        expect(multiline[1], contains(r'line1\nline2'));
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });
}
