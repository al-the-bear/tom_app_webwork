/// The release packaging both Webwork desktop applications run: `flutter
/// build`, then the standalone AI server's source beside the executable, then
/// the check that the build carries exactly that source.
///
/// It is here because it stages the Agent SDK server's source, and this is the
/// package that reaches `tom_core_agentic`'s Agent SDK library (seam
/// AGENT-SDK). Plain Dart, imported by each application's
/// `tool/package_app.dart` and run with `dart run` — so this entry point
/// reaches no Flutter library.
library;

export 'src/packaging/package_app.dart';
