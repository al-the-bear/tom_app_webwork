/// The live-GitHub credential contract, shared with `tom_webwork_core`.
///
/// One line, and the relative path is the point of it. The contract — which
/// environment variables name the credential, what a wide classic PAT is
/// refused for, how a skipped live suite explains itself — has to have exactly
/// one definition, because a rule enforced in one of the two packages that run
/// live suites is a rule with a hole in it. A second reading of
/// `GITHUB_TEST_TOKEN` here would be that hole.
///
/// It is a *relative* export rather than a `package:` one because a test tree
/// is not importable across packages, and `github_live_config.dart` exists (as
/// a split out of `github_live.dart`) precisely so the shared half needs
/// nothing but `dart:io` — this is a Flutter package, with `flutter_test`
/// instead of `package:test`, and the unsplit file does not compile here.
///
/// The proper fix is a shared testing entry point rather than a path that
/// breaks if either tree moves: `woneprpd77`.
// intentionally-not-discovered: a re-export, declaring no tests of its own.
library;

export '../../../tom_webwork_core/test/support/github_live_config.dart';
