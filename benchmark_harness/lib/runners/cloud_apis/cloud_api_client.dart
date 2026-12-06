import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:http/http.dart' as http;

/// One prompt sent to a provider.
class CloudRequest {
  const CloudRequest({
    required this.userPrompt,
    this.systemPrompt,
    this.maxOutputTokens = 256,
    this.temperature = 0.0,
  });

  final String userPrompt;
  final String? systemPrompt;
  final int maxOutputTokens;
  final double temperature;
}

enum CompletionStatus { ok, httpError, networkError, timeout, error }

/// A streamed answer and its timing, measured on the calling isolate.
class CloudCompletion {
  const CloudCompletion({
    required this.status,
    required this.text,
    required this.ttftMs,
    required this.totalLatencyMs,
    this.promptTokens,
    this.completionTokens,
    this.httpStatus,
    this.error,
    this.retryAfter,
  });

  final CompletionStatus status;
  final String text;

  /// Dispatch → first non-empty text delta (ms). Equals [totalLatencyMs] if
  /// no text arrived.
  final double ttftMs;

  /// Dispatch → end of stream (ms).
  final double totalLatencyMs;

  /// From the provider's `usage` block (null if the provider sent none).
  final int? promptTokens;
  final int? completionTokens;
  final int? httpStatus;
  final String? error;

  /// Server's `Retry-After` on a rate-limited response.
  final Duration? retryAfter;

  bool get succeeded => status == CompletionStatus.ok;

  /// Protocol decode throughput: (N − 1) / (t_eos − t_first_token).
  double get tokensPerSec {
    final n = completionTokens ?? 0;
    final decodeMs = totalLatencyMs - ttftMs;
    if (!succeeded || n < 2 || decodeMs <= 0) return 0;
    return (n - 1) / (decodeMs / 1000.0);
  }
}

/// A streaming chat-completion client for one provider and model.
///
/// API keys are read from environment variables by [CloudCandidate]; they are
/// never written to logs or result files.
abstract class CloudApiClient {
  CloudApiClient({
    required this.providerId,
    required this.modelId,
    required this.apiKey,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 60),
    this.maxRetries = 3,
    this.retryBaseDelay = const Duration(seconds: 2),
  }) : _http = httpClient ?? http.Client();

  final String providerId;
  final String modelId;
  final String apiKey;
  final Duration timeout;

  /// Retries after HTTP 429 (rate limit), 502, 503 or 529 (overloaded), waiting
  /// `Retry-After` if the server sends it (capped at 60 s), else
  /// [retryBaseDelay] × 2^attempt. Free OpenRouter models are rate-limited,
  /// so without this a busy minute would count as failed runs.
  final int maxRetries;
  final Duration retryBaseDelay;
  final http.Client _http;

  static const Set<int> retryableStatuses = <int>{429, 502, 503, 529};

  /// Builds the HTTP request for [request] (with `stream: true`).
  http.Request buildRequest(CloudRequest request);

  /// Feeds one server-sent event to the response parser.
  void onEvent(SseEvent event, StreamState state);

  /// Sends [request], streams the answer and returns text, usage and timing.
  /// Never throws: failures come back as a non-ok [CloudCompletion]. Timing
  /// covers only the final attempt, so back-off waits do not inflate TTFT.
  Future<CloudCompletion> complete(CloudRequest request) async {
    for (var attempt = 0;; attempt++) {
      final result = await _completeOnce(request);
      if (result.status != CompletionStatus.httpError ||
          !retryableStatuses.contains(result.httpStatus) ||
          attempt >= maxRetries) {
        return result;
      }
      await Future<void>.delayed(result.retryAfter ?? retryBaseDelay * (1 << attempt));
    }
  }

  Future<CloudCompletion> _completeOnce(CloudRequest request) async {
    final clock = Stopwatch()..start();
    final state = StreamState();
    double ms() => clock.elapsedMicroseconds / 1000.0;
    CloudCompletion fail(CompletionStatus s, String message,
            {int? http, Duration? retryAfter}) =>
        CloudCompletion(
          status: s,
          text: state.text.toString(),
          ttftMs: state.firstTokenMs ?? ms(),
          totalLatencyMs: ms(),
          promptTokens: state.promptTokens,
          completionTokens: state.completionTokens,
          httpStatus: http,
          error: message,
          retryAfter: retryAfter,
        );

    try {
      final response = await _http.send(buildRequest(request)).timeout(timeout);
      if (response.statusCode != 200) {
        final body = await response.stream
            .bytesToString()
            .timeout(const Duration(seconds: 10), onTimeout: () => '');
        final wait = int.tryParse(response.headers['retry-after'] ?? '');
        return fail(CompletionStatus.httpError,
            'HTTP ${response.statusCode}: ${_shorten(body)}',
            http: response.statusCode,
            retryAfter: wait == null ? null : Duration(seconds: wait.clamp(0, 60)));
      }
      // Stream.timeout bounds the gap between events; the elapsed check in
      // the loop bounds the whole request (protocol: > 60 s disqualifies).
      final remaining = timeout - clock.elapsed;
      await for (final event in SseDecoder.decode(response.stream).timeout(remaining)) {
        if (clock.elapsed > timeout) {
          return fail(CompletionStatus.timeout, 'stream exceeded ${timeout.inSeconds}s');
        }
        final before = state.text.length;
        onEvent(event, state);
        if (state.firstTokenMs == null && state.text.length > before) {
          state.firstTokenMs = ms();
        }
        if (state.error != null) {
          return fail(CompletionStatus.error, state.error!, http: 200);
        }
        if (state.done) break;
      }
      return CloudCompletion(
        status: CompletionStatus.ok,
        text: state.text.toString(),
        ttftMs: state.firstTokenMs ?? ms(),
        totalLatencyMs: ms(),
        promptTokens: state.promptTokens,
        completionTokens: state.completionTokens,
        httpStatus: 200,
      );
    } on TimeoutException {
      return fail(CompletionStatus.timeout, 'timed out after ${timeout.inSeconds}s');
    } on SocketException catch (e) {
      return fail(CompletionStatus.networkError, e.message);
    } on http.ClientException catch (e) {
      return fail(CompletionStatus.networkError, e.message);
    } catch (e) {
      return fail(CompletionStatus.error, e.toString());
    }
  }

  void close() => _http.close();

  /// JSON POST helper for subclasses.
  http.Request jsonPost(Uri uri, Map<String, String> headers, Map<String, Object?> body) =>
      http.Request('POST', uri)
        ..headers.addAll(<String, String>{
          'content-type': 'application/json',
          'accept': 'text/event-stream',
          ...headers,
        })
        ..body = jsonEncode(body);

  static String _shorten(String s) =>
      s.length > 300 ? '${s.substring(0, 300)}…' : s.replaceAll('\n', ' ');
}

/// Mutable parse state shared between [CloudApiClient.complete] and the
/// provider-specific [CloudApiClient.onEvent].
class StreamState {
  final StringBuffer text = StringBuffer();
  int? promptTokens;
  int? completionTokens;
  double? firstTokenMs;
  bool done = false;
  String? error;
}

/// One server-sent event (`event:` name and joined `data:` lines).
class SseEvent {
  const SseEvent(this.event, this.data);

  final String? event;
  final String data;

  Map<String, Object?>? get json {
    final decoded = jsonDecode(data);
    return decoded is Map<String, Object?> ? decoded : null;
  }
}

/// Minimal text/event-stream decoder (WHATWG SSE: blank line ends an event).
///
/// Built from stream transformers rather than an `async*` generator: an
/// `async*` stream cannot be cancelled while it is suspended waiting on a
/// silent server, so a timeout on a stalled response would never return.
abstract final class SseDecoder {
  static Stream<SseEvent> decode(Stream<List<int>> bytes) {
    String? event;
    final data = <String>[];
    void flush(EventSink<SseEvent> sink) {
      if (data.isNotEmpty) sink.add(SseEvent(event, data.join('\n')));
      event = null;
      data.clear();
    }

    return bytes
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .transform(StreamTransformer<String, SseEvent>.fromHandlers(
          handleData: (line, sink) {
            if (line.isEmpty) {
              flush(sink);
            } else if (line.startsWith('data:')) {
              data.add(line.substring(5).trimLeft());
            } else if (line.startsWith('event:')) {
              event = line.substring(6).trim();
            } // ':' comments / keep-alives and unknown fields are ignored
          },
          handleDone: (sink) {
            flush(sink);
            sink.close();
          },
        ));
  }
}
