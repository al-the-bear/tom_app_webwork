/// One KDBX implementation, asserted rather than assumed.
///
/// Arc obligation 7 says there is exactly one KDBX implementation in the
/// product. That is normally read as a *code* rule — don't write a second
/// parser — but it has a supply-chain form that no code review catches: a
/// second KDBX source (upstream `kpasslib` beside the fork, the retired
/// `kdbx` / `tom_kdbx`, a path override, a second pin in a sibling package)
/// yields two implementations in the same build.
///
/// The product's KDBX library is `tom_kpasslib`, the workspace's MIT fork of
/// `kpasslib` published on pub.dev, under `tom_kdbx_store`'s own KDBX types.
/// Webwork declares neither: `tom_kdbx_store` is the one package that takes
/// `tom_kpasslib`, by version, and its own `test/supply_chain_test.dart` holds
/// that declaration. That no `tom_webwork_*` package imports a KDBX library is
/// the seam audit's KDBX-STORE rule. What is left here is what only this
/// repository can see:
///
/// 1. No pubspec or `pubspec_overrides.yaml` in the repository declares or
///    overrides a KDBX library (`tom_kpasslib`, `kpasslib`, `tom_kdbx`,
///    `kdbx`) — an override is the one place a second source can appear
///    without any dependency block changing.
/// 2. **What this package resolves**, through `tom_kdbx_store`:
///    `tom_kpasslib` from pub.dev, and no `kpasslib`, `tom_kdbx` or `kdbx`
///    beside it.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart' as yaml;

import 'package:tom_test_support/roots.dart';

/// The repo root — `app_webwork/`, found by its `tom_repository.yaml` rather
/// than by counting `..` from wherever the runner was started.
Directory get repoRoot => tomFindRepositoryRoot();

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
/// comment actually makes — *no other package names a KDBX library, not as a
/// dependency and not as an override* — and it held only while no package
/// needed an override for any other reason. `tom_webwork_forge` does: reaching
/// `tom_forge_ui` pulls in `tom_md_editor`, which takes `tom_doc_scanner` as a
/// path dependency while `tom_doc_specs` declares the same published package as
/// hosted, and pub will not unify two sources for one package. Nothing there
/// reaches for an unpublished API, which is the thing the workspace rule
/// forbids.
///
/// So the file is allowed and its *contents* are checked, in both scans below.
/// That is strictly stronger than the ban was: an override naming a KDBX
/// library was
/// previously prevented only by the file not existing, and would have gone
/// unnoticed the moment one did.
List<File> get packageOverrides => repoRoot
    .listSync()
    .whereType<Directory>()
    .map((d) => File(p.join(d.path, 'pubspec_overrides.yaml')))
    .where((f) => f.existsSync())
    .toList()
  ..sort((a, b) => a.path.compareTo(b.path));

/// Every name a KDBX library has gone by in this workspace.
const kdbxLibraries = {'tom_kpasslib', 'kpasslib', 'tom_kdbx', 'kdbx'};

yaml.YamlMap loadYaml(File file) =>
    yaml.loadYaml(file.readAsStringSync()) as yaml.YamlMap;

void main() {
  group('WONECODEPRP5-1 no second KDBX source in the repository', () {
    test('no package declares a KDBX library itself', () {
      // tom_kdbx_store is the one place a KDBX library enters; a package here
      // naming one in any dependency block would be a second way in.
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
          for (final name in deps.keys.cast<String>()) {
            if (kdbxLibraries.contains(name)) {
              // An overrides file carries no `name:`, so the path is the only
              // identifier it has — and the one a reader can act on.
              final where =
                  doc['name'] ?? p.relative(file.path, from: repoRoot.path);
              offenders.add('$where:$section:$name');
            }
          }
        }
      }
      expect(offenders, isEmpty,
          reason: 'only tom_kdbx_store takes the KDBX library; an override in '
              'particular is invisible in every dependency block, so a second '
              'source introduced this way would leave nothing else to notice: '
              '${offenders.join(", ")}');
    });
  });

  group('WONECODEPRP5-3 the resolved source', () {
    // pubspec.lock is gitignored, so this asserts on whatever `pub get`
    // actually produced rather than on a committed expectation — which is the
    // stronger check of the two: it is the resolution, not the declaration.
    final lock = File('pubspec.lock');

    test('is tom_kpasslib from pub.dev, reached through tom_kdbx_store, with '
        'no second KDBX implementation beside it', () {
      final packages = loadYaml(lock)['packages'] as yaml.YamlMap;
      final store = packages['tom_kdbx_store'] as yaml.YamlMap;
      expect(store['source'], 'path',
          reason: 'the workspace takes its own packages by path');
      final kpass = packages['tom_kpasslib'] as yaml.YamlMap;
      expect(kpass['source'], 'hosted');
      expect((kpass['description'] as yaml.YamlMap)['url'], 'https://pub.dev');
      expect(kpass['dependency'], 'transitive',
          reason: 'reached through tom_kdbx_store, never declared here');
      expect((kpass['version'] as String).contains('+tom.'), isTrue,
          reason: 'a release of the fork, not upstream kpasslib');
      for (final other in const ['kpasslib', 'tom_kdbx', 'kdbx']) {
        expect(packages.containsKey(other), isFalse,
            reason: '$other beside tom_kpasslib would be a second KDBX '
                'implementation in one build');
      }
    }, skip: lock.existsSync() ? null : 'pubspec.lock absent — run pub get');
  });
}
