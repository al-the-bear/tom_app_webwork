/// wonecodeprpc16 — the roots are found, not counted.
///
/// A suite once derived the workspace root as `Directory.current` plus
/// `../..`. The count is right at exactly one depth, and the thing it reaches
/// for is *optional* — a standalone `app_webwork` checkout genuinely has no
/// workspace above it — so being wrong does not raise. It skips, with a message that
/// says "standalone checkout" about a checkout that is nothing of the kind.
///
/// These tests are about that property and not about the real tree: each builds
/// a little directory shape under the workspace `ztmp` and walks it, because
/// the real tree is the one input that cannot show the walk being wrong. It has
/// the landmarks at the right depth, which is what every `..` count was already
/// assuming.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'package:tom_test_support/roots.dart';

void main() {
  late Directory sandbox;

  setUp(() {
    sandbox = Directory(p.join(tomWorkspaceZtmp().path, 'wonecodeprpc16'))
      ..createSync(recursive: true);
  });
  tearDown(() => sandbox.deleteSync(recursive: true));

  /// Makes [dir] a workspace root: its `buildkit_master.yaml`.
  void makeWorkspaceRoot(Directory dir) {
    File(p.join(dir.path, tomWorkspaceMarker)).writeAsStringSync('');
  }

  /// `<sandbox>/root/a/b/c` with a file named [landmark] at `root`, returning
  /// the deepest directory.
  Directory treeWith(String landmark) {
    final root = Directory(p.join(sandbox.path, 'root'))..createSync();
    File(p.join(root.path, landmark)).writeAsStringSync('');
    return Directory(p.join(root.path, 'a', 'b', 'c'))
      ..createSync(recursive: true);
  }

  test('WONECODEPRPC16-01: the workspace root is found from any depth, which '
      'is the whole point [0802]', () {
    final deep = treeWith(tomWorkspaceMarker);
    final root = Directory(p.join(sandbox.path, 'root'));

    // From three levels down and from the root itself: a count would need a
    // different number for each, and one of the two would be wrong.
    expect(tomFindWorkspaceRoot(from: deep)?.path, root.absolute.path);
    expect(tomFindWorkspaceRoot(from: root)?.path, root.absolute.path);
  });

  test('WONECODEPRPC16-02: no landmark above means null — the condition the '
      'skip actually claims [0802]', () {
    // Deliberately NOT under `ztmp`: the sandbox lives inside the real
    // workspace, so a walk from it finds the real root and would assert
    // nothing. The system temp directory is the nearest thing to "somewhere
    // that is not a workspace" a test can reach.
    //
    // The old derivation could not express this state at all. It always
    // produced *a* directory, and the absence of the registry under that
    // directory was read as "standalone checkout" whether or not it was one.
    final outside = Directory.systemTemp.createTempSync('wonecodeprpc16');
    addTearDown(() => outside.deleteSync(recursive: true));
    final deep = Directory(p.join(outside.path, 'x', 'y'))
      ..createSync(recursive: true);

    expect(tomFindWorkspaceRoot(from: deep), isNull);
  });

  test('WONECODEPRPC16-03: the nearest landmark wins, so a nested workspace is '
      'not mistaken for its parent [0802]', () {
    final outer = Directory(p.join(sandbox.path, 'outer'))..createSync();
    makeWorkspaceRoot(outer);
    final inner = Directory(p.join(outer.path, 'inner'))..createSync();
    makeWorkspaceRoot(inner);
    final deep = Directory(p.join(inner.path, 'a', 'b'))
      ..createSync(recursive: true);

    expect(tomFindWorkspaceRoot(from: deep)?.path, inner.absolute.path,
        reason: 'the walk stops at the first landmark, which is the one the '
            'run is actually inside');
  });

  test('WONECODEPRPC16-04: a missing repository marker throws rather than '
      'returning a directory [0802]', () {
    // The asymmetry is deliberate. A missing workspace is a real state to
    // report; a missing `tom_repository.yaml` above a package in this
    // repository means the marker moved, and continuing past that quietly
    // would let a suite answer questions about a repository from outside it.
    final outside = Directory.systemTemp.createTempSync('wonecodeprpc16');
    addTearDown(() => outside.deleteSync(recursive: true));

    expect(
      () => tomFindRepositoryRoot(from: outside),
      throwsA(isA<StateError>().having(
        (e) => e.message,
        'message',
        contains('tom_repository.yaml'),
      )),
    );
  });

  test('WONECODEPRPC16-07: the retired markers (.tom_metadata/, '
      'tom_workspace.yaml) are no workspace root, so the walk goes on past '
      'them to buildkit_master.yaml [2026-11-13]', () {
    // Tools wrote `.tom_metadata/` state folders into the directories they ran
    // in (`tom_ai/`, `_scripts/`); a walk that stopped there put the suite's
    // ztmp inside the tree.
    final outer = Directory(p.join(sandbox.path, 'outer'))..createSync();
    makeWorkspaceRoot(outer);
    final stray = Directory(p.join(outer.path, 'stray'))..createSync();
    Directory(p.join(stray.path, '.tom_metadata')).createSync();
    File(p.join(stray.path, 'tom_workspace.yaml')).writeAsStringSync('');
    final deep = Directory(p.join(stray.path, 'a', 'b'))
      ..createSync(recursive: true);

    expect(tomFindWorkspaceRoot(from: deep)?.path, outer.absolute.path);
  });

  test('WONECODEPRPC16-05: the repository marker and the workspace marker '
      'are different files, and neither answers for the other [0802]', () {
    // A walk that tested the wrong file would find nothing — a failure mode
    // that looks exactly like "not in a workspace" and would reintroduce the
    // same untrue skip.
    final metadataTree = treeWith(tomWorkspaceMarker);
    expect(tomFindWorkspaceRoot(from: metadataTree), isNotNull);
    expect(() => tomFindRepositoryRoot(from: metadataTree),
        throwsA(isA<StateError>()),
        reason: 'a workspace landmark must not satisfy the repository walk');
    sandbox.listSync().forEach((e) => e.deleteSync(recursive: true));
    final repositoryTree = treeWith(tomRepositoryMarker);
    expect(tomFindRepositoryRoot(from: repositoryTree), isNotNull);
    expect(tomFindWorkspaceRoot(from: repositoryTree)?.path,
        isNot(p.join(sandbox.absolute.path, 'root')),
        reason: 'a repository landmark must not satisfy the workspace walk');
  });

  test('WONECODEPRPC16-06: the real tree resolves both, and they are not the '
      'same directory [0802]', () {
    // The one assertion against reality, and it is a relationship rather than
    // a path: the repository sits strictly inside the workspace. A change that
    // collapsed the two walks into one would pass everything above.
    final workspace = tomFindWorkspaceRoot();
    expect(workspace, isNotNull,
        reason: 'this suite runs inside the workspace');
    final repo = tomFindRepositoryRoot();

    expect(repo.path, isNot(workspace!.path));
    expect(p.isWithin(workspace.path, repo.path), isTrue,
        reason: 'app_webwork is a repository inside the workspace, and the two '
            'landmarks must not be resolving to the same place');
    expect(p.basename(repo.path), 'app_webwork');
  });
}
