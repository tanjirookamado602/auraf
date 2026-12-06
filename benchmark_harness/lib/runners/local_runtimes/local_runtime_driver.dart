import 'dart:async';

import 'package:llamadart/llamadart.dart';

import 'local_model_catalog.dart';

/// Single streamed output delta emitted during local inference.
class LocalTokenChunk {
  const LocalTokenChunk({
    required this.text,
    this.promptTokens,
    this.completionTokens,
    this.finishReason,
  });

  final String text;
  final int? promptTokens;
  final int? completionTokens;
  final String? finishReason;
}

/// Failure category raised during local model loading or generation.
enum LocalFailureKind {
  modelMissing,
  oom,
  loadFailed,
  timeout,
  thermalViolation,
  inferenceError,
}

/// Typed runtime exception so the M3 runner can disqualify cleanly without crashing.
class LocalRuntimeException implements Exception {
  const LocalRuntimeException(this.kind, this.message, [this.cause]);

  final LocalFailureKind kind;
  final String message;
  final Object? cause;

  String get tag => switch (kind) {
        LocalFailureKind.modelMissing => 'model_missing',
        LocalFailureKind.oom => 'oom',
        LocalFailureKind.loadFailed => 'load_failed',
        LocalFailureKind.timeout => 'timeout',
        LocalFailureKind.thermalViolation => 'thermal_violation',
        LocalFailureKind.inferenceError => 'inference_error',
      };

  @override
  String toString() => 'LocalRuntimeException($tag): $message';
}

/// Abstract session interface for an active on-device inference engine.
abstract interface class LocalRuntimeSession {
  Future<void> load(LocalModelCandidate candidate, String filePath);

  Stream<LocalTokenChunk> generateStream({
    required String prompt,
    required int maxTokens,
    double temperature = 0.0,
  });

  Future<int?> countTokens(String text);

  Future<String> getBackendName();

  void cancel();

  Future<void> dispose();
}

/// Factory creating isolated sessions for `llama.cpp` or `LiteRT-LM`.
abstract interface class LocalRuntimeDriver {
  LocalRuntimeSession createSession(LocalRuntimeEngine runtime);
}

/// Real native runtime driver backed by `llamadart` (`llama.cpp` + `LiteRT-LM`).
class LlamadartRuntimeDriver implements LocalRuntimeDriver {
  const LlamadartRuntimeDriver({this.liteRtCacheDir});

  final String? liteRtCacheDir;

  @override
  LocalRuntimeSession createSession(LocalRuntimeEngine runtime) =>
      _LlamadartRuntimeSession(runtime, liteRtCacheDir: liteRtCacheDir);
}

class _LlamadartRuntimeSession implements LocalRuntimeSession {
  _LlamadartRuntimeSession(this.runtime, {this.liteRtCacheDir});

  final LocalRuntimeEngine runtime;
  final String? liteRtCacheDir;
  LlamaEngine? _engine;
  bool _loaded = false;

  static ComputeDevice _mapDevice(LocalComputeTarget target) => switch (target) {
        LocalComputeTarget.auto => ComputeDevice.auto,
        LocalComputeTarget.cpu => ComputeDevice.cpu,
        LocalComputeTarget.gpu => ComputeDevice.gpu,
        LocalComputeTarget.npu => ComputeDevice.npu,
      };

  @override
  Future<void> load(LocalModelCandidate candidate, String filePath) async {
    await dispose();
    if (candidate.runtime != runtime) {
      throw LocalRuntimeException(
        LocalFailureKind.loadFailed,
        'Candidate ${candidate.candidateId} targets ${candidate.runtime.wireName}, '
        'but session was created for ${runtime.wireName}.',
      );
    }
    final engine = LlamaEngine(LlamaBackend());
    _engine = engine;
    try {
      final source = ModelSource.path(
        filePath,
        format: runtime == LocalRuntimeEngine.llamaCpp
            ? ModelFormat.gguf
            : ModelFormat.liteRtLm,
      );
      final params = switch (runtime) {
        LocalRuntimeEngine.llamaCpp => LlamaCppModelParams(
            contextSize: candidate.contextSize,
            numberOfThreads: candidate.threadCount,
            numberOfThreadsBatch: candidate.threadCount,
            device: _mapDevice(candidate.computeDevice),
            gpuLayers: candidate.computeDevice == LocalComputeTarget.cpu
                ? 0
                : ModelParams.maxGpuLayers,
            useMmap: true,
          ),
        LocalRuntimeEngine.liteRtLm => LiteRtLmModelParams(
            contextSize: candidate.contextSize,
            numberOfThreads: candidate.threadCount,
            device: _mapDevice(candidate.computeDevice),
            cacheDir: liteRtCacheDir,
          ),
      };

      await engine.setModel(LlamaModel(source), params: params);
      _loaded = true;
    } on LlamaException catch (e) {
      await dispose();
      final lower = e.message.toLowerCase();
      final isOom = lower.contains('memory') ||
          lower.contains('oom') ||
          lower.contains('alloc');
      throw LocalRuntimeException(
        isOom ? LocalFailureKind.oom : LocalFailureKind.loadFailed,
        e.message,
        e,
      );
    } catch (e) {
      await dispose();
      final lower = '$e'.toLowerCase();
      final isOom = lower.contains('memory') ||
          lower.contains('oom') ||
          lower.contains('alloc');
      throw LocalRuntimeException(
        isOom ? LocalFailureKind.oom : LocalFailureKind.loadFailed,
        '$e',
        e,
      );
    }
  }

  @override
  Stream<LocalTokenChunk> generateStream({
    required String prompt,
    required int maxTokens,
    double temperature = 0.0,
  }) async* {
    final engine = _engine;
    if (!_loaded || engine == null) {
      throw const LocalRuntimeException(
        LocalFailureKind.loadFailed,
        'Session used before model was loaded.',
      );
    }
    try {
      final stream = engine.create(
        <LlamaChatMessage>[
          LlamaChatMessage.fromText(
            role: LlamaChatRole.user,
            text: prompt,
          ),
        ],
        params: GenerationParams(
          maxTokens: maxTokens,
          temp: temperature,
          topK: temperature <= 0 ? 1 : 40,
          streamBatchTokenThreshold: 1,
          reusePromptPrefix: false,
        ),
        enableThinking: false,
      );

      await for (final chunk in stream) {
        final choice = chunk.choices.isNotEmpty ? chunk.choices.first : null;
        final text = choice?.delta.content ?? '';
        yield LocalTokenChunk(
          text: text,
          promptTokens: chunk.usage?.promptTokens,
          completionTokens: chunk.usage?.completionTokens,
          finishReason: choice?.finishReason,
        );
      }
    } on LlamaException catch (e) {
      final lower = e.message.toLowerCase();
      final isOom = lower.contains('memory') || lower.contains('oom');
      throw LocalRuntimeException(
        isOom ? LocalFailureKind.oom : LocalFailureKind.inferenceError,
        e.message,
        e,
      );
    }
  }

  @override
  Future<int?> countTokens(String text) async {
    final engine = _engine;
    if (!_loaded || engine == null) return null;
    try {
      return await engine.getTokenCount(text);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String> getBackendName() async {
    final engine = _engine;
    if (engine == null) return runtime.wireName;
    try {
      final caps = await engine.capabilities;
      return caps.backendName ?? runtime.wireName;
    } catch (_) {
      return runtime.wireName;
    }
  }

  @override
  void cancel() {
    _engine?.cancelGeneration();
  }

  @override
  Future<void> dispose() async {
    _loaded = false;
    final engine = _engine;
    _engine = null;
    if (engine != null) {
      await engine.dispose();
    }
  }
}
