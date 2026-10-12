/// A fake AI provider's run, built from the text it answers (D13 §12.3).
///
/// A suite that fakes `WebworkAiProvider` decides what the model *says*; the
/// shape of a run around it — the prelude, the text deltas, how a failure and
/// the end are reported — is the provider port's, and every fake should give
/// the same one. So it is built here once rather than in each fake.
library;

import 'dart:async';

import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The run of [request] whose answer is [text], from transport [transportId].
///
/// Each piece of [text] is a [WebworkAiTextDelta]. An error [text] raises is
/// reported as the port reports a failure — a [WebworkAiRunError] then a
/// failed [WebworkAiRunEnded] — taking its kind and sentence from a
/// [WebworkAiTransportException] and `protocol` and the error's type
/// otherwise. Cancelling the run cancels [text].
Stream<WebworkAiTrailEvent> fakeAiRun(
  WebworkAiRequest request,
  Stream<String> text, {
  String transportId = 'fake',
}) {
  // Broadcast, as every controller here is (woneprpd20): a single-subscription
  // one whose listener is gone never completes a close on a widget test's
  // clock.
  final controller = StreamController<WebworkAiTrailEvent>.broadcast();
  StreamSubscription<String>? subscription;
  final clock = Stopwatch();

  void end(List<WebworkAiTrailEvent> events) {
    if (controller.isClosed) return;
    events.forEach(controller.add);
    unawaited(controller.close());
    final sub = subscription;
    subscription = null;
    if (sub != null) unawaited(sub.cancel());
  }

  controller.onListen = () {
    clock.start();
    webworkAiRunPrelude(request, transportId: transportId)
        .forEach(controller.add);
    subscription = text.listen(
      (piece) {
        if (!controller.isClosed) controller.add(WebworkAiTextDelta(piece));
      },
      onError: (Object error) => end([
        error is WebworkAiTransportException
            ? WebworkAiRunError(error.kind, error.message)
            : WebworkAiRunError(
                WebworkAiTransportErrorKind.protocol,
                '${error.runtimeType}',
              ),
        WebworkAiRunEnded(WebworkAiRunOutcome.failed, duration: clock.elapsed),
      ]),
      onDone: () => end([
        WebworkAiRunEnded(
          WebworkAiRunOutcome.completed,
          duration: clock.elapsed,
        ),
      ]),
    );
  };
  controller.onCancel = () {
    final sub = subscription;
    subscription = null;
    // Not awaited (woneprpd20): a cancel takes effect when it is called.
    if (sub != null) unawaited(sub.cancel());
  };
  return controller.stream;
}
