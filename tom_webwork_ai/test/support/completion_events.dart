/// The text a transport's event stream carries, in order, with the liveness
/// events dropped — what a suite asserts on when it drives a transport
/// directly rather than through the provider (which does this itself, under
/// its stall bound).
library;

import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

Stream<String> textOf(Stream<WebworkAiCompletionEvent> events) => events
    .map((event) => switch (event) {
          WebworkAiTrailed(event: WebworkAiTextDelta(:final text)) => text,
          _ => '',
        })
    .where((text) => text.isNotEmpty);
