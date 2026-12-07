import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'token_estimator.dart';

/// One observation for calibration: our estimate vs. the API's
/// `usage.prompt_tokens` for the same request.
@immutable
class TokenObservation {
  const TokenObservation({required this.estimated, required this.actual});

  final int estimated;
  final int actual;

  /// Signed relative error of the estimate, in percent.
  double get errorPct => actual == 0 ? 0 : (estimated - actual) / actual * 100;
}

/// Fits and checks a per-provider scale factor from live usage figures.
///
/// Protocol: fit on the validation split, report [meanAbsErrorPct] and
/// [maxAbsErrorPct] on the held-out test split (target ≤ 5 %).
abstract final class TokenCalibration {
  /// Median of `actual / estimated`: the scale that best centres the
  /// *per-request* relative error, which is what the ±5 % gate measures, and
  /// robust to a few outliers. (A least-squares fit is dominated by the
  /// longest prompts; see [fitScaleLeastSquares].)
  static double fitScale(List<TokenObservation> observations) {
    final ratios = <double>[
      for (final o in observations)
        if (o.estimated > 0 && o.actual > 0) o.actual / o.estimated,
    ]..sort();
    if (ratios.isEmpty) {
      throw ArgumentError(
          'need at least one observation with estimated > 0 and actual > 0');
    }
    final mid = ratios.length ~/ 2;
    return ratios.length.isOdd
        ? ratios[mid]
        : (ratios[mid - 1] + ratios[mid]) / 2;
  }

  /// Least-squares scale through the origin: argmin_k Σ (k·e − a)².
  static double fitScaleLeastSquares(List<TokenObservation> observations) {
    var num = 0.0;
    var den = 0.0;
    for (final o in observations) {
      num += o.estimated * o.actual;
      den += o.estimated * o.estimated;
    }
    if (den == 0) {
      throw ArgumentError('need at least one observation with estimated > 0');
    }
    return num / den;
  }

  static double meanAbsErrorPct(List<TokenObservation> observations) {
    if (observations.isEmpty) return 0;
    return observations.map((o) => o.errorPct.abs()).reduce((a, b) => a + b) /
        observations.length;
  }

  static double maxAbsErrorPct(List<TokenObservation> observations) =>
      observations.fold(0.0, (m, o) => math.max(m, o.errorPct.abs()));
}

/// Wraps an estimator and multiplies each provider's count by a fitted scale.
class CalibratedTokenEstimator extends TokenEstimator {
  CalibratedTokenEstimator(this.base, {Map<String, double> scales = const {}})
      : _scales = Map<String, double>.of(scales) {
    for (final entry in _scales.entries) {
      _checkScale(entry.key, entry.value);
    }
  }

  final TokenEstimator base;
  final Map<String, double> _scales;

  Map<String, double> get scales => Map.unmodifiable(_scales);

  /// Stores the scale fitted from [observations] for [providerId]. The
  /// observations must come from this estimator's *uncalibrated* base.
  double calibrate(String providerId, List<TokenObservation> observations) {
    final scale = TokenCalibration.fitScale(observations);
    _checkScale(providerId, scale);
    _scales[providerId] = scale;
    return scale;
  }

  static void _checkScale(String providerId, double scale) {
    if (!scale.isFinite || scale <= 0) {
      throw ArgumentError.value(
          scale, providerId, 'scale must be a positive number');
    }
  }

  @override
  ProviderFraming framingFor(String providerId) => base.framingFor(providerId);

  @override
  int countTextTokens(String text, {String providerId = 'openai'}) {
    final raw = base.countTextTokens(text, providerId: providerId);
    final scale = _scales[providerId];
    if (scale == null || raw == 0) return raw;
    return math.max(1, (raw * scale).round());
  }
}
