import 'dart:convert';
import 'dart:math' as math;

import 'local_model_catalog.dart';

/// Raw per-prompt execution record emitted by the M3 local runner.
///
/// Consumed directly by Hammas's reference-based quality scorer and weighted
/// ranking script (`docs/AURAF_MILESTONES_2_3_4.md` §4.3).
class M3RawRunEntry {
  const M3RawRunEntry({
    required this.candidateId,
    required this.promptId,
    required this.repetition,
    required this.runtime,
    required this.modelId,
    required this.quantization,
    required this.deviceModel,
    required this.ttftMs,
    required this.totalLatencyMs,
    required this.tokensPerSec,
    required this.peakMemoryMb,
    required this.energyMah,
    required this.tempCelsius,
    required this.promptTokens,
    required this.outputTokens,
    required this.responseText,
    required this.succeeded,
    required this.disqualified,
    this.notes = '',
  });

  final String candidateId;
  final String promptId;
  final int repetition;
  final LocalRuntimeEngine runtime;
  final String modelId;
  final String quantization;
  final String deviceModel;
  final double ttftMs;
  final double totalLatencyMs;
  final double tokensPerSec;
  final double peakMemoryMb;
  final double energyMah;
  final double tempCelsius;
  final int promptTokens;
  final int outputTokens;
  final String responseText;
  final bool succeeded;
  final bool disqualified;
  final String notes;

  static const String csvHeader =
      'candidate_id,prompt_id,repetition,placement,runtime_or_provider,model_id,'
      'quantization,device_model,ttft_ms,total_latency_ms,tokens_per_sec,'
      'peak_memory_mb,energy_mah,temp_celsius,prompt_tokens,output_tokens,'
      'succeeded,disqualified,response_text,notes';

  static String _csvEscape(String value) {
    final cleaned = value.replaceAll('\r', ' ').replaceAll('\n', r'\n');
    if (cleaned.contains(',') || cleaned.contains('"')) {
      return '"${cleaned.replaceAll('"', '""')}"';
    }
    return cleaned;
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'candidate_id': candidateId,
        'prompt_id': promptId,
        'repetition': repetition,
        'placement': 'device',
        'runtime_or_provider': runtime.wireName,
        'model_id': modelId,
        'quantization': quantization,
        'device_model': deviceModel,
        'ttft_ms': ttftMs,
        'total_latency_ms': totalLatencyMs,
        'tokens_per_sec': tokensPerSec,
        'peak_memory_mb': peakMemoryMb,
        'energy_mah': energyMah,
        'temp_celsius': tempCelsius,
        'prompt_tokens': promptTokens,
        'output_tokens': outputTokens,
        'cost_usd': 0.0,
        'succeeded': succeeded,
        'disqualified': disqualified ? 1 : 0,
        'response_text': responseText,
        'notes': notes,
      };

  String toJsonLine() => jsonEncode(toJson());

  String toCsvRow() => <String>[
        _csvEscape(candidateId),
        _csvEscape(promptId),
        '$repetition',
        'device',
        _csvEscape(runtime.wireName),
        _csvEscape(modelId),
        _csvEscape(quantization),
        _csvEscape(deviceModel),
        ttftMs.toStringAsFixed(2),
        totalLatencyMs.toStringAsFixed(2),
        tokensPerSec.toStringAsFixed(3),
        peakMemoryMb.toStringAsFixed(2),
        energyMah.toStringAsFixed(6),
        tempCelsius.toStringAsFixed(2),
        '$promptTokens',
        '$outputTokens',
        '${succeeded ? 1 : 0}',
        '${disqualified ? 1 : 0}',
        _csvEscape(responseText),
        _csvEscape(notes),
      ].join(',');
}

/// Aggregated row matching the 18-column `ranked_comparison.csv` contract
/// (`docs/AURAF_MILESTONES_2_3_4.md` §4.3).
class M3CandidateSummaryRow {
  const M3CandidateSummaryRow({
    required this.rank,
    required this.candidateId,
    required this.runtimeOrProvider,
    required this.modelId,
    required this.quantization,
    required this.deviceModel,
    required this.promptsEvaluated,
    required this.meanTtftMs,
    required this.meanTokensPerSec,
    required this.peakMemoryMb,
    required this.meanEnergyMah,
    required this.peakTempCelsius,
    required this.meanQualityScore,
    required this.weightedScore,
    required this.disqualified,
    required this.notes,
  });

  final int rank;
  final String candidateId;
  final String runtimeOrProvider;
  final String modelId;
  final String quantization;
  final String deviceModel;
  final int promptsEvaluated;
  final double meanTtftMs;
  final double meanTokensPerSec;
  final double peakMemoryMb;
  final double meanEnergyMah;
  final double peakTempCelsius;
  final double meanQualityScore;
  final double weightedScore;
  final bool disqualified;
  final String notes;

  static const String rankedCsvHeader =
      'rank,candidate_id,placement,runtime_or_provider,model_id,quantization,'
      'device_model,prompts_evaluated,mean_ttft_ms,mean_tokens_per_sec,'
      'peak_memory_mb,mean_energy_mah,peak_temp_celsius,mean_cost_usd,'
      'mean_quality_score,weighted_score,disqualified,notes';

  static String _csvEscape(String value) {
    final safe = value.replaceAll('\r', ' ').replaceAll('\n', ' ');
    if (safe.contains(',') || safe.contains('"')) {
      return '"${safe.replaceAll('"', '""')}"';
    }
    return safe;
  }

  String toCsvRow() => <String>[
        '$rank',
        _csvEscape(candidateId),
        'device',
        _csvEscape(runtimeOrProvider),
        _csvEscape(modelId),
        _csvEscape(quantization),
        _csvEscape(deviceModel),
        '$promptsEvaluated',
        meanTtftMs.toStringAsFixed(2),
        meanTokensPerSec.toStringAsFixed(3),
        peakMemoryMb.toStringAsFixed(2),
        meanEnergyMah.toStringAsFixed(6),
        peakTempCelsius.toStringAsFixed(2),
        '0.000000',
        meanQualityScore.toStringAsFixed(4),
        weightedScore.toStringAsFixed(4),
        '${disqualified ? 1 : 0}',
        _csvEscape(notes),
      ].join(',');
}

/// Pure serialization & local pre-ranking utilities conforming to §4.2–4.3.
class M3RawExporter {
  M3RawExporter._();

  static String toRawCsv(List<M3RawRunEntry> entries) {
    final b = StringBuffer()..writeln(M3RawRunEntry.csvHeader);
    for (final e in entries) {
      b.writeln(e.toCsvRow());
    }
    return b.toString();
  }

  static String toJsonLines(List<M3RawRunEntry> entries) {
    final b = StringBuffer();
    for (final e in entries) {
      b.writeln(e.toJsonLine());
    }
    return b.toString();
  }

  /// Aggregates per-prompt runs by `candidateId`, applying the protocol §4.2
  /// device composite score with optional external [qualityScoresByCandidate]
  /// (defaults to `0.0` until Hammas's scorer runs).
  static List<M3CandidateSummaryRow> aggregateLocalCandidates(
    List<M3RawRunEntry> entries, {
    Map<String, double> qualityScoresByCandidate = const <String, double>{},
  }) {
    final grouped = <String, List<M3RawRunEntry>>{};
    for (final e in entries) {
      grouped.putIfAbsent(e.candidateId, () => <M3RawRunEntry>[]).add(e);
    }

    final drafts = <_DraftSummary>[];
    for (final group in grouped.values) {
      final first = group.first;
      final okRuns =
          group.where((r) => r.succeeded && !r.disqualified).toList();
      final anyDisqualified = group.any((r) => r.disqualified);
      final disqualified = anyDisqualified || okRuns.isEmpty;

      double meanOf(Iterable<double> xs) =>
          xs.isEmpty ? 0.0 : xs.reduce((a, b) => a + b) / xs.length;
      double maxOf(Iterable<double> xs) =>
          xs.isEmpty ? 0.0 : xs.reduce(math.max);

      final notesSet = group
          .map((r) => r.notes.trim())
          .where((n) => n.isNotEmpty)
          .toSet();

      drafts.add(
        _DraftSummary(
          candidateId: first.candidateId,
          runtime: first.runtime.wireName,
          modelId: first.modelId,
          quantization: first.quantization,
          deviceModel: first.deviceModel,
          promptsEvaluated: okRuns.length,
          meanTtftMs: meanOf(okRuns.map((r) => r.ttftMs)),
          meanTps: meanOf(okRuns.map((r) => r.tokensPerSec)),
          peakRamMb: maxOf(group.map((r) => r.peakMemoryMb)),
          meanEnergyMah: meanOf(okRuns.map((r) => r.energyMah)),
          peakTempC: maxOf(group.map((r) => r.tempCelsius)),
          quality: disqualified
              ? 0.0
              : (qualityScoresByCandidate[first.candidateId] ?? 0.0),
          disqualified: disqualified,
          notes: notesSet.join('; '),
        ),
      );
    }

    final qualified = drafts.where((d) => !d.disqualified).toList();
    const eps = 1e-9;

    double normBenefit(double v, Iterable<double> pool) {
      final minV = pool.reduce(math.min);
      final maxV = pool.reduce(math.max);
      return (v - minV) / ((maxV - minV) + eps);
    }

    double normCost(double v, Iterable<double> pool) {
      final minV = pool.reduce(math.min);
      final maxV = pool.reduce(math.max);
      return (maxV - v) / ((maxV - minV) + eps);
    }

    final scored = drafts.map((d) {
      if (d.disqualified || qualified.isEmpty) {
        return _ScoredDraft(d, 0.0);
      }
      final qNorm = normBenefit(d.quality, qualified.map((x) => x.quality));
      final tpsNorm = normBenefit(d.meanTps, qualified.map((x) => x.meanTps));
      final ttftNorm = normCost(d.meanTtftMs, qualified.map((x) => x.meanTtftMs));
      final ramNorm = normCost(d.peakRamMb, qualified.map((x) => x.peakRamMb));
      final energyNorm =
          normCost(d.meanEnergyMah, qualified.map((x) => x.meanEnergyMah));
      final score = 0.35 * qNorm +
          0.20 * tpsNorm +
          0.15 * ttftNorm +
          0.15 * ramNorm +
          0.15 * energyNorm;
      return _ScoredDraft(d, score);
    }).toList();

    scored.sort((a, b) {
      if (a.draft.disqualified != b.draft.disqualified) {
        return a.draft.disqualified ? 1 : -1;
      }
      final diff = (b.score - a.score).abs();
      if (diff > 0.005) {
        return b.score.compareTo(a.score);
      }
      final qCmp = b.draft.quality.compareTo(a.draft.quality);
      if (qCmp != 0) return qCmp;
      return a.draft.meanEnergyMah.compareTo(b.draft.meanEnergyMah);
    });

    return [
      for (var i = 0; i < scored.length; i++)
        M3CandidateSummaryRow(
          rank: i + 1,
          candidateId: scored[i].draft.candidateId,
          runtimeOrProvider: scored[i].draft.runtime,
          modelId: scored[i].draft.modelId,
          quantization: scored[i].draft.quantization,
          deviceModel: scored[i].draft.deviceModel,
          promptsEvaluated: scored[i].draft.promptsEvaluated,
          meanTtftMs: scored[i].draft.meanTtftMs,
          meanTokensPerSec: scored[i].draft.meanTps,
          peakMemoryMb: scored[i].draft.peakRamMb,
          meanEnergyMah: scored[i].draft.meanEnergyMah,
          peakTempCelsius: scored[i].draft.peakTempC,
          meanQualityScore: scored[i].draft.quality,
          weightedScore: scored[i].score,
          disqualified: scored[i].draft.disqualified,
          notes: scored[i].draft.notes,
        ),
    ];
  }

  static String toRankedCsv(List<M3CandidateSummaryRow> rows) {
    final b = StringBuffer()..writeln(M3CandidateSummaryRow.rankedCsvHeader);
    for (final r in rows) {
      b.writeln(r.toCsvRow());
    }
    return b.toString();
  }
}

class _DraftSummary {
  const _DraftSummary({
    required this.candidateId,
    required this.runtime,
    required this.modelId,
    required this.quantization,
    required this.deviceModel,
    required this.promptsEvaluated,
    required this.meanTtftMs,
    required this.meanTps,
    required this.peakRamMb,
    required this.meanEnergyMah,
    required this.peakTempC,
    required this.quality,
    required this.disqualified,
    required this.notes,
  });

  final String candidateId;
  final String runtime;
  final String modelId;
  final String quantization;
  final String deviceModel;
  final int promptsEvaluated;
  final double meanTtftMs;
  final double meanTps;
  final double peakRamMb;
  final double meanEnergyMah;
  final double peakTempC;
  final double quality;
  final bool disqualified;
  final String notes;
}

class _ScoredDraft {
  const _ScoredDraft(this.draft, this.score);
  final _DraftSummary draft;
  final double score;
}
