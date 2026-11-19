/// The package-README contract, enforced rather than agreed.
///
/// `wonecodeprp4` wrote the eight READMEs and recorded a rule for the packages
/// that did not exist yet: "new packages get their README at creation time".
/// The very next package created — `tom_webwork_ai` — shipped without one. A
/// convention broken by the first case it was written for is not a convention,
/// so this file replaces it with a check.
///
/// **Why this lives in `tom_webwork_core`.** The contract is repo-wide, and the
/// repo has no repo-level test package; creating one to hold a single check
/// would add a package that itself needs a README. Core is the package every
/// other package depends on and the one suite that always runs, so a violation
/// anywhere is visible here. The test locates the repo root by marker file, not
/// by relative path, so it does not care where the runner was invoked from.
///
/// **The `Status:` rule is the part worth explaining.** Those lines originally
/// quoted a live test count, and `wonecodeprpb4` offered two ways to stop them
/// rotting: assert the count, or remove it. Asserting it is not really
/// available — this test would have to run six other packages' suites (two of
/// them under `flutter test`) to learn the true number, and would then make
/// every added test a README edit. So the counts are gone, and what is enforced
/// instead is a property that *is* statically decidable: the `Status:`
/// paragraph carries exactly one number, the version, and that version must
/// equal the package's own `pubspec.yaml`. The point of the original todo was
/// "do not leave a number in a README that nothing checks" — one checked
/// number satisfies it better than a second unverifiable one.
///
/// **This is a text contract, not a compile check.** It holds the README's
/// `## Example` to the example file byte for byte; a broken example passes it
/// as long as the README carries the same broken code. That the examples
/// COMPILE is `woneprpd104_examples_compile_test.dart`.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'package:tom_test_support/roots.dart';

/// The repo root, found by marker file so the test is invocation-independent.
///
/// The walk itself is shared (`support/workspace_roots.dart`): this file had
/// the only correct one for a while, and three other suites were counting `..`
/// instead — which is the arrangement where the right answer exists and does
/// not spread.
final Directory _repoRoot = tomFindRepositoryRoot();

/// The workspace's one BSD-3 text, as `tom_core_storage` carries it — read
/// through this package's own resolution of that dependency, so the test needs
/// no workspace around the repository.
final String _bsdText = () {
  final library = Isolate.resolvePackageUriSync(
    Uri.parse('package:tom_core_storage/tom_core_storage.dart'),
  )!;
  return File(
    p.join(p.dirname(p.dirname(library.toFilePath())), 'LICENSE'),
  ).readAsStringSync();
}();

/// Every directory under the repo root that declares a Dart/Flutter package.
///
/// Build output is skipped: `build/` and `.dart_tool/` hold vendored pubspecs
/// that are neither ours nor documentable.
List<Directory> _packageDirectories() {
  final found = <Directory>[];
  for (final entity in _repoRoot.listSync()) {
    if (entity is! Directory) continue;
    final name = p.basename(entity.path);
    if (name.startsWith('.')) continue;
    // A probe (`buildkit_skip.yaml`) is no package of the product.
    if (File(p.join(entity.path, 'buildkit_skip.yaml')).existsSync()) continue;
    if (File(p.join(entity.path, 'pubspec.yaml')).existsSync()) {
      found.add(entity);
    }
  }
  found.sort((a, b) => a.path.compareTo(b.path));
  return found;
}

/// The `version:` of a package, as declared — not parsed into a semver type,
/// because the README quotes it verbatim and that is what must match.
String _declaredVersion(Directory package) {
  final pubspec = File(p.join(package.path, 'pubspec.yaml')).readAsStringSync();
  final match = RegExp(
    r'^version:\s*(\S+)',
    multiLine: true,
  ).firstMatch(pubspec);
  if (match == null) {
    throw StateError(
      '${p.basename(package.path)}/pubspec.yaml declares no '
      'version, so its README has nothing to agree with',
    );
  }
  return match.group(1)!;
}

/// The paragraph beginning with `Status:` — up to the next blank line, so the
/// caveat paragraphs that may follow it are deliberately outside the rule.
String? _statusParagraph(String readme) {
  final lines = readme.split('\n');
  final start = lines.indexWhere((l) => l.startsWith('Status:'));
  if (start < 0) return null;
  var end = start + 1;
  while (end < lines.length && lines[end].trim().isNotEmpty) {
    end++;
  }
  return lines.sublist(start, end).join('\n');
}

/// The package's own declared name, which is what a `package:` URI in its
/// README has to agree with.
String _declaredName(Directory package) {
  final pubspec = File(p.join(package.path, 'pubspec.yaml')).readAsStringSync();
  final match = RegExp(r'^name:\s*(\S+)', multiLine: true).firstMatch(pubspec);
  if (match == null) {
    throw StateError(
      '${p.basename(package.path)}/pubspec.yaml declares no '
      'name, so its README has nothing to be checked against',
    );
  }
  return match.group(1)!;
}

/// Every `package:<name>/<path>.dart` URI in [text], as `(name, path)` pairs.
///
/// Scanned over the whole README, code fences included, because the Example
/// block is exactly where a rename rots: the prose above it tends to be
/// re-read, the import line below it does not.
List<(String, String)> _packageUris(String text) => [
  for (final m in RegExp(
    r'package:([a-z0-9_]+)/([A-Za-z0-9_/.]+\.dart)',
  ).allMatches(text))
    (m.group(1)!, m.group(2)!),
];

/// The body of the `## Entry point` / `## Entry points` section, or null.
String? _entryPointSection(String readme) {
  final match = RegExp(
    r'\n## Entry points?\n(.*?)(?=\n## |$)',
    dotAll: true,
  ).firstMatch(readme);
  return match?.group(1);
}

/// The body of the `## Example` section, or null.
String? _exampleSection(String readme) {
  final match = RegExp(
    r'\n## Example\n(.*?)(?=\n## |$)',
    dotAll: true,
  ).firstMatch(readme);
  return match?.group(1);
}

/// Every fenced `dart` block in [section], in order, with the fence markers
/// stripped — the text a reader is shown and therefore the text that has to
/// have been compiled.
List<String> _dartFences(String section) => [
  for (final m in RegExp(
    r'```dart\n(.*?)```',
    dotAll: true,
  ).allMatches(section))
    m.group(1)!,
];

/// Where a package's compiled example lives. One derived path, not a search:
/// a new package cannot satisfy the rule by putting its example somewhere the
/// next reader would not look.
File _exampleFile(Directory package) =>
    File(p.join(package.path, 'example', 'readme_example.dart'));

void main() {
  group('WONECODEPRPB4 package README contract', () {
    final packages = _packageDirectories();

    test('the package walk actually found the packages', () {
      // A walk that resolved nothing would make every check below pass
      // vacuously, which is the failure mode this whole file exists to prevent.
      expect(
        packages.map((d) => p.basename(d.path)),
        contains('tom_webwork_core'),
      );
      expect(
        packages.length,
        greaterThanOrEqualTo(7),
        reason:
            'fewer packages than the repo has — the walk is not '
            'resolving, so the assertions below guard nothing',
      );
    });

    for (final package in packages) {
      final name = p.basename(package.path);
      final readmeFile = File(p.join(package.path, 'README.md'));

      group(name, () {
        test('has a README', () {
          expect(
            readmeFile.existsSync(),
            isTrue,
            reason:
                '$name declares a pubspec but has no README.md. Every '
                'package gets one at creation time — this test is what makes '
                'that true rather than intended.',
          );
        });

        test('is not `flutter create` boilerplate', () {
          final readme = readmeFile.readAsStringSync();
          for (final boilerplate in const [
            'A new Flutter project',
            'docs.flutter.dev/get-started/codelab',
          ]) {
            expect(
              readme,
              isNot(contains(boilerplate)),
              reason:
                  "$name's README is still generator output. A README "
                  'that describes Flutter rather than the package is the '
                  'same as no README.',
            );
          }
        });

        test('carries the license line', () {
          final readme = readmeFile.readAsStringSync();
          expect(
            readme,
            contains('\nLicense: BSD-3-Clause'),
            reason:
                'every tom_webwork_* package is BSD-3-Clause, like the '
                "rest of the user's packages (kpass3).",
          );
          expect(
            readme,
            isNot(contains('GPL-3.0')),
            reason: 'no Webwork package is GPL any more.',
          );
        });

        test('carries a quest-context line', () {
          final readme = readmeFile.readAsStringSync();
          expect(
            readme,
            contains('\nQuest context:'),
            reason:
                'without it a reader has no route from the package to '
                'the specification that governs it.',
          );
        });

        test('carries the two mandatory headings', () {
          final readme = readmeFile.readAsStringSync();
          expect(
            readme.contains('\n## Entry point\n') ||
                readme.contains('\n## Entry points\n'),
            isTrue,
            reason:
                "$name's README does not say what to import. That is the "
                'first question a consumer has (D-WONECODEPRP4-1).',
          );
          expect(
            readme,
            contains('\n## Example\n'),
            reason:
                "$name's README shows no worked example. The house style "
                'makes one mandatory because a library whose use is only '
                'described has not been shown to be usable.',
          );
        });

        test('every package: URI it claims for itself resolves', () {
          // The heading check above asserts the section is *there*. This one
          // asserts what it says is true: a README could name a library that
          // was renamed, split or deleted and stay green, which is the same
          // unchecked claim as the stale test count this file was written to
          // remove, one heading further down.
          //
          // Only the package's OWN URIs. Resolving a reference to a sibling
          // would mean reading that sibling's lib tree, and would make one
          // package's rename break another package's README test — a coupling
          // worse than the defect. Cross-package claims stay prose.
          final readme = readmeFile.readAsStringSync();
          final own = _declaredName(package);
          final broken = <String>[
            for (final (uri, path) in _packageUris(readme))
              if (uri == own &&
                  !File(p.join(package.path, 'lib', path)).existsSync())
                'package:$uri/$path',
          ];
          expect(
            broken,
            isEmpty,
            reason:
                "$name's README names libraries of its own that do not "
                'exist: ${broken.join(", ")}. Either the file moved and the '
                'README did not, or the README never matched.',
          );
        });

        test('its entry-point section names itself, not a neighbour', () {
          // The non-circular half. A package whose "what to import" section
          // points at someone else's library is answering the reader's first
          // question with another package's answer — which is wrong even when
          // every URI in it resolves, so no amount of existence-checking finds
          // it.
          final section = _entryPointSection(readmeFile.readAsStringSync());
          expect(
            section,
            isNotNull,
            reason: "$name has no Entry point section to check",
          );
          final own = _declaredName(package);
          final named = {for (final (uri, _) in _packageUris(section!)) uri};
          expect(
            named,
            isNotEmpty,
            reason:
                "$name's Entry point section names no package: URI at "
                'all, so it does not answer what to import.',
          );
          expect(
            named,
            contains(own),
            reason:
                "$name's Entry point section names $named and not its "
                'own package ($own).',
          );
        });

        test('its worked example is compiled, not only displayed', () {
          // D-WONECODEPRP4-1 makes the Example section mandatory because "a
          // library whose use is only described has not been shown to be
          // usable". The same argument applies one level down and is what this
          // check adds: an example that is only *displayed* has not been shown
          // to work either. A snippet drifts from the API exactly the way the
          // test counts this file removed drifted from the suite — silently,
          // and only in the direction of being wrong.
          //
          // The compiled form is a real file under `example/`, which
          // `dart analyze` / `flutter analyze` already cover, so nothing here
          // compiles anything: extracting fences and building them in a temp
          // directory would be a second, weaker build system written to avoid
          // adding ten files.
          final example = _exampleFile(package);
          expect(
            example.existsSync(),
            isTrue,
            reason:
                "$name's README shows an example that nothing compiles. "
                'Put its compiled form at '
                '${p.relative(example.path, from: package.path)}.',
          );

          final section = _exampleSection(readmeFile.readAsStringSync());
          expect(
            section,
            isNotNull,
            reason: "$name has no Example section to check",
          );
          final fences = _dartFences(section!);
          expect(
            fences,
            isNotEmpty,
            reason:
                "$name's Example section contains no dart fence, so the "
                'heading promises a worked example and shows none.',
          );

          // Containment rather than equality: the file legitimately carries
          // what the README elides — a library doc comment, and the
          // scaffolding a snippet is allowed to assume (a document to open, a
          // settings container the bootstrap would have supplied). What it may
          // not do is differ in a line the reader is shown.
          final source = example.readAsStringSync();
          for (final fence in fences) {
            expect(
              source,
              contains(fence),
              reason:
                  "a dart fence in $name's README does not appear "
                  'verbatim in ${p.relative(example.path, from: package.path)}'
                  '. The compiled file is the source of truth: bring the '
                  'README to it, not the other way round.',
            );
          }

          // And the link is two-way. Without it a reader editing the snippet
          // has no way to know a second file must move with it, and would
          // learn it from a red test in a package they were not working in.
          expect(
            section,
            contains('example/readme_example.dart'),
            reason:
                "$name's Example section does not say where its "
                'compiled form lives, so the file exists and nobody reading '
                'the README knows to keep it in step.',
          );
        });

        test('is analysed under the shared lint set', () {
          // The example above is a guarantee about *checking*, and a package
          // with no analyzer configuration is checked less than its siblings:
          // errors still surface, every lint does not. `tom_webwork_ui` had no
          // options file at all, which is how its example came to be the one
          // nobody would have linted — and one package differing silently is
          // the same shape of defect as the missing LICENSE below, found the
          // same way.
          //
          // Which set is not asserted: a Flutter package includes
          // `flutter_lints`, a plain one `lints`, and that difference is real.
          // What is asserted is that some set is included, so the choice was
          // made rather than skipped.
          final options = File(p.join(package.path, 'analysis_options.yaml'));
          expect(
            options.existsSync(),
            isTrue,
            reason:
                '$name has no analysis_options.yaml, so its lib, test '
                'and example trees are analysed without lints while every '
                'sibling is analysed with them.',
          );
          expect(
            options.readAsStringSync(),
            contains('include: package:'),
            reason:
                "$name's analysis_options.yaml includes no shared lint "
                'set, which leaves it configured and unlinted — the same '
                'state as having no file, with a file to suggest otherwise.',
          );
        });

        test('status line carries the version and no unchecked number', () {
          final readme = readmeFile.readAsStringSync();
          final status = _statusParagraph(readme);
          expect(
            status,
            isNotNull,
            reason:
                "$name's README has no `Status:` line, so a reader "
                'cannot tell whether the package is a sketch or shipping.',
          );

          final version = _declaredVersion(package);
          expect(
            status,
            startsWith('Status: $version'),
            reason:
                "$name's README quotes a different version than its "
                'pubspec declares ($version). The one number in the status '
                'line is the one number that is checked.',
          );

          final rest = status!.substring('Status: $version'.length);
          expect(
            rest,
            isNot(contains(RegExp(r'\d'))),
            reason:
                "$name's status paragraph contains a number beyond the "
                'version. Test counts and surface counts go stale the day '
                'they are written and nothing fails when they do — state the '
                'version and a qualitative state, and leave counts to the '
                'suite that owns them. Detail that needs numbers belongs in '
                'a paragraph below the blank line.',
          );
        });

        test('carries the BSD-3 text, not just the claim', () {
          // The README line and this file say the same thing at two strengths.
          // BSD-3's first two conditions travel with the notice, so a package
          // that ships the sentence without the text has made a claim it does
          // not grant. The text is the workspace's one BSD-3 text — the one
          // `tom_core_storage` carries — byte for byte.
          final license = File(p.join(package.path, 'LICENSE'));
          expect(
            license.existsSync(),
            isTrue,
            reason:
                "$name claims BSD-3-Clause in its README and ships "
                'no LICENSE. Copy the text every other package carries.',
          );
          expect(
            license.readAsStringSync(),
            _bsdText,
            reason:
                "$name's LICENSE is not the workspace's BSD-3 text "
                '(tom_ai/core/tom_core_storage/LICENSE).',
          );
        });
      });
    }

    test('every package carries byte-identical licence text', () {
      // One licence, one text. Divergent copies are how a repo ends up
      // unable to say which version it grants under — and a per-package
      // check cannot see it, because each file is individually valid.
      final texts = {
        for (final package in packages)
          p.basename(package.path): File(
            p.join(package.path, 'LICENSE'),
          ).readAsStringSync(),
      };
      expect(
        texts.values.toSet(),
        hasLength(1),
        reason:
            'the packages carry differing LICENSE texts: '
            '${texts.entries.map((e) => "${e.key} "
                "(${e.value.length} bytes)").join(", ")}',
      );
    });

    test('the repository root carries the same licence text', () {
      // A repository is conveyed as a repository: a clone or a tarball whose
      // top level states no terms sends the reader into a subdirectory to
      // find any. The per-package files cover a package extracted on its own;
      // this covers the tree as a whole, and holds it to the same bytes.
      final root = File(p.join(_repoRoot.path, 'LICENSE'));
      expect(
        root.existsSync(),
        isTrue,
        reason:
            'the repository root has no LICENSE. Copy the text every '
            'package carries.',
      );
      final differing = [
        for (final package in packages)
          if (File(p.join(package.path, 'LICENSE')).readAsStringSync() !=
              root.readAsStringSync())
            p.basename(package.path),
      ];
      expect(
        differing,
        isEmpty,
        reason:
            'the root LICENSE differs from the text in: '
            '${differing.join(", ")}',
      );
    });

    test('the repository README names the licence file it relies on', () {
      final readme = File(
        p.join(_repoRoot.path, 'README.md'),
      ).readAsStringSync();
      expect(readme, contains('BSD-3-Clause'));
      expect(readme, isNot(contains('GPL-3.0-or-later')));
      expect(
        readme,
        contains('[`LICENSE`](LICENSE)'),
        reason:
            'the root README states the licence and should point at '
            'the text that grants it',
      );
    });
  });
}
