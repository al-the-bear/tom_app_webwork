/// The workspace/repository landmark walk, shared with `tom_webwork_core`.
///
/// One line, for the reason `github_live_config.dart` beside it is one line:
/// the thing being shared is a *rule* — walk up for `.tom_metadata`, and put
/// temporary files in the workspace's `ztmp` and never in `/tmp` — and a rule
/// with two implementations is the defect that file was written to remove. Its
/// own doc comment records four sites that each derived a root by counting
/// `..` and each got a different answer.
///
/// A relative export because a test tree is not importable across packages, and
/// it compiles here because `workspace_roots.dart` needs only `dart:io` and
/// `package:path`. This is now the **third** helper reached this way; the
/// proper fix is `woneprpd77`.
// intentionally-not-discovered: a re-export, declaring no tests of its own.
library;

export '../../../tom_webwork_core/test/support/workspace_roots.dart';
