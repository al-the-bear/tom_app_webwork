/// wonetesta17 — D13 §12.1: a request whose session is busy is refused with a
/// sentence naming the session, and logged as a refusal, not a failure.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// A provider whose every session is busy.
class _BusyProvider extends WebworkAiProvider {
  @override
  bool get isAvailable => true;

  @override
  WebworkAiCapabilities get capabilities => const WebworkAiCapabilities(
        canComplete: true,
        canEmbed: false,
        maxContextTokens: 1000,
      );

  @override
  Stream<WebworkAiTrailEvent> run(WebworkAiRequest request) =>
      throw WebworkAiSessionBusyException(webworkAiSessionFor(request.task));

  @override
  Future<List<double>> embed(String text) => throw UnsupportedError('no');
}

void main() {
  test('WONETESTA17-U1: the refusal reaches the user as its sentence and the '
      'log as a refusal [1012]', () async {
    final log = TomInMemoryDiagnostics();
    final ai = WebworkAiController(provider: _BusyProvider(), diagnostics: log);
    addTearDown(ai.dispose);

    final completion = ai.start(const WebworkAiRequest(
      task: WebworkAiTask.summarize,
      prompt: 'Sum up.',
    ));
    Object? failure;
    try {
      await completion.done;
    } on Object catch (e) {
      failure = e;
    }
    expect(failure, isA<WebworkAiSessionBusyException>());
    expect(ai.describeFailure(failure!), 'The default AI session is busy.');
    final event = log.events.single;
    expect(event.operation, 'ai.request.refused');
    expect(event.level, TomDiagnosticLevel.info);
    expect(event.fields, {'task': 'summarize', 'session': 'default'});
  });
}
