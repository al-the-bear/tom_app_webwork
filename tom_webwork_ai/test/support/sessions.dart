/// AI sessions for a suite (D13 §12.4), released when the test ends.
///
/// In an isolate of their own, as every root runs them — unless [inProcess],
/// for a suite whose stand-in transport holds state the test reads, which a
/// copy in another isolate would not share.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';

WebworkAiSessionManager testSessions({bool inProcess = false}) {
  final sessions = WebworkAiSessionManager(
    hosting: inProcess
        ? WebworkAiSessionHosting.inProcess
        : WebworkAiSessionHosting.isolate,
  );
  addTearDown(sessions.dispose);
  return sessions;
}
