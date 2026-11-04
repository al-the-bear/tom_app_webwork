/// Webwork's own test fixtures that more than one Webwork package's suite
/// needs.
///
/// A package's `test/` directory cannot be imported from another package, so
/// a Webwork-specific fixture two suites share is here, in a package each of
/// them names as a **dev dependency**. Nothing a product links depends on it.
/// Test support that is not Webwork's lives beside what it supports:
/// `package:tom_test_support` (the roots, the Dart CLI, the network wait, the
/// live-GitHub contract), `package:tom_core_storage/testing.dart` (the
/// in-memory remote), `package:tom_llm/testing.dart` (a fake run),
/// `package:tom_github_api/testing.dart` (the in-memory GitHub) and
/// `package:tom_reusable_ui/testing.dart` (the golden harness and the
/// `WidgetTester` wait).
///
/// * `script_editor_summaries.dart` — whether a composition root's committed
///   script-editor bundles are what the bundler builds now.
/// * `editor_licence_path.dart` — D33 §3.6's licence audit of the script
///   editor's dependency path, over the packages a root resolves.
library;

export 'editor_licence_path.dart';
export 'script_editor_summaries.dart';
