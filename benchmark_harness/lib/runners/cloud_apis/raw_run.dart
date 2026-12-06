import 'dart:convert';

/// Outcome of one (candidate, prompt, repetition) run.
///
/// The values match the `status` column of the shared M3 raw-run schema
/// (analysis/m3_m4_reports/README.md). Statuses marked "disqualifying" make
/// the ranking script set `disqualified = 1` for the whole candidate.
enum RunStatus {
  ok('ok'),
  httpError('http_error'),
  networkError('network_error'),

  /// No answer within the 60 s limit (disqualifying).
  timeout('timeout'),

  /// On-device only: out of memory (disqualifying).
  oom('oom'),

  /// On-device only: the model or runtime failed to load (disqualifying).
  loadFailed('load_failed'),

  /// Device temperature passed Θ_crit = 42 °C (disqualifying).
  thermalViolation('thermal_violation'),
  error('error');

  const RunStatus(this.wireName);
  final String wireName;
}

/// One row of `cloud_raw_runs.jsonl` / `local_raw_runs.jsonl`.
///
/// Cloud runs (this package) and local runs (Assad's
/// `runners/local_runtimes/`) use the same schema, so the quality scorer and
/// the ranking script treat both identically. Telemetry fields are null when
/// they were not measured (e.g. cloud runs from a laptop have no battery).
class RawRun {
  const RawRun({
    required this.placement,
    required this.runtimeOrProvider,
    required this.modelId,
    required this.quantization,
    required this.deviceModel,
    required this.promptId,
    required this.repetition,
    required this.status,
    required this.timestamp,
    this.error,
    this.ttftMs,
    this.totalLatencyMs,
    this.tokensPerSec,
    this.promptTokens,
    this.completionTokens,
    this.energyMah,
    this.peakMemoryMb,
    this.peakTempCelsius,
    this.costUsd,
    this.responseText = '',
  });

  /// `cloud` or `device`.
  final String placement;

  /// Provider id for cloud (`openai`, `gemini`, `anthropic`, `groq`,
  /// `openrouter`) or runtime for device (`llama.cpp`, `litert-lm`).
  final String runtimeOrProvider;
  final String modelId;

  /// `none` for cloud; `Q4_K_M`, `Q8_0`, `int4`, `int8` … on device.
  final String quantization;
  final String deviceModel;
  final String promptId;
  final int repetition;
  final RunStatus status;
  final String? error;

  /// Epoch milliseconds at dispatch.
  final int timestamp;
  final double? ttftMs;
  final double? totalLatencyMs;
  final double? tokensPerSec;
  final int? promptTokens;
  final int? completionTokens;
  final double? energyMah;
  final double? peakMemoryMb;
  final double? peakTempCelsius;
  final double? costUsd;
  final String responseText;

  /// `provider/model` for cloud, `runtime/model/quantization` on device.
  String get candidateId => quantization == 'none' || quantization.isEmpty
      ? '$runtimeOrProvider/$modelId'
      : '$runtimeOrProvider/$modelId/$quantization';

  static const List<String> columns = <String>[
    'candidate_id', 'placement', 'runtime_or_provider', 'model_id', 'quantization',
    'device_model', 'prompt_id', 'repetition', 'status', 'error', 'timestamp',
    'ttft_ms', 'total_latency_ms', 'tokens_per_sec', 'prompt_tokens',
    'completion_tokens', 'energy_mah', 'peak_memory_mb', 'peak_temp_celsius',
    'cost_usd', 'response_text',
  ];

  Map<String, Object?> toJson() => <String, Object?>{
        'candidate_id': candidateId,
        'placement': placement,
        'runtime_or_provider': runtimeOrProvider,
        'model_id': modelId,
        'quantization': quantization,
        'device_model': deviceModel,
        'prompt_id': promptId,
        'repetition': repetition,
        'status': status.wireName,
        'error': error,
        'timestamp': timestamp,
        'ttft_ms': ttftMs,
        'total_latency_ms': totalLatencyMs,
        'tokens_per_sec': tokensPerSec,
        'prompt_tokens': promptTokens,
        'completion_tokens': completionTokens,
        'energy_mah': energyMah,
        'peak_memory_mb': peakMemoryMb,
        'peak_temp_celsius': peakTempCelsius,
        'cost_usd': costUsd,
        'response_text': responseText,
      };

  String toJsonLine() => jsonEncode(toJson());
}
