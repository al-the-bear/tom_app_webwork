/// Finding the two directories above this package that tests need, by
/// **landmark** rather than by counting `..` segments.
///
/// What is reached for up there is scratch space (`ztmp`) and the sibling code
/// repositories the package audit compares. Nothing in this repository reads
/// the workspace's AI-state layer: a check that needs both that layer and this
/// code is a workspace script, which is the only thing that sees both.
///
/// Four sites used to derive a root by appending `..` to `Directory.current`,
/// each with its own count — one, two, or two-and-a-path. Every one of them
/// encodes the same unwritten assumption: that the package sits exactly where
/// it sits today. Move `app_webwork` one level deeper and each silently
/// addresses a different directory, and because the things being looked for are
/// *optional* (a standalone checkout genuinely has no workspace above it), the failure
/// is not an error — it is a **skip for a reason that is not true**. That is
/// the same shape the suites' own anti-vacuity guards exist to prevent, one
/// level up from where they look.
///
/// A walk upward for a landmark has neither problem: it is correct from any
/// depth, and "no landmark anywhere above" is exactly the condition the skip
/// claims to be reporting.
///
/// ## Why these two landmarks
///
/// `.tom_metadata/` marks the workspace root and `tom_repository.yaml` marks
/// this repository's; checked on a real tree, neither appears at any other
/// level, so the nearest match walking up is the right one.
///
/// The **directory** `.tom_metadata` is the landmark, not the
/// `tom_master.yaml` inside it — which is a generated workspace manifest, and
/// the workspace's own rule is that the tree answers questions about its
/// structure rather than that file. Using a directory's existence as a
/// signpost reads nothing and regenerates nothing; it is the same use a `.git`
/// directory gets.
// intentionally-not-discovered: a helper the suites import; it declares no
// tests of its own.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

/// The workspace root — the directory holding `.tom_metadata/` and the project
/// trees — or null when the run is not inside one.
///
/// Null is a real answer and not a failure: `app_webwork` is a repository of
/// its own and can be cloned on its own, and a suite that reaches for the
/// workspace has to be able to say "there is no workspace here" rather than
/// guess.
Directory? findWorkspaceRoot({Directory? from}) =>
    _walkUp(from ?? Directory.current, (dir) => Directory(p.join(dir.path, '.tom_metadata')).existsSync());

/// This repository's root — the directory holding `tom_repository.yaml`, which
/// is `app_webwork/`.
///
/// Throws rather than returning null, because every package in this repository
/// has one above it: absence means the marker moved, and answering a question
/// about the repository from outside the repository is not something to
/// continue past quietly.
Directory findWebworkRepoRoot({Directory? from}) {
  final start = from ?? Directory.current;
  final found = _walkUp(
    start,
    (dir) => File(p.join(dir.path, 'tom_repository.yaml')).existsSync(),
  );
  if (found == null) {
    throw StateError(
      'No tom_repository.yaml above ${start.path} — the repository-root marker '
      'moved, so this suite can no longer find the packages it is about.',
    );
  }
  return found;
}

/// The workspace's `ztmp`, created on demand.
///
/// Temporary files belong there and never in `/tmp`, and suites that share one
/// (the live-GitHub lock, the scale report) need a path they agree on without
/// either knowing where the run was started from.
Directory workspaceZtmp({Directory? from}) {
  final root = findWorkspaceRoot(from: from);
  if (root == null) {
    throw StateError(
      'No .tom_metadata above ${(from ?? Directory.current).path}, so the '
      'workspace ztmp cannot be located.',
    );
  }
  return Directory(p.join(root.path, 'ztmp'))..createSync(recursive: true);
}

/// The nearest directory at or above [start] satisfying [holdsLandmark].
Directory? _walkUp(Directory start, bool Function(Directory) holdsLandmark) {
  var dir = start.absolute;
  while (true) {
    if (holdsLandmark(dir)) return dir;
    final parent = dir.parent;
    // The filesystem root is its own parent, which is the only termination
    // condition available and the reason this is a loop and not a recursion
    // with a depth cap: a cap would be another count to get wrong.
    if (parent.path == dir.path) return null;
    dir = parent;
  }
}
