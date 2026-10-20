/// Test support shared between the Webwork packages.
///
/// A package's `test/` directory cannot be imported from another package, so
/// what two packages' suites share is here, in a package every one of them
/// names as a **dev dependency**. Nothing a product links depends on it.
///
/// Each helper is a library of its own, and a suite imports the one it uses:
///
/// * `memory_remote.dart` — an in-memory storage backend with a head;
/// * `github_live_config.dart` — which credential a live suite reads, and
///   what it refuses one for;
/// * `workspace_roots.dart` — the repository and the workspace, found by
///   landmark;
/// * `dart_cli.dart` — the Dart CLI a test may spawn;
/// * `script_editor_summaries.dart` — whether a root's committed script-editor
///   bundles are what the bundler builds now;
/// * `pump_until.dart` — the wait a widget suite makes for a network-backed
///   action, framework-free; the `WidgetTester` binding is the suite's;
/// * `golden_fonts.dart` — the emoji font the golden harnesses draw with.
///
/// This library exports all eight. The in-memory GitHub is not here: it is
/// `package:tom_github_api/testing.dart`, beside the client it stands in for.
library;

export 'dart_cli.dart';
export 'fake_ai_run.dart';
export 'github_live_config.dart';
export 'golden_fonts.dart';
export 'memory_remote.dart';
export 'pump_until.dart';
export 'script_editor_summaries.dart';
export 'workspace_roots.dart';
