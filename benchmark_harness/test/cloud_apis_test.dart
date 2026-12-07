import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:auraf_benchmark_harness/runners/cloud_apis/cloud_apis.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Streams [events] (already-formatted SSE text blocks) with a small delay
/// between them, and records the request for inspection.
MockClient sseServer(List<String> events, {int status = 200, void Function(http.BaseRequest, String)? onRequest}) =>
    MockClient.streaming((request, body) async {
      onRequest?.call(request, await body.bytesToString());
      final controller = StreamController<List<int>>();
      () async {
        for (final e in events) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          controller.add(utf8.encode(e));
        }
        await controller.close();
      }();
      return http.StreamedResponse(controller.stream, status);
    });

String data(Object json) => 'data: ${jsonEncode(json)}\n\n';

const req = CloudRequest(userPrompt: 'What is 2+2?', systemPrompt: 'Be brief.', maxOutputTokens: 16);

void main() {
  group('SseDecoder', () {
    test('joins multi-line data, skips comments, handles split chunks', () async {
      final bytes = Stream<List<int>>.fromIterable(<List<int>>[
        utf8.encode(': keep-alive\n\nevent: ping\ndata: {"a":'),
        utf8.encode('1}\n\ndata: line1\ndata: line2\n\n'),
        utf8.encode('data: tail'),
      ]);
      final events = await SseDecoder.decode(bytes).toList();
      expect(events.map((e) => e.data), <String>['{"a":1}', 'line1\nline2', 'tail']);
      expect(events.first.event, 'ping');
    });
  });

  group('OpenAI-compatible', () {
    test('streams text, reads usage and builds the request', () async {
      late Map<String, Object?> sent;
      late http.BaseRequest raw;
      final client = OpenAiCompatibleClient.openai('gpt-4o-mini', 'sk-test',
          httpClient: sseServer(<String>[
            data({'choices': [{'delta': {'role': 'assistant'}}]}),
            data({'choices': [{'delta': {'content': 'The answer'}}]}),
            data({'choices': [{'delta': {'content': ' is 4.'}}]}),
            data({'choices': <Object>[], 'usage': {'prompt_tokens': 21, 'completion_tokens': 5}}),
            'data: [DONE]\n\n',
          ], onRequest: (r, b) {
            raw = r;
            sent = jsonDecode(b) as Map<String, Object?>;
          }));
      final c = await client.complete(req);
      expect(c.status, CompletionStatus.ok);
      expect(c.text, 'The answer is 4.');
      expect(c.promptTokens, 21);
      expect(c.completionTokens, 5);
      expect(c.ttftMs, lessThan(c.totalLatencyMs));
      expect(c.tokensPerSec, greaterThan(0));
      expect(raw.url.toString(), 'https://api.openai.com/v1/chat/completions');
      expect(raw.headers['authorization'], 'Bearer sk-test');
      expect(sent['stream'], true);
      expect(sent['max_completion_tokens'], 16);
      expect(sent['temperature'], 0.0);
      expect((sent['messages'] as List).first, {'role': 'system', 'content': 'Be brief.'});
    });

    test('reasoning models are sent without temperature', () async {
      late Map<String, Object?> sent;
      final client = OpenAiCompatibleClient.openai('gpt-5-mini', 'k',
          httpClient: sseServer(<String>['data: [DONE]\n\n'],
              onRequest: (_, b) => sent = jsonDecode(b) as Map<String, Object?>));
      await client.complete(req);
      expect(sent.containsKey('temperature'), isFalse);
    });

    test('groq usage under x_groq and max_tokens field', () async {
      late Map<String, Object?> sent;
      final client = OpenAiCompatibleClient.groq('llama-3.1-8b-instant', 'k',
          httpClient: sseServer(<String>[
            data({'choices': [{'delta': {'content': '4'}}]}),
            data({'choices': [{'delta': {}}], 'x_groq': {'usage': {'prompt_tokens': 30, 'completion_tokens': 2}}}),
            'data: [DONE]\n\n',
          ], onRequest: (_, b) => sent = jsonDecode(b) as Map<String, Object?>));
      final c = await client.complete(req);
      expect(c.text, '4');
      expect(c.promptTokens, 30);
      expect(sent['max_tokens'], 16);
    });

    test('HTTP errors become http_error with the status', () async {
      final client = OpenAiCompatibleClient.openai('gpt-4o-mini', 'bad',
          httpClient: sseServer(<String>['{"error":{"message":"Incorrect API key"}}'], status: 401));
      final c = await client.complete(req);
      expect(c.status, CompletionStatus.httpError);
      expect(c.httpStatus, 401);
      expect(c.error, contains('Incorrect API key'));
      expect(c.tokensPerSec, 0);
    });

    test('429 is retried (honouring Retry-After) and then succeeds', () async {
      var calls = 0;
      final server = MockClient.streaming((r, b) async {
        calls++;
        if (calls < 3) {
          return http.StreamedResponse(Stream.value(utf8.encode('{"error":"rate limited"}')), 429,
              headers: calls == 1 ? {'retry-after': '0'} : {});
        }
        return http.StreamedResponse(
            Stream.value(utf8.encode('${data({'choices': [{'delta': {'content': 'ok'}}]})}data: [DONE]\n\n')),
            200);
      });
      final client = OpenAiCompatibleClient(
        providerId: 'openrouter',
        modelId: 'google/gemma-4-26b-a4b-it:free',
        apiKey: 'k',
        baseUrl: 'https://openrouter.ai/api/v1',
        httpClient: server,
        retryBaseDelay: Duration.zero,
      );
      final c = await client.complete(req);
      expect(calls, 3);
      expect(c.status, CompletionStatus.ok);
      expect(c.text, 'ok');
    });

    test('gives up after maxRetries; 401 is not retried', () async {
      var calls = 0;
      MockClient always(int status) => MockClient((_) async {
            calls++;
            return http.Response('nope', status);
          });
      final limited = OpenAiCompatibleClient(
          providerId: 'openrouter', modelId: 'm', apiKey: 'k', baseUrl: 'http://x',
          httpClient: always(429), maxRetries: 2, retryBaseDelay: Duration.zero);
      expect((await limited.complete(req)).httpStatus, 429);
      expect(calls, 3);
      calls = 0;
      final denied = OpenAiCompatibleClient(
          providerId: 'openrouter', modelId: 'm', apiKey: 'k', baseUrl: 'http://x',
          httpClient: always(401), retryBaseDelay: Duration.zero);
      expect((await denied.complete(req)).status, CompletionStatus.httpError);
      expect(calls, 1);
    });

    test('in-stream error event is reported', () async {
      final client = OpenAiCompatibleClient.openai('gpt-4o-mini', 'k',
          httpClient: sseServer(<String>[data({'error': {'message': 'overloaded'}})]));
      final c = await client.complete(req);
      expect(c.status, CompletionStatus.error);
      expect(c.error, 'overloaded');
    });

    test('socket failures become network_error', () async {
      final client = OpenAiCompatibleClient.openai('gpt-4o-mini', 'k',
          httpClient: MockClient((_) => throw const SocketException('no route')));
      final c = await client.complete(req);
      expect(c.status, CompletionStatus.networkError);
    });

    test('a stalled stream times out', () async {
      final stalled = MockClient.streaming((r, b) async =>
          http.StreamedResponse(StreamController<List<int>>().stream, 200));
      final client = OpenAiCompatibleClient(
        providerId: 'openai',
        modelId: 'm',
        apiKey: 'k',
        baseUrl: 'http://x',
        httpClient: stalled,
        timeout: const Duration(milliseconds: 100),
      );
      final c = await client.complete(req);
      expect(c.status, CompletionStatus.timeout);
    });
  });

  test('Gemini: text parts, usage incl. thinking, request shape', () async {
    late Map<String, Object?> sent;
    late http.BaseRequest raw;
    final client = GeminiClient(
      modelId: 'gemini-2.5-flash-lite',
      apiKey: 'g-key',
      thinkingBudget: 0,
      httpClient: sseServer(<String>[
        data({'candidates': [{'content': {'parts': [{'text': 'thinking...', 'thought': true}]}}]}),
        data({'candidates': [{'content': {'parts': [{'text': 'Four'}]}}]}),
        data({
          'candidates': [{'content': {'parts': [{'text': '.'}]}, 'finishReason': 'STOP'}],
          'usageMetadata': {'promptTokenCount': 12, 'candidatesTokenCount': 2, 'thoughtsTokenCount': 7},
        }),
      ], onRequest: (r, b) {
        raw = r;
        sent = jsonDecode(b) as Map<String, Object?>;
      }),
    );
    final c = await client.complete(req);
    expect(c.text, 'Four.');
    expect(c.promptTokens, 12);
    expect(c.completionTokens, 9);
    expect(raw.url.path, '/v1beta/models/gemini-2.5-flash-lite:streamGenerateContent');
    expect(raw.url.queryParameters['alt'], 'sse');
    expect(raw.headers['x-goog-api-key'], 'g-key');
    final gen = sent['generationConfig'] as Map;
    expect(gen['maxOutputTokens'], 16);
    expect(gen['thinkingConfig'], {'thinkingBudget': 0});
  });

  test('Anthropic: event types, cache-aware input usage, request shape', () async {
    late Map<String, Object?> sent;
    late http.BaseRequest raw;
    final client = AnthropicClient(
      modelId: 'claude-haiku-4-5',
      apiKey: 'a-key',
      httpClient: sseServer(<String>[
        'event: message_start\n${data({'type': 'message_start', 'message': {'usage': {'input_tokens': 10, 'cache_read_input_tokens': 5, 'output_tokens': 1}}})}',
        'event: content_block_start\n${data({'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'text', 'text': ''}})}',
        'event: ping\n${data({'type': 'ping'})}',
        'event: content_block_delta\n${data({'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'text_delta', 'text': '4'}})}',
        'event: message_delta\n${data({'type': 'message_delta', 'delta': {'stop_reason': 'end_turn'}, 'usage': {'output_tokens': 3}})}',
        'event: message_stop\n${data({'type': 'message_stop'})}',
      ], onRequest: (r, b) {
        raw = r;
        sent = jsonDecode(b) as Map<String, Object?>;
      }),
    );
    final c = await client.complete(req);
    expect(c.status, CompletionStatus.ok);
    expect(c.text, '4');
    expect(c.promptTokens, 15);
    expect(c.completionTokens, 3);
    expect(raw.headers['x-api-key'], 'a-key');
    expect(raw.headers['anthropic-version'], '2023-06-01');
    expect(sent['system'], 'Be brief.');
    expect(sent['max_tokens'], 16);
  });

  group('CloudCandidate', () {
    test('parse and defaults with env overrides', () {
      final c = CloudCandidate.parse('openrouter:meta-llama/llama-3.1-8b-instruct');
      expect(c.providerId, 'openrouter');
      expect(c.modelId, 'meta-llama/llama-3.1-8b-instruct');
      expect(() => CloudCandidate.parse('nope'), throwsFormatException);
      expect(() => CloudCandidate.parse('acme:model'), throwsFormatException);
      final d = CloudCandidate.defaults({'AURAF_OPENAI_MODEL': 'gpt-4.1-mini'});
      expect(d.map((c) => c.id), contains('openai/gpt-4.1-mini'));
      expect(d.length, 6);
      expect(d.map((c) => c.id), contains('tokenharbor/mimo-v2.6-flash:free'));
      expect(d.where((c) => c.providerId == 'openrouter').map((c) => c.modelId),
          <String>['google/gemma-4-26b-a4b-it:free']);
      final custom = CloudCandidate.defaults({'AURAF_OPENROUTER_MODELS': 'a/b:free, c/d '});
      expect(custom.where((c) => c.providerId == 'openrouter').map((c) => c.modelId), ['a/b:free', 'c/d']);
      final free = CloudCandidate.parse('openrouter:google/gemma-4-26b-a4b-it:free');
      expect(free.modelId, 'google/gemma-4-26b-a4b-it:free');
      expect(free.apiKey({'OPENROUTER_API_KEY': 'sk-or'}), 'sk-or');
      final gemini = d.firstWhere((c) => c.providerId == 'gemini');
      expect(gemini.apiKey({'GOOGLE_API_KEY': ' g '}), 'g');
      expect(gemini.apiKey({'GEMINI_API_KEY': ''}), isNull);
    });
  });

  test('CloudPricing: exact, dated prefix, override, unknown', () {
    final p = CloudPricing.withJsonOverrides(
        '[{"provider_id":"openai","model_id":"gpt-4o-mini","input_usd_per_mtok":1,"output_usd_per_mtok":2}]');
    expect(p.costUsd('openai', 'gpt-4o-mini', 1000000, 1000000), 3);
    expect(CloudPricing().costUsd('openai', 'gpt-4o-mini-2024-07-18', 2000, 500), closeTo(0.0006, 1e-12));
    expect(CloudPricing().lookup('openai', 'gpt-4o-2024-08-06'), (2.50, 10.00));
    expect(CloudPricing().costUsd('acme', 'x', 1, 1), isNull);
    expect(CloudPricing().costUsd('openrouter', 'google/gemma-4-26b-a4b-it:free', 5000, 500), 0);
    expect(CloudPricing().costUsd('openrouter', 'google/gemma-4-26b-a4b-it', 5000, 500), isNull);
  });

  group('PromptSuite', () {
    test('bundled suite parses and is well-formed', () {
      final suite = PromptSuite.parse(File(PromptSuite.assetPath).readAsStringSync());
      expect(suite.prompts.length, greaterThanOrEqualTo(20));
      expect(suite.temperature, lessThanOrEqualTo(0.1));
      expect(suite.prompts.map((p) => p.evalType).toSet(), SuitePrompt.evalTypes);
    });

    test('rejects duplicate ids, unknown eval types and high temperature', () {
      String suite(String prompts, {double t = 0}) =>
          '{"suite_id":"s","default_temperature":$t,"prompts":[$prompts]}';
      const p = '{"id":"a","category":"c","eval_type":"numeric","prompt":"p","reference_answer":"1"}';
      expect(() => PromptSuite.parse(suite('$p,$p')), throwsFormatException);
      expect(() => PromptSuite.parse(suite(p.replaceFirst('numeric', 'vibes'))), throwsFormatException);
      expect(() => PromptSuite.parse(suite(p, t: 0.7)), throwsFormatException);
    });
  });

  group('CloudSuiteRunner', () {
    PromptSuite suite() => const PromptSuite(
          suiteId: 's',
          systemPrompt: 'sys',
          temperature: 0,
          prompts: <SuitePrompt>[
            SuitePrompt(id: 'p1', category: 'c', evalType: 'numeric', prompt: 'q1', referenceAnswer: '1', maxOutputTokens: 8),
            SuitePrompt(id: 'p2', category: 'c', evalType: 'numeric', prompt: 'q2', referenceAnswer: '2', maxOutputTokens: 8),
          ],
        );

    OpenAiCompatibleClient ok(String model) => OpenAiCompatibleClient.openai(model, 'k',
        httpClient: sseServer(<String>[
          data({'choices': [{'delta': {'content': '42'}}]}),
          data({'choices': [{'delta': {'content': ' ok'}}]}),
          data({'choices': <Object>[], 'usage': {'prompt_tokens': 1000, 'completion_tokens': 10}}),
          'data: [DONE]\n\n',
        ]));

    test('interleaves candidates, prices runs and writes the raw schema', () async {
      final runs = <RawRun>[];
      final runner = CloudSuiteRunner(
        clients: [ok('gpt-4o-mini'), ok('gpt-4o')],
        suite: suite(),
        repetitions: 2,
        deviceModel: 'host:test',
        interRequestGap: Duration.zero,
      );
      expect(runner.totalRuns, 8);
      await runner.run(onRun: runs.add);
      expect(runs.length, 8);
      expect(runs.take(4).map((r) => '${r.modelId}/${r.promptId}/${r.repetition}'), <String>[
        'gpt-4o-mini/p1/1', 'gpt-4o/p1/1', 'gpt-4o-mini/p2/1', 'gpt-4o/p2/1',
      ]);
      final r = runs.first;
      expect(r.status, RunStatus.ok);
      expect(r.candidateId, 'openai/gpt-4o-mini');
      expect(r.responseText, '42 ok');
      expect(r.costUsd, closeTo(1000 * 0.15 / 1e6 + 10 * 0.60 / 1e6, 1e-12));
      expect(r.energyMah, isNull);
      final json = jsonDecode(r.toJsonLine()) as Map<String, Object?>;
      expect(json.keys.toList(), RawRun.columns);
      expect(json['placement'], 'cloud');
      expect(json['quantization'], 'none');
    });

    test('probe readings are recorded; > 42 °C marks a thermal violation', () async {
      final runner = CloudSuiteRunner(
        clients: [ok('gpt-4o-mini')],
        suite: suite(),
        repetitions: 1,
        deviceModel: 'phone',
        probe: _FakeProbe(<double>[36.0, 43.5]),
        interRequestGap: Duration.zero,
      );
      final runs = await runner.run();
      expect(runs[0].status, RunStatus.ok);
      expect(runs[0].energyMah, 0.05);
      expect(runs[0].peakTempCelsius, 36.0);
      expect(runs[1].status, RunStatus.thermalViolation);
    });

    test('unknown price leaves cost empty with a note', () async {
      final runner = CloudSuiteRunner(
        clients: [ok('mystery-model')],
        suite: suite(),
        repetitions: 1,
        deviceModel: 'host',
        interRequestGap: Duration.zero,
      );
      final runs = await runner.run();
      expect(runs.first.costUsd, isNull);
      expect(runs.first.error, contains('no price'));
    });
  });
}

class _FakeProbe implements RunProbe {
  _FakeProbe(this.temps);
  final List<double> temps;
  int _i = 0;

  @override
  Future<void> beforeRun() async {}

  @override
  Future<void> start() async {}

  @override
  Future<ProbeReading> stop() async =>
      ProbeReading(energyMah: 0.05, peakMemoryMb: 200, peakTempCelsius: temps[_i++]);
}
