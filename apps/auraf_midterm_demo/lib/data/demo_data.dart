import 'package:token_guard/token_guard.dart';

/// Sample provider preset for the interactive `token_guard` playground.
class DemoProviderPreset {
  const DemoProviderPreset({
    required this.label,
    required this.providerId,
    required this.modelId,
  });

  final String label;
  final String providerId;
  final String modelId;
}

const List<DemoProviderPreset> demoProviderPresets = <DemoProviderPreset>[
  DemoProviderPreset(
    label: 'OpenAI (gpt-4o-mini)',
    providerId: 'openai',
    modelId: 'gpt-4o-mini',
  ),
  DemoProviderPreset(
    label: 'Anthropic (claude-3-5-haiku)',
    providerId: 'anthropic',
    modelId: 'claude-3-5-haiku-latest',
  ),
  DemoProviderPreset(
    label: 'Gemini (gemini-2.5-flash)',
    providerId: 'gemini',
    modelId: 'gemini-2.5-flash',
  ),
  DemoProviderPreset(
    label: 'Groq (llama-3.1-8b-instant)',
    providerId: 'groq',
    modelId: 'llama-3.1-8b-instant',
  ),
];

/// Builds a realistic 16-turn conversation where early constraints matter so
/// `sliding_window` loses them while `head_tail` & `extractive_summary` keep them.
List<ChatMessage> buildDemoConversation() {
  return <ChatMessage>[
    const ChatMessage.system(
      'You are AURAF Assistant. Always answer concisely in bullet points and '
      'respect the user constraints established at the start of the session.',
    ),
    const ChatMessage.user(
      'Project constraint #1: Target phone is TECNO CH7n (8 GB RAM, Android 12). '
      'Project constraint #2: Maximum offline TTFT budget is 3000 ms, and '
      'selected runtime is llama.cpp with Q4_K_M quantization.',
    ),
    const ChatMessage.assistant(
      'Understood. I will keep all recommendations scoped to TECNO CH7n (8 GB '
      'RAM, Android 12), llama.cpp Q4_K_M, and a strict < 3000 ms TTFT budget.',
    ),
    const ChatMessage.user(
      'We tested LiteRT-LM 1.5B and 1.7B bundles on TECNO CH7n. CPU mode hit '
      'Android Low Memory Killer with :nocache, and Mali GPU timed out after '
      '60 seconds during shader prefill.',
    ),
    const ChatMessage.assistant(
      'Those failures confirm why llama.cpp is locked in as the primary '
      'on-device runtime for mid-range MediaTek Android devices.',
    ),
    const ChatMessage.user(
      'On vivo V2546 (Android 16, Snapdragon bengal, 7.4 GB RAM), Llama-3.2-1B '
      'Q4 ran at 7.84 tok/s using 1318 MB peak RAM, while Phi-3.5-mini Q8 OOMed.',
    ),
    const ChatMessage.assistant(
      'Cross-device telemetry shows 1B to 1.5B Q4 models fit comfortably on both '
      'MediaTek and Snapdragon devices without thermal throttling.',
    ),
    const ChatMessage.user(
      'Next we added token_guard in pure Dart with SlidingWindow, HeadTail, '
      'and ExtractiveSummary strategies plus ProviderPricingCatalog.',
    ),
    const ChatMessage.assistant(
      'Nice! Keeping token_guard pure Dart means zero Python server overhead '
      'and sub-millisecond deterministic context trimming on mobile.',
    ),
    const ChatMessage.user(
      'In our M4 live Cloud A/B evaluation across Groq, DeepSeek, and MiMo, '
      'token_guard achieved 2.80% mean estimation error and 100% budget compliance.',
    ),
    const ChatMessage.assistant(
      'It also reduced prompt tokens by 69.71% and input cost by 69.72% with '
      '0.000 quality drop compared to sending the full unguarded chat history.',
    ),
    const ChatMessage.user(
      'Wait, can you also remind me what our original target device, runtime, '
      'and TTFT budget were from the beginning of this chat?',
    ),
  ];
}

class M4GateMetric {
  const M4GateMetric({
    required this.name,
    required this.rule,
    required this.measured,
    required this.passed,
  });

  final String name;
  final String rule;
  final String measured;
  final bool passed;
}

const List<M4GateMetric> m4GateMetrics = <M4GateMetric>[
  M4GateMetric(
    name: 'Token Estimation Error',
    rule: 'mean |error| <= 5.0%',
    measured: '2.80%',
    passed: true,
  ),
  M4GateMetric(
    name: 'Budget Compliance',
    rule: '100% guarded prompts within budget',
    measured: '100.0%',
    passed: true,
  ),
  M4GateMetric(
    name: 'Token Savings',
    rule: '>= 40% fewer prompt tokens',
    measured: '69.71%',
    passed: true,
  ),
  M4GateMetric(
    name: 'USD Cost Savings',
    rule: '>= 40% lower input cost',
    measured: '69.72%',
    passed: true,
  ),
  M4GateMetric(
    name: 'Quality Retention',
    rule: 'mean quality drop <= 0.05',
    measured: '0.000 drop',
    passed: true,
  ),
];

class CompetitorRow {
  const CompetitorRow({
    required this.tool,
    required this.platform,
    required this.multiProviderCount,
    required this.trimming,
    required this.costEstimate,
    required this.offlineMobile,
  });

  final String tool;
  final String platform;
  final String multiProviderCount;
  final String trimming;
  final String costEstimate;
  final String offlineMobile;
}

const List<CompetitorRow> competitorRows = <CompetitorRow>[
  CompetitorRow(
    tool: 'AURAF token_guard (Ours)',
    platform: 'Pure Dart',
    multiProviderCount: 'Yes (2.80% err)',
    trimming: '3 strategies + clamp',
    costEstimate: 'Built-in USD',
    offlineMobile: 'Yes (< 1 ms)',
  ),
  CompetitorRow(
    tool: 'token_counter (pub.dev)',
    platform: 'Pure Dart',
    multiProviderCount: 'Heuristic / BPE',
    trimming: 'Flat string only',
    costEstimate: 'No',
    offlineMobile: 'Yes',
  ),
  CompetitorRow(
    tool: 'tiktoken (pub.dev)',
    platform: 'Pure Dart',
    multiProviderCount: 'OpenAI only',
    trimming: 'None',
    costEstimate: 'No',
    offlineMobile: 'Yes',
  ),
  CompetitorRow(
    tool: 'langchain_dart (pub.dev)',
    platform: 'Dart framework',
    multiProviderCount: 'Basic',
    trimming: 'Text splitters',
    costEstimate: 'No',
    offlineMobile: 'Heavy dep',
  ),
  CompetitorRow(
    tool: 'LangChain trim_messages',
    platform: 'Python',
    multiProviderCount: 'External counter',
    trimming: 'Turn dropping',
    costEstimate: 'No',
    offlineMobile: 'No (server)',
  ),
  CompetitorRow(
    tool: 'LiteLLM token_counter',
    platform: 'Python',
    multiProviderCount: 'Yes',
    trimming: 'None',
    costEstimate: 'Server-side',
    offlineMobile: 'No (server)',
  ),
  CompetitorRow(
    tool: 'LLMLingua / -2',
    platform: 'Python + PyTorch',
    multiProviderCount: 'Scorer model',
    trimming: 'ML token prune',
    costEstimate: 'No',
    offlineMobile: 'No (needs GPU)',
  ),
];

class M3WinnerEntry {
  const M3WinnerEntry({
    required this.pool,
    required this.candidate,
    required this.device,
    required this.quality,
    required this.ttftMs,
    required this.tokPerSec,
    required this.score,
    required this.badge,
  });

  final String pool;
  final String candidate;
  final String device;
  final String quality;
  final String ttftMs;
  final String tokPerSec;
  final String score;
  final String badge;
}

const List<M3WinnerEntry> m3LockedWinners = <M3WinnerEntry>[
  M3WinnerEntry(
    pool: 'On-Device',
    candidate: 'llama3_2_1b_q4_llamacpp',
    device: 'TECNO CH7n (Android 12)',
    quality: '0.550',
    ttftMs: '1629 ms',
    tokPerSec: '7.2 tok/s',
    score: '0.567',
    badge: 'DEVICE WINNER',
  ),
  M3WinnerEntry(
    pool: 'On-Device',
    candidate: 'qwen2_5_1_5b_q4_llamacpp',
    device: 'TECNO CH7n (Android 12)',
    quality: '0.583',
    ttftMs: '2011 ms',
    tokPerSec: '6.6 tok/s',
    score: '0.546',
    badge: 'BEST QUALITY',
  ),
  M3WinnerEntry(
    pool: 'On-Device',
    candidate: 'llama3_2_1b_q8_llamacpp',
    device: 'TECNO CH7n (Android 12)',
    quality: '0.551',
    ttftMs: '1154 ms',
    tokPerSec: '4.8 tok/s',
    score: '0.170',
    badge: 'FASTEST TTFT',
  ),
  M3WinnerEntry(
    pool: 'Cloud #1',
    candidate: 'tokenharbor/deepseek-v4.1-flash:free',
    device: 'Cloud API',
    quality: '0.880',
    ttftMs: '1629 ms',
    tokPerSec: '1092.7 tok/s',
    score: '0.717',
    badge: 'CLOUD WINNER',
  ),
  M3WinnerEntry(
    pool: 'Cloud #2',
    candidate: 'tokenharbor/mimo-v2.6-flash:free',
    device: 'Cloud API',
    quality: '0.897',
    ttftMs: '2547 ms',
    tokPerSec: '16331.4 tok/s',
    score: '0.632',
    badge: 'CLOUD RUNNER-UP',
  ),
];
