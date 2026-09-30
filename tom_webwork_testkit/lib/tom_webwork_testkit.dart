/// Test support shared between the Webwork packages.
///
/// A package's `test/` directory cannot be imported from another package, so
/// what two packages' suites share is here, in a package every one of them
/// names as a **dev dependency**. Nothing a product links depends on it.
///
/// Each helper is a library of its own, and a suite imports the one it uses:
///
/// * `fake_github_server.dart` — an in-memory GitHub, git data and issues;
/// * `memory_remote.dart` — an in-memory storage backend with a head;
/// * `github_live_config.dart` — which credential a live suite reads, and
///   what it refuses one for;
/// * `workspace_roots.dart` — the repository and the workspace, found by
///   landmark.
///
/// This library exports all four.
library;

export 'dart_cli.dart';
export 'fake_github_server.dart';
export 'github_live_config.dart';
export 'memory_remote.dart';
export 'workspace_roots.dart';
