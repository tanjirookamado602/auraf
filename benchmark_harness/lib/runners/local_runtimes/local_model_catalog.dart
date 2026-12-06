import 'dart:io';

/// On-device inference runtimes evaluated in AURAF Milestone 3.
enum LocalRuntimeEngine {
  llamaCpp('llamacpp'),
  liteRtLm('litert_lm');

  const LocalRuntimeEngine(this.wireName);

  final String wireName;

  static LocalRuntimeEngine parse(String value) => switch (value) {
        'llamacpp' || 'llama.cpp' || 'llamaCpp' => LocalRuntimeEngine.llamaCpp,
        'litert_lm' || 'litert-lm' || 'liteRtLm' => LocalRuntimeEngine.liteRtLm,
        _ => throw FormatException('Unknown local runtime: $value'),
      };
}

/// Supported weight quantization schemes across llama.cpp and LiteRT-LM.
enum QuantizationScheme {
  q4KM('q4_k_m'),
  q8_0('q8_0'),
  int4('int4'),
  int8('int8');

  const QuantizationScheme(this.wireName);

  final String wireName;
}

/// Execution accelerator target requested from the native runtime.
enum LocalComputeTarget {
  auto('auto'),
  cpu('cpu'),
  gpu('gpu'),
  npu('npu');

  const LocalComputeTarget(this.wireName);

  final String wireName;

  static LocalComputeTarget? tryParse(String? value) => switch (value?.trim()) {
        'auto' => LocalComputeTarget.auto,
        'cpu' => LocalComputeTarget.cpu,
        'gpu' => LocalComputeTarget.gpu,
        'npu' => LocalComputeTarget.npu,
        _ => null,
      };
}

/// Specification of one (model, quantization, runtime) candidate for M3 tryouts.
class LocalModelCandidate {
  const LocalModelCandidate({
    required this.candidateId,
    required this.modelId,
    required this.runtime,
    required this.quantization,
    required this.fileName,
    required this.parameterClass,
    this.contextSize = 2048,
    this.threadCount = 4,
    this.computeDevice = LocalComputeTarget.cpu,
    this.expectedMemoryMb = 1500,
    this.downloadHint,
  });

  final String candidateId;
  final String modelId;
  final LocalRuntimeEngine runtime;
  final QuantizationScheme quantization;
  final String fileName;
  final String parameterClass;
  final int contextSize;
  final int threadCount;
  final LocalComputeTarget computeDevice;
  final int expectedMemoryMb;
  final String? downloadHint;

  LocalModelCandidate copyWith({LocalComputeTarget? computeDevice}) =>
      LocalModelCandidate(
        candidateId: candidateId,
        modelId: modelId,
        runtime: runtime,
        quantization: quantization,
        fileName: fileName,
        parameterClass: parameterClass,
        contextSize: contextSize,
        threadCount: threadCount,
        computeDevice: computeDevice ?? this.computeDevice,
        expectedMemoryMb: expectedMemoryMb,
        downloadHint: downloadHint,
      );
}

/// Standard candidate catalog and on-device file resolver for M3 tryouts.
class LocalModelCatalog {
  LocalModelCatalog._();

  static const String envModelDir = String.fromEnvironment('AURAF_MODEL_DIR');

  static const List<String> defaultAndroidSearchDirs = <String>[
    '/data/local/tmp/auraf_models',
    '/sdcard/Download/auraf_models',
    '/storage/emulated/0/Download/auraf_models',
    '/sdcard/Android/data/com.auraf.benchmark/files/models',
    '/storage/emulated/0/Android/data/com.auraf.benchmark/files/models',
  ];

  /// Full verified public Hugging Face M3 lineup:
  /// 4 SLM families (1B-3.8B) x 2 quantizations on llama.cpp (.gguf), plus
  /// verified public LiteRT-LM (.litertlm) models for direct runtime comparison.
  static List<LocalModelCandidate> fullTryoutCandidates() =>
      const <LocalModelCandidate>[
        // --- llama.cpp (.gguf): 4 families x 2 quantizations (4-bit & 8-bit) ---
        LocalModelCandidate(
          candidateId: 'llama3_2_1b_q4_llamacpp',
          modelId: 'llama-3.2-1b-instruct',
          runtime: LocalRuntimeEngine.llamaCpp,
          quantization: QuantizationScheme.q4KM,
          fileName: 'Llama-3.2-1B-Instruct-Q4_K_M.gguf',
          parameterClass: '1B',
          expectedMemoryMb: 1100,
          downloadHint:
              'https://huggingface.co/bartowski/Llama-3.2-1B-Instruct-GGUF/resolve/main/Llama-3.2-1B-Instruct-Q4_K_M.gguf',
        ),
        LocalModelCandidate(
          candidateId: 'llama3_2_1b_q8_llamacpp',
          modelId: 'llama-3.2-1b-instruct',
          runtime: LocalRuntimeEngine.llamaCpp,
          quantization: QuantizationScheme.q8_0,
          fileName: 'Llama-3.2-1B-Instruct-Q8_0.gguf',
          parameterClass: '1B',
          expectedMemoryMb: 1700,
          downloadHint:
              'https://huggingface.co/bartowski/Llama-3.2-1B-Instruct-GGUF/resolve/main/Llama-3.2-1B-Instruct-Q8_0.gguf',
        ),
        LocalModelCandidate(
          candidateId: 'qwen2_5_1_5b_q4_llamacpp',
          modelId: 'qwen2.5-1.5b-instruct',
          runtime: LocalRuntimeEngine.llamaCpp,
          quantization: QuantizationScheme.q4KM,
          fileName: 'qwen2.5-1.5b-instruct-q4_k_m.gguf',
          parameterClass: '1.5B',
          expectedMemoryMb: 1350,
          downloadHint:
              'https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf',
        ),
        LocalModelCandidate(
          candidateId: 'qwen2_5_1_5b_q8_llamacpp',
          modelId: 'qwen2.5-1.5b-instruct',
          runtime: LocalRuntimeEngine.llamaCpp,
          quantization: QuantizationScheme.q8_0,
          fileName: 'qwen2.5-1.5b-instruct-q8_0.gguf',
          parameterClass: '1.5B',
          expectedMemoryMb: 2150,
          downloadHint:
              'https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q8_0.gguf',
        ),
        LocalModelCandidate(
          candidateId: 'gemma2_2b_q4_llamacpp',
          modelId: 'gemma-2-2b-it',
          runtime: LocalRuntimeEngine.llamaCpp,
          quantization: QuantizationScheme.q4KM,
          fileName: 'gemma-2-2b-it-Q4_K_M.gguf',
          parameterClass: '2B',
          expectedMemoryMb: 1950,
          downloadHint:
              'https://huggingface.co/bartowski/gemma-2-2b-it-GGUF/resolve/main/gemma-2-2b-it-Q4_K_M.gguf',
        ),
        LocalModelCandidate(
          candidateId: 'gemma2_2b_q8_llamacpp',
          modelId: 'gemma-2-2b-it',
          runtime: LocalRuntimeEngine.llamaCpp,
          quantization: QuantizationScheme.q8_0,
          fileName: 'gemma-2-2b-it-Q8_0.gguf',
          parameterClass: '2B',
          expectedMemoryMb: 3100,
          downloadHint:
              'https://huggingface.co/bartowski/gemma-2-2b-it-GGUF/resolve/main/gemma-2-2b-it-Q8_0.gguf',
        ),
        LocalModelCandidate(
          candidateId: 'phi3_5_mini_q4_llamacpp',
          modelId: 'phi-3.5-mini-instruct',
          runtime: LocalRuntimeEngine.llamaCpp,
          quantization: QuantizationScheme.q4KM,
          fileName: 'Phi-3.5-mini-instruct-Q4_K_M.gguf',
          parameterClass: '3.8B',
          expectedMemoryMb: 2800,
          downloadHint:
              'https://huggingface.co/bartowski/Phi-3.5-mini-instruct-GGUF/resolve/main/Phi-3.5-mini-instruct-Q4_K_M.gguf',
        ),
        LocalModelCandidate(
          candidateId: 'phi3_5_mini_q8_llamacpp',
          modelId: 'phi-3.5-mini-instruct',
          runtime: LocalRuntimeEngine.llamaCpp,
          quantization: QuantizationScheme.q8_0,
          fileName: 'Phi-3.5-mini-instruct-Q8_0.gguf',
          parameterClass: '3.8B',
          expectedMemoryMb: 4400,
          downloadHint:
              'https://huggingface.co/bartowski/Phi-3.5-mini-instruct-GGUF/resolve/main/Phi-3.5-mini-instruct-Q8_0.gguf',
        ),

        // --- LiteRT-LM (.litertlm): verified public litert-community bundles ---
        LocalModelCandidate(
          candidateId: 'qwen2_5_1_5b_q8_litert',
          modelId: 'qwen2.5-1.5b-instruct',
          runtime: LocalRuntimeEngine.liteRtLm,
          quantization: QuantizationScheme.int8,
          fileName: 'Qwen2.5-1.5B-Instruct_multi-prefill-seq_q8_ekv4096.litertlm',
          parameterClass: '1.5B',
          computeDevice: LocalComputeTarget.cpu,
          expectedMemoryMb: 2400,
          downloadHint:
              'https://huggingface.co/litert-community/Qwen2.5-1.5B-Instruct/resolve/main/Qwen2.5-1.5B-Instruct_multi-prefill-seq_q8_ekv4096.litertlm',
        ),
        LocalModelCandidate(
          candidateId: 'lfm3_1_7b_int4_litert',
          modelId: 'lfm3-1.7b',
          runtime: LocalRuntimeEngine.liteRtLm,
          quantization: QuantizationScheme.int4,
          fileName: 'LFM3-1.7B_mixed_int4_ekv2048.litertlm',
          parameterClass: '1.7B',
          computeDevice: LocalComputeTarget.cpu,
          expectedMemoryMb: 1900,
          downloadHint:
              'https://huggingface.co/litert-community/LFM3-1.7B-LiteRT/resolve/main/LFM3-1.7B_mixed_int4_ekv2048.litertlm',
        ),
        LocalModelCandidate(
          candidateId: 'lfm3_1_7b_int8_litert',
          modelId: 'lfm3-1.7b',
          runtime: LocalRuntimeEngine.liteRtLm,
          quantization: QuantizationScheme.int8,
          fileName: 'LFM3-1.7B_int8_ekv2048.litertlm',
          parameterClass: '1.7B',
          computeDevice: LocalComputeTarget.cpu,
          expectedMemoryMb: 2300,
          downloadHint:
              'https://huggingface.co/litert-community/LFM3-1.7B-LiteRT/resolve/main/LFM3-1.7B_int8_ekv2048.litertlm',
        ),
        LocalModelCandidate(
          candidateId: 'gemma4_e2b_int4_litert',
          modelId: 'gemma-4-e2b-it',
          runtime: LocalRuntimeEngine.liteRtLm,
          quantization: QuantizationScheme.int4,
          fileName: 'gemma-4-E2B-it.litertlm',
          parameterClass: '2B',
          computeDevice: LocalComputeTarget.cpu,
          expectedMemoryMb: 2900,
          downloadHint:
              'https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm/resolve/main/gemma-4-E2B-it.litertlm',
        ),
        LocalModelCandidate(
          candidateId: 'phi4_mini_int8_litert',
          modelId: 'phi-4-mini-instruct',
          runtime: LocalRuntimeEngine.liteRtLm,
          quantization: QuantizationScheme.int8,
          fileName: 'Phi-4-mini-instruct_multi-prefill-seq_q8_ekv4096.litertlm',
          parameterClass: '3.8B',
          computeDevice: LocalComputeTarget.cpu,
          expectedMemoryMb: 4400,
          downloadHint:
              'https://huggingface.co/litert-community/Phi-4-mini-instruct/resolve/main/Phi-4-mini-instruct_multi-prefill-seq_q8_ekv4096.litertlm',
        ),
      ];

  /// Compact models already available locally for fast runtime smoke tests.
  static List<LocalModelCandidate> smokeCandidates() =>
      const <LocalModelCandidate>[
        LocalModelCandidate(
          candidateId: 'smollm2_135m_q4_llamacpp',
          modelId: 'smollm2-135m-instruct',
          runtime: LocalRuntimeEngine.llamaCpp,
          quantization: QuantizationScheme.q4KM,
          fileName: 'smollm2-135m-q4_k_m.gguf',
          parameterClass: '0.135B',
          contextSize: 1024,
          expectedMemoryMb: 220,
        ),
        LocalModelCandidate(
          candidateId: 'smollm2_135m_q8_llamacpp',
          modelId: 'smollm2-135m-instruct',
          runtime: LocalRuntimeEngine.llamaCpp,
          quantization: QuantizationScheme.q8_0,
          fileName: 'smollm2-135m-q8_0.gguf',
          parameterClass: '0.135B',
          contextSize: 1024,
          expectedMemoryMb: 280,
        ),
        LocalModelCandidate(
          candidateId: 'qwen3_0_6b_int4_litert',
          modelId: 'qwen3-0.6b',
          runtime: LocalRuntimeEngine.liteRtLm,
          quantization: QuantizationScheme.int4,
          fileName: 'Qwen3-0.6B.litertlm',
          parameterClass: '0.6B',
          contextSize: 1024,
          computeDevice: LocalComputeTarget.cpu,
          expectedMemoryMb: 750,
        ),
      ];

  /// Selects a named suite (`smoke` or `full`), or filters by comma-separated ids.
  static List<LocalModelCandidate> selectSuite({
    String suite = 'full',
    List<String>? onlyCandidateIds,
  }) {
    final pool = suite == 'smoke'
        ? smokeCandidates()
        : <LocalModelCandidate>[
            ...fullTryoutCandidates(),
            ...smokeCandidates(),
          ];
    if (onlyCandidateIds == null || onlyCandidateIds.isEmpty) {
      return suite == 'smoke' ? smokeCandidates() : fullTryoutCandidates();
    }
    final wanted = onlyCandidateIds.map((id) => id.trim()).toSet();
    return pool.where((c) => wanted.contains(c.candidateId)).toList();
  }

  /// Resolves [candidate.fileName] from [searchDirs], `AURAF_MODEL_DIR`, or
  /// standard Android storage directories. Returns `null` when missing.
  static Future<String?> resolveModelPath(
    LocalModelCandidate candidate, {
    List<String> searchDirs = const <String>[],
  }) async {
    final dirs = <String>[
      if (envModelDir.trim().isNotEmpty) envModelDir.trim(),
      ...searchDirs,
      ...defaultAndroidSearchDirs,
    ];
    for (final dir in dirs) {
      final normalizedDir =
          dir.endsWith('/') ? dir.substring(0, dir.length - 1) : dir;
      final path = '$normalizedDir/${candidate.fileName}';
      final file = File(path);
      if (await file.exists()) {
        return file.path;
      }
    }
    return null;
  }
}
