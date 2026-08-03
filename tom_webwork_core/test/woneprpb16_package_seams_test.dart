/// woneprpb16 — the four package boundaries of the arc, checked and *proved to
/// be checkable*.
///
/// The arc states four package rules in prose (`specification.webwork.md` §5
/// and obligation S26; `wave1.spec_forge_integration.webwork.md` §8). One of
/// them was quietly undone by a single `export` line and nobody noticed for a
/// wave, which is the whole reason `tool/package_seams.dart` exists.
///
/// **This file is the half that cannot be written by inspection.** Its sibling
/// `woneprp5_entry_point_seams_test.dart` asserts that the real tree obeys the
/// rules; a rule that is never violated tells you nothing about whether the
/// checker would notice if it were. So every seam here is exercised twice: once
/// against the real tree (it holds), and once against a synthetic tree built to
/// cross it (the checker fires, with a message that names the crossing).
///
/// The synthetic trees are the load-bearing half. Three of the four seams are
/// currently *clean by construction* rather than by enforcement —
/// `tom_webwork_scripts` does not exist yet, so the interpreter rule has no
/// real dependant to find, and the licence direction has never been crossed.
/// Without a fixture, those two tests would pass on an empty checkout.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/package_seams.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);

  // Per the workspace rule, scratch trees go to <ws-root>/ztmp, never the
  // system temp directory — they are build artifacts of this repo.
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'woneprpb16'));

  var counter = 0;

  /// Materializes a throwaway package tree; [files] maps fixture-relative
  /// paths to contents. Returns the fixture root.
  String fixture(Map<String, String> files) {
    final root = p.join(scratch.path, 'f${counter++}');
    final dir = Directory(root);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    for (final entry in files.entries) {
      final file = File(p.join(root, entry.key));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    return root;
  }

  /// A minimal `pubspec.yaml` for a fixture package. [hosted] maps a package
  /// name to a version constraint, [paths] to a relative directory — the two
  /// forms are kept apart because a path dependency is the only kind the
  /// transitive licence walk can follow.
  String pubspec(
    String name, {
    Map<String, String> hosted = const {},
    Map<String, String> paths = const {},
  }) {
    final buffer = StringBuffer('name: $name\nenvironment:\n  sdk: ^3.10.8\n');
    if (hosted.isNotEmpty || paths.isNotEmpty) {
      buffer.writeln('dependencies:');
      hosted.forEach((n, constraint) => buffer.writeln('  $n: $constraint'));
      paths.forEach((n, path) => buffer.writeln('  $n:\n    path: $path'));
    }
    return buffer.toString();
  }

  /// The four core entry points, each importing nothing. The baseline every
  /// entry-point fixture starts from, so a test only has to state its own
  /// deviation.
  Map<String, String> coreEntryPoints() => {
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/tom_webwork_core.dart': 'library;\n',
        'tom_webwork_core/lib/tom_webwork_kdbx.dart':
            "library;\nimport 'package:kdbx/kdbx.dart';\n",
        'tom_webwork_core/lib/tom_webwork_github.dart':
            "library;\nimport 'package:tom_github_api/tom_github_api.dart';\n",
        'tom_webwork_core/lib/tom_webwork_io.dart':
            "library;\nimport 'dart:io';\n",
      };

  group('woneprpb16 package boundaries — the real tree', () {
    test(
        'WONEPRPB16-1: no content-type package depends on another (arc §5) '
        '[0803]', () {
      expect(auditContentTypeIndependence(webworkRoot), isEmpty,
          reason: 'content types depend on tom_webwork_core, never on each '
              'other. A renderer that dispatches over every section type '
              'belongs to none of them — put it in tom_webwork_ui.');
    });

    test(
        'WONEPRPB16-2: no package but tom_webwork_scripts reaches an '
        'interpreter (arc §5 rule 4) [0803]', () {
      expect(auditInterpreterConfinement(webworkRoot), isEmpty,
          reason: 'an interpreter is an implementation, never a contract. '
              'Core declares ScriptHost / FormulaEvaluationBackend as ports.');
    });

    test(
        'WONEPRPB16-3: no tom_forge_* package reaches tom_webwork_* (D12 §8) '
        '[0803]', () {
      expect(auditLicenceDirection(workspaceRoot), isEmpty,
          reason: 'Forge is BSD-3-Clause and every tom_webwork_* package is '
              'GPL/AGPL, so a single edge in this direction relicenses Forge. '
              'The arrow runs Webwork -> Forge only.');
    });
  });

  group('woneprpb16 package boundaries — the checker notices', () {
    test(
        'WONEPRPB16-4: a banned import in the default core barrel is caught '
        '(S26) [0803]', () {
      // The exact regression woneprp5 found: one export line, and every
      // consumer of the default barrel links an HTTP stack.
      final root = fixture({
        ...coreEntryPoints(),
        'tom_webwork_core/lib/tom_webwork_core.dart':
            "library;\nexport 'src/store.dart';\n",
        'tom_webwork_core/lib/src/store.dart':
            "import 'package:tom_github_api/tom_github_api.dart';\n",
      });

      final violations = auditEntryPoints(root);
      expect(violations.map((v) => v.message).join('\n'),
          contains('tom_github_api'));
      // Reached two libraries deep, through a relative directive — the
      // failure mode nobody sees when reading the entry point.
      expect(violations.single.seam, 'S26');
    });

    test(
        'WONEPRPB16-5: a renamed or deleted entry point is a violation, not a '
        'silent pass (S26) [0803]', () {
      final files = coreEntryPoints()
        ..remove('tom_webwork_core/lib/tom_webwork_github.dart');

      expect(auditEntryPoints(fixture(files)).map((v) => v.message).join('\n'),
          contains('does not exist'),
          reason: 'a rule with nothing to walk must fail; otherwise deleting '
              'the file being guarded is the easiest way to pass');
    });

    test(
        'WONEPRPB16-6: an entry point that stops reaching what it isolates is '
        'caught (S26) [0803]', () {
      // The mirror rule. Without it, deleting the GitHub backend outright
      // satisfies every ban perfectly and the seam evaporates.
      final root = fixture({
        ...coreEntryPoints(),
        'tom_webwork_core/lib/tom_webwork_github.dart': 'library;\n',
      });

      expect(auditEntryPoints(root).map((v) => v.message).join('\n'),
          allOf(contains('no longer reaches'), contains('tom_github_api')));
    });

    test(
        'WONEPRPB16-7: a content-type cross-dependency is caught whether '
        'declared or merely imported (arc §5) [0803]', () {
      // Declared but unused: still a licence and link fact.
      final declared = fixture({
        'tom_webwork_calendars/pubspec.yaml': pubspec(
          'tom_webwork_calendars',
          paths: {'tom_webwork_documents': '../tom_webwork_documents'},
        ),
      });
      expect(auditContentTypeIndependence(declared).map((v) => v.message).join(),
          contains('declares a dependency on tom_webwork_documents'));

      // Imported but undeclared: the same edge, arriving through a
      // dependency_overrides or a monorepo resolution. The rule is about the
      // import graph, so it has to be checked there too.
      final imported = fixture({
        'tom_webwork_todos/pubspec.yaml': pubspec('tom_webwork_todos'),
        'tom_webwork_todos/lib/src/board_view.dart':
            "import 'package:tom_webwork_documents/tom_webwork_documents.dart';\n",
      });
      expect(auditContentTypeIndependence(imported).map((v) => v.message).join(),
          allOf(contains('imports package:tom_webwork_documents'),
              contains('board_view.dart')));
    });

    test(
        'WONEPRPB16-8: an interpreter dependency is caught outside '
        'tom_webwork_scripts and permitted inside it (arc §5 rule 4) [0803]',
        () {
      final offending = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec(
          'tom_webwork_core',
          hosted: {'tom_d4rt': '^1.0.0'},
        ),
        'tom_webwork_core/lib/src/script_host.dart':
            "import 'package:tom_d4rt/tom_d4rt.dart';\n",
      });
      final violations = auditInterpreterConfinement(offending);
      // Both forms fire: the declaration and the import. They are different
      // facts — a package can declare without importing while a feature is
      // half-built, and can import without declaring under an override.
      expect(violations, hasLength(2));
      expect(violations.map((v) => v.message).join('\n'),
          allOf(contains('declares tom_d4rt'), contains('script_host.dart')));

      final permitted = fixture({
        'tom_webwork_scripts/pubspec.yaml': pubspec(
          'tom_webwork_scripts',
          hosted: {'tom_d4rt': '^1.0.0'},
        ),
      });
      expect(auditInterpreterConfinement(permitted), isEmpty,
          reason: 'exactly one package may host the interpreter, and this is '
              'the one — the rule confines it, it does not forbid it');
    });

    test(
        'WONEPRPB16-9: all three D12 §8 licence checks fire (CI-1, CI-2, CI-3) '
        '[0803]', () {
      final root = fixture({
        'tom_forge_ui/pubspec.yaml': pubspec(
          'tom_forge_ui',
          paths: {
            'tom_webwork_ui': '../tom_webwork_ui',
            'some_shared': '../some_shared',
          },
        ),
        'tom_forge_ui/lib/src/webwork_editor.dart':
            'class ForgeWebworkEditor {}\n',
        // The transitive hop: nothing in tom_forge_ui names kdbx, but a path
        // dependency does, and GPL travels the whole chain.
        'some_shared/pubspec.yaml':
            pubspec('some_shared', hosted: {'kdbx': '^2.0.0'}),
      });

      final byCheck = <String, List<SeamViolation>>{};
      for (final violation in auditLicenceDirection(root)) {
        byCheck.putIfAbsent(violation.seam, () => []).add(violation);
      }

      expect(byCheck.keys, containsAll(['D12-CI-1', 'D12-CI-2', 'D12-CI-3']));
      expect(byCheck['D12-CI-1']!.map((v) => v.message).join(),
          contains('tom_webwork_ui'));
      expect(byCheck['D12-CI-2']!.single.message,
          contains('declares ForgeWebworkEditor'));
      expect(byCheck['D12-CI-3']!.single.message,
          allOf(contains('kdbx'), contains('some_shared')));
    });

    test(
        'WONEPRPB16-10: an empty tree fails both anti-vacuity guards rather '
        'than passing [0803]', () {
      // The failure this whole file exists to prevent: a guard that reports
      // "ok" because it found nothing to check. A wrong checkout path, a
      // renamed directory, or a CI job running from the wrong cwd all look
      // exactly like a clean tree unless the audit says otherwise.
      final empty = fixture({'.keep': ''});

      expect(auditContentTypeIndependence(empty).map((v) => v.message).join(),
          contains('no content-type package was found'));
      expect(auditLicenceDirection(empty).single.seam, 'D12-CI-1');
      expect(auditLicenceDirection(empty).single.message,
          contains('unverified licence boundary is a failure, not a skip'));

      // The interpreter seam has no such guard, deliberately: an empty tree
      // genuinely satisfies "at most one package depends on tom_d4rt", and the
      // one thing whose disappearance would matter — tom_webwork_core, whose
      // lib/ is walked for the stricter source-level form — is already
      // required to exist by the S26 entry-point rules above.
      expect(auditInterpreterConfinement(empty), isEmpty);
    });
  });
}
