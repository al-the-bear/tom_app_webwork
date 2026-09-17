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
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// The repo root, found by marker file so the test is invocation-independent.
final Directory _repoRoot = _findRepoRoot();

Directory _findRepoRoot() {
  var dir = Directory.current;
  while (!File(p.join(dir.path, 'tom_repository.yaml')).existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError(
          'no tom_repository.yaml above ${Directory.current.path} — the repo '
          'root marker moved, so this test can no longer find the packages');
    }
    dir = parent;
  }
  return dir;
}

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
  final match =
      RegExp(r'^version:\s*(\S+)', multiLine: true).firstMatch(pubspec);
  if (match == null) {
    throw StateError('${p.basename(package.path)}/pubspec.yaml declares no '
        'version, so its README has nothing to agree with');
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

void main() {
  group('WONECODEPRPB4 package README contract', () {
    final packages = _packageDirectories();

    test('the package walk actually found the packages', () {
      // A walk that resolved nothing would make every check below pass
      // vacuously, which is the failure mode this whole file exists to prevent.
      expect(packages.map((d) => p.basename(d.path)),
          contains('tom_webwork_core'));
      expect(packages.length, greaterThanOrEqualTo(7),
          reason: 'fewer packages than the repo has — the walk is not '
              'resolving, so the assertions below guard nothing');
    });

    for (final package in packages) {
      final name = p.basename(package.path);
      final readmeFile = File(p.join(package.path, 'README.md'));

      group(name, () {
        test('has a README', () {
          expect(readmeFile.existsSync(), isTrue,
              reason: '$name declares a pubspec but has no README.md. Every '
                  'package gets one at creation time — this test is what makes '
                  'that true rather than intended.');
        });

        test('is not `flutter create` boilerplate', () {
          final readme = readmeFile.readAsStringSync();
          for (final boilerplate in const [
            'A new Flutter project',
            'docs.flutter.dev/get-started/codelab',
          ]) {
            expect(readme, isNot(contains(boilerplate)),
                reason: "$name's README is still generator output. A README "
                    'that describes Flutter rather than the package is the '
                    'same as no README.');
          }
        });

        test('carries the license line', () {
          final readme = readmeFile.readAsStringSync();
          expect(readme, contains('\nLicense: GPL-3.0-or-later'),
              reason: 'every tom_webwork_* package is GPL-3.0-or-later — a '
                  'hard constraint (the product adopts the kdbx / '
                  'appflowy_editor license), not a default worth restating '
                  'loosely.');
        });

        test('carries a quest-context line', () {
          final readme = readmeFile.readAsStringSync();
          expect(readme, contains('\nQuest context:'),
              reason: 'without it a reader has no route from the package to '
                  'the specification that governs it.');
        });

        test('carries the two mandatory headings', () {
          final readme = readmeFile.readAsStringSync();
          expect(
              readme.contains('\n## Entry point\n') ||
                  readme.contains('\n## Entry points\n'),
              isTrue,
              reason: "$name's README does not say what to import. That is the "
                  'first question a consumer has (D-WONECODEPRP4-1).');
          expect(readme, contains('\n## Example\n'),
              reason: "$name's README shows no worked example. The house style "
                  'makes one mandatory because a library whose use is only '
                  'described has not been shown to be usable.');
        });

        test('status line carries the version and no unchecked number', () {
          final readme = readmeFile.readAsStringSync();
          final status = _statusParagraph(readme);
          expect(status, isNotNull,
              reason: "$name's README has no `Status:` line, so a reader "
                  'cannot tell whether the package is a sketch or shipping.');

          final version = _declaredVersion(package);
          expect(status, startsWith('Status: $version'),
              reason: "$name's README quotes a different version than its "
                  'pubspec declares ($version). The one number in the status '
                  'line is the one number that is checked.');

          final rest = status!.substring('Status: $version'.length);
          expect(rest, isNot(contains(RegExp(r'\d'))),
              reason: "$name's status paragraph contains a number beyond the "
                  'version. Test counts and surface counts go stale the day '
                  'they are written and nothing fails when they do — state the '
                  'version and a qualitative state, and leave counts to the '
                  'suite that owns them. Detail that needs numbers belongs in '
                  'a paragraph below the blank line.');
        });

        test('carries the GPL-3 text, not just the claim', () {
          // The README line and this file say the same thing at two strengths.
          // GPL-3 §4/§5 require the licence text to *accompany* the work, so a
          // package that ships the sentence without the text has made a
          // copyleft claim it does not grant — and overview constraint 3 makes
          // GPL/AGPL a hard rule for every `tom_webwork_*` package, not a
          // preference. Publishing to pub.dev, vendoring, or a source drop
          // would each carry the claim and not the grant.
          //
          // This defect existed in all of them at once, which is what an
          // unchecked convention looks like from the outside.
          final license = File(p.join(package.path, 'LICENSE'));
          expect(license.existsSync(), isTrue,
              reason: "$name claims GPL-3.0-or-later in its README and ships "
                  'no LICENSE. Copy the same text every other package carries.');

          final text = license.readAsStringSync();
          // Length first, because a stub or a one-line SPDX identifier is the
          // shape this check exists to refuse — the requirement is the
          // accompanying text, not a machine-readable label.
          expect(text.length, greaterThan(30000),
              reason: "$name's LICENSE is too short to be the GPL-3 text. An "
                  'SPDX identifier or a stub does not satisfy §4/§5.');
          expect(text, contains('GNU GENERAL PUBLIC LICENSE'));
          expect(text, contains('Version 3, 29 June 2007'));
          // The operative half, not just the cover: a file truncated after the
          // preamble would pass every check above it.
          expect(text, contains('TERMS AND CONDITIONS'));
          expect(text, contains('END OF TERMS AND CONDITIONS'));
        });
      });
    }

    test('every package carries byte-identical licence text', () {
      // One licence, one text. Divergent copies are how a repo ends up
      // unable to say which version it grants under — and a per-package
      // check cannot see it, because each file is individually valid.
      final texts = {
        for (final package in packages)
          p.basename(package.path):
              File(p.join(package.path, 'LICENSE')).readAsStringSync(),
      };
      expect(texts.values.toSet(), hasLength(1),
          reason: 'the packages carry differing LICENSE texts: '
              '${texts.entries.map((e) => "${e.key} "
                  "(${e.value.length} bytes)").join(", ")}');
    });
  });
}
