import 'dart:async';

import '../../src/benchmark/inference_backends.dart';
import 'local_model_catalog.dart';
import 'local_runtime_driver.dart';

/// Extended inference result capturing raw output text and M3 failure flags
/// while remaining assignment-compatible with M2's [InferenceBackend].
class LocalInferenceResult extends InferenceResult {
  const LocalInferenceResult({
    required super.ttftMs,
    required super.totalLatencyMs,
    required super.outputTokens,
    required super.succeeded,
    super.failureReason,
    required this.generatedText,
    this.promptTokens = 0,
    this.disqualified = false,
    this.disqualificationTag,
    this.runtimeBackendName,
  });

  final String generatedText;
  final int promptTokens;
  final bool disqualified;
  final String? disqualificationTag;
  final String? runtimeBackendName;
}

/// Real on-device runtime backend implementing M2's [InferenceBackend] for
/// either `llama.cpp` (`.gguf`) or `LiteRT-LM` (`.litertlm`).
class LocalRuntimeInferenceBackend implements InferenceBackend {
  LocalRuntimeInferenceBackend({
    required this.candidate,
    required this.driver,
    this.searchDirs = const <String>[],
    this.explicitModelPath,
    this.temperature = 0.0,
    this.timeout = const Duration(seconds: 60),
  });

  final LocalModelCandidate candidate;
  final LocalRuntimeDriver driver;
  final List<String> searchDirs;
  final String? explicitModelPath;
  final double temperature;
  final Duration timeout;

  LocalRuntimeSession? _session;
  String? _resolvedPath;
  String? _backendName;

  String? get resolvedModelPath => _resolvedPath;
  String? get runtimeBackendName => _backendName;

  /// Resolves the model file path and loads the native session once so repeated
  /// prompts can benchmark pure inference without re-loading weights each turn.
  Future<void> ensureLoaded() async {
    if (_session != null) return;
    final path = explicitModelPath ??
        await LocalModelCatalog.resolveModelPath(
          candidate,
          searchDirs: searchDirs,
        );
    if (path == null) {
      throw LocalRuntimeException(
        LocalFailureKind.modelMissing,
        'Model file not found on device: ${candidate.fileName}',
      );
    }
    _resolvedPath = path;
    final session = driver.createSession(candidate.runtime);
    try {
      await session.load(candidate, path);
      _backendName = await session.getBackendName();
      _session = session;
    } catch (_) {
      await session.dispose();
      rethrow;
    }
  }

  @override
  Future<LocalInferenceResult> generate({
    required String prompt,
    required int contextTokens,
    required int outputTokens,
  }) async {
    final clock = Stopwatch()..start();
    try {
      await ensureLoaded();
      final session = _session!;

      final buffer = StringBuffer();
      double? ttftMs;
      int? reportedPromptTokens;
      int? reportedCompletionTokens;
      var nonEmptyChunkCount = 0;

      await for (final chunk in session
          .generateStream(
            prompt: prompt,
            maxTokens: outputTokens,
            temperature: temperature,
          )
          .timeout(timeout)) {
        if (chunk.text.isNotEmpty) {
          ttftMs ??= clock.elapsedMicroseconds / 1000.0;
          buffer.write(chunk.text);
          nonEmptyChunkCount++;
        }
        if (chunk.promptTokens != null) {
          reportedPromptTokens = chunk.promptTokens;
        }
        if (chunk.completionTokens != null) {
          reportedCompletionTokens = chunk.completionTokens;
        }
      }

      final totalLatencyMs = clock.elapsedMicroseconds / 1000.0;
      final generated = buffer.toString();
      final promptToks =
          reportedPromptTokens ?? await session.countTokens(prompt) ?? contextTokens;
      var outToks = reportedCompletionTokens ?? 0;
      if (outToks <= 0 && generated.isNotEmpty) {
        outToks = await session.countTokens(generated) ?? nonEmptyChunkCount;
      }

      return LocalInferenceResult(
        ttftMs: ttftMs ?? totalLatencyMs,
        totalLatencyMs: totalLatencyMs,
        outputTokens: outToks,
        succeeded: generated.isNotEmpty || outToks > 0,
        failureReason:
            (generated.isEmpty && outToks == 0) ? 'empty_output' : null,
        generatedText: generated,
        promptTokens: promptToks,
        disqualified: false,
        runtimeBackendName: _backendName ?? candidate.runtime.wireName,
      );
    } on TimeoutException catch (e) {
      _session?.cancel();
      await dispose();
      final elapsed = clock.elapsedMicroseconds / 1000.0;
      return LocalInferenceResult(
        ttftMs: elapsed,
        totalLatencyMs: elapsed,
        outputTokens: 0,
        succeeded: false,
        failureReason: 'timeout after ${timeout.inSeconds}s ($e)',
        generatedText: '',
        disqualified: true,
        disqualificationTag: 'timeout',
        runtimeBackendName: _backendName ?? candidate.runtime.wireName,
      );
    } on LocalRuntimeException catch (e) {
      final elapsed = clock.elapsedMicroseconds / 1000.0;
      return LocalInferenceResult(
        ttftMs: elapsed,
        totalLatencyMs: elapsed,
        outputTokens: 0,
        succeeded: false,
        failureReason: e.toString(),
        generatedText: '',
        disqualified: true,
        disqualificationTag: e.tag,
        runtimeBackendName: _backendName ?? candidate.runtime.wireName,
      );
    } catch (e) {
      final elapsed = clock.elapsedMicroseconds / 1000.0;
      final lower = '$e'.toLowerCase();
      final isOom = lower.contains('memory') || lower.contains('oom');
      return LocalInferenceResult(
        ttftMs: elapsed,
        totalLatencyMs: elapsed,
        outputTokens: 0,
        succeeded: false,
        failureReason: '$e',
        generatedText: '',
        disqualified: true,
        disqualificationTag: isOom ? 'oom' : 'inference_error',
        runtimeBackendName: _backendName ?? candidate.runtime.wireName,
      );
    }
  }

  Future<void> dispose() async {
    final s = _session;
    _session = null;
    if (s != null) {
      await s.dispose();
    }
  }
}
