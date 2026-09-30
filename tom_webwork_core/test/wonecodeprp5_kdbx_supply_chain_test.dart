/// One KDBX implementation, asserted rather than assumed.
///
/// Arc obligation 7 says there is exactly one KDBX implementation in the
/// product. That is normally read as a *code* rule — don't write a second
/// parser — but it has a supply-chain form that no code review catches: a
/// second `kdbx` source (another fork, a path override, a pub.dev pin in a
/// sibling package) yields two implementations in the same build while every
/// import still reads `package:kdbx/kdbx.dart`.
///
/// wonecodeprp5 was filed on the belief that this had already happened —
/// that `al-the-bear/tom_kdbx` and `al-the-bear/tom_kdbx.dart` were two forks
/// drifting apart. They are one repository (id 1155216085) reachable under two
/// names, because GitHub keeps a redirect from the pre-rename name. The belief
/// was wrong, but it was *plausible* precisely because nothing in the tree
/// could have contradicted it. This suite is what contradicts it.
///
/// Two things are checked, and the second is the one that matters:
///
/// 1. The declared source is the surviving fork at the expected ref, spelled
///    with the repository's **own** name. A redirect that becomes load-bearing
///    is a dependency on GitHub's willingness to keep it.
/// 2. **No other package in the repo names `kdbx` at all** — not as a
///    dependency, not as an override. `tom_webwork_core` is the single seam
///    (`tom_webwork_kdbx.dart`); every other package reaches KDBX through it or
///    not at all. Both scans read `pubspec_overrides.yaml` as well as
///    `pubspec.yaml`, because an override is the one place a second source can
///    appear without any dependency block changing.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart' as yaml;

import 'package:tom_webwork_testkit/workspace_roots.dart';

/// The one repository the product's KDBX implementation comes from.
///
/// `tom_kdbx.dart` is deliberately NOT accepted: it is the pre-rename name and
/// survives only as a redirect (see the library comment).
const kdbxRepoUrl = 'https://github.com/al-the-bear/tom_kdbx.git';

/// The fork branch carrying this product's patch series on upstream 2.4.2 —
/// `KdbxObjectUuidControl.assignUuid` and `KdbxCustomData.remove`. Pinned, not
/// floating: an unpinned ref would let the one dependency the product cannot
/// swap change under it silently.
///
/// Named for the series rather than for a patch. It was
/// `tom/2.4.2-export-internal` while the series was one commit that exported
/// internal API; `remove` *adds* API, so that name would have become a claim
/// the branch no longer honoured — and a pin is the one place a reader learns
/// what the fork does.
const kdbxRepoRef = 'tom/2.4.2-patches';

/// The repo root — `app_webwork/`, found by its `tom_repository.yaml` rather
/// than by counting `..` from wherever the runner was started.
Directory get repoRoot => findWebworkRepoRoot();

/// Every `pubspec.yaml` in the repo, one per package.
List<File> get packagePubspecs => repoRoot
    .listSync()
    .whereType<Directory>()
    .map((d) => File(p.join(d.path, 'pubspec.yaml')))
    .where((f) => f.existsSync())
    .toList()
  ..sort((a, b) => a.path.compareTo(b.path));

/// Every `pubspec_overrides.yaml` in the repo.
///
/// Scanned rather than banned. This group used to assert that no such file
/// existed anywhere, which was a cheap stand-in for the claim the library
/// comment actually makes — *no other package names `kdbx`, not as a
/// dependency and not as an override* — and it held only while no package
/// needed an override for any other reason. `tom_webwork_forge` does: reaching
/// `tom_forge_ui` pulls in `tom_md_editor`, which takes `tom_doc_scanner` as a
/// path dependency while `tom_doc_specs` declares the same published package as
/// hosted, and pub will not unify two sources for one package. Nothing there
/// reaches for an unpublished API, which is the thing the workspace rule
/// forbids.
///
/// So the file is allowed and its *contents* are checked, in both scans below.
/// That is strictly stronger than the ban was: an override naming `kdbx` was
/// previously prevented only by the file not existing, and would have gone
/// unnoticed the moment one did.
List<File> get packageOverrides => repoRoot
    .listSync()
    .whereType<Directory>()
    .map((d) => File(p.join(d.path, 'pubspec_overrides.yaml')))
    .where((f) => f.existsSync())
    .toList()
  ..sort((a, b) => a.path.compareTo(b.path));

yaml.YamlMap loadYaml(File file) =>
    yaml.loadYaml(file.readAsStringSync()) as yaml.YamlMap;

void main() {
  group('WONECODEPRP5-1 the declared kdbx source', () {
    late yaml.YamlMap pubspec;

    setUpAll(() {
      pubspec = loadYaml(File('pubspec.yaml'));
    });

    test('is a git dependency on the surviving fork at the pinned ref', () {
      final kdbx = (pubspec['dependencies'] as yaml.YamlMap)['kdbx'];
      expect(
        kdbx,
        isA<yaml.YamlMap>(),
        reason: 'kdbx must be a git dependency, not a version string: the '
            'assignUuid export is not on pub.dev yet.',
      );
      final git = (kdbx as yaml.YamlMap)['git'] as yaml.YamlMap;
      expect(git['url'], kdbxRepoUrl);
      expect(git['ref'], kdbxRepoRef);
    });

    test('spells the repository\'s own name, not the rename redirect', () {
      // Scanned across every package's *declared* git URLs rather than one
      // file's raw text: a comment is allowed to name the wrong spelling in
      // order to warn about it, a dependency is not.
      final offenders = <String>[];
      for (final file in [...packagePubspecs, ...packageOverrides]) {
        final doc = loadYaml(file);
        for (final section in const [
          'dependencies',
          'dev_dependencies',
          'dependency_overrides',
        ]) {
          final deps = doc[section] as yaml.YamlMap?;
          if (deps == null) continue;
          for (final entry in deps.entries) {
            // A dependency value is a version string, a map, or null.
            final spec = entry.value;
            final git = spec is yaml.YamlMap ? spec['git'] : null;
            final url = git is yaml.YamlMap ? git['url'] : git;
            if (url is String && url.contains('tom_kdbx.dart')) {
              // An overrides file carries no `name:`, so the path is the only
              // identifier it has — and the one a reader can act on.
              final where = doc['name'] ?? p.relative(file.path, from: repoRoot.path);
              offenders.add('$where:$section:${entry.key}');
            }
          }
        }
      }
      expect(
        offenders,
        isEmpty,
        reason: 'al-the-bear/tom_kdbx.dart resolves only through a GitHub '
            'rename redirect. It works today and stops working the day a new '
            'repository takes the freed-up name.',
      );
    });

    test('is not redirected by a pubspec_overrides.yaml', () {
      // An overrides file is the one mechanism that can introduce a second
      // kdbx without touching a single pubspec dependency block — which is why
      // this is checked at all, and why it is checked by READING the file
      // rather than by requiring it not to exist (see [packageOverrides]).
      final offenders = <String>[];
      for (final file in packageOverrides) {
        final overrides = loadYaml(file)['dependency_overrides'];
        if (overrides is! yaml.YamlMap) continue;
        for (final name in overrides.keys.cast<String>()) {
          if (name == 'kdbx') {
            offenders.add(
                '${p.relative(file.path, from: repoRoot.path)} overrides $name');
          }
        }
      }
      expect(offenders, isEmpty,
          reason: 'an override is invisible in every dependency block, so a '
              'second kdbx introduced this way would leave both imports '
              'reading package:kdbx/kdbx.dart and nothing else to notice: '
              '${offenders.join(", ")}');
    });
  });

  group('WONECODEPRP5-2 exactly one package names kdbx', () {
    test('and it is tom_webwork_core', () {
      final namers = <String>[];
      for (final file in [...packagePubspecs, ...packageOverrides]) {
        final doc = loadYaml(file);
        final declared = <String>{
          for (final section in const [
            'dependencies',
            'dev_dependencies',
            'dependency_overrides',
          ])
            ...?(doc[section] as yaml.YamlMap?)?.keys.cast<String>(),
        };
        if (declared.contains('kdbx')) {
          namers.add((doc['name'] ??
              p.relative(file.path, from: repoRoot.path)) as String);
        }
      }
      expect(
        namers,
        ['tom_webwork_core'],
        reason: 'KDBX reaches the rest of the product through '
            'tom_webwork_kdbx.dart. A second package naming kdbx directly is '
            'the supply-chain form of a second implementation — and it also '
            'breaks the entry-point split that keeps a plaintext build free of '
            'the GPL dependency.',
      );
    });
  });

  group('WONECODEPRP5-3 the resolved source', () {
    // pubspec.lock is gitignored, so this asserts on whatever `pub get`
    // actually produced rather than on a committed expectation — which is the
    // stronger check of the two: it is the resolution, not the declaration.
    final lock = File('pubspec.lock');

    test('matches the declaration once resolved', () {
      final doc = loadYaml(lock);
      final kdbx = (doc['packages'] as yaml.YamlMap)['kdbx'] as yaml.YamlMap;
      expect(kdbx['source'], 'git');
      final description = kdbx['description'] as yaml.YamlMap;
      expect(description['url'], kdbxRepoUrl);
      expect(description['ref'], kdbxRepoRef);
      expect(
        description['resolved-ref'],
        isA<String>().having((s) => s.length, 'full sha', 40),
        reason: 'A resolved ref proves the branch existed at resolution time.',
      );
    }, skip: lock.existsSync() ? null : 'pubspec.lock absent — run pub get');
  });
}
