/// The executable the transport suites spawn where a Node runtime would go.
///
/// It only has to exist, start, and behave predictably, so a Dart CLI serves —
/// but it has to *be* a Dart CLI. Using the runner's own binary made these
/// suites depend on how they were invoked: under `flutter test` the runner is
/// `flutter_tester`, and measured (woneprpd121), the transports then failed at
/// once with "no Node.js runtime", a diagnosis about the wrong thing. Resolved
/// through the shared helper, a wrong runner fails naming itself instead.
library;

import 'package:tom_webwork_testkit/dart_cli.dart';

/// Resolved on first use, so a missing CLI fails the test that needed it with
/// the helper's sentence rather than failing the file at load.
final String standInExecutable = requireWebworkDartCli(
  'stand in for the Node runtime the AI transports spawn',
);
