/// kpass3 — no GPL-family package in any Webwork lock, and every package a
/// Webwork package ships carries a licence a BSD-3 product can take in.
///
/// Webwork is BSD-3 (kpass3, the user's decision in tom_core `tsmlic6`). What
/// keeps it so is not its own `LICENSE` files — those are
/// `wonecodeprpb4_package_readme_test.dart`'s — but the work it links: one
/// GPL, AGPL or LGPL package in a resolved graph and the shipped application
/// is no longer BSD-3 alone. The LGPL counts here as the GPL does: an
/// ahead-of-time build cannot honour its relinking requirement (LGPL-3.0 §4).
///
/// Two checks, over every package of the repository that has been resolved:
///
/// - **L1, the locks.** Every package in every `pubspec.lock`, dev
///   dependencies included — a lock is what a checkout resolves, and a GPL
///   package in it is one `dependencies:` edit away from shipping — is read
///   through the package's own resolution and its licence file classified by
///   `tom_test_support`'s licence audit. A GNU-family licence fails, unless
///   [statedExceptions] names the package, the todo that removes it and the
///   locks it may be in.
/// - **L2, what ships.** The packages each `tom_webwork_*` package links
///   through `dependencies:` carry a licence file, and it is permissive or
///   MPL-2.0. MPL-2.0 is file-level copyleft that a BSD-3 product may link,
///   provided its notice says where the covered files' source is — so every
///   MPL-2.0 package must be named in `THIRD_PARTY.md`.
///
/// A package that has not been resolved cannot be checked, and that is a
/// failure: an unread graph is an unverified boundary, not a clean one.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_test_support/licence_audit.dart';
import 'package:tom_test_support/roots.dart';
import 'package:yaml/yaml.dart';

/// GNU-family packages that are in a Webwork lock today: the todo that removes
/// each, and the only locks it may be found in. THIRD_PARTY.md states each one.
/// None is today; dcli, which brought LGPL-3.0 `ini`, is `tom_dcli`, the fork
/// without it, both directly and under `tom_build_base`.
const statedExceptions = <String, ({String todo, Set<String> locks})>{};

/// Packages that are tooling, not product: their dependencies ship nowhere.
const _tooling = {'tom_webwork_build', 'tom_webwork_testkit'};

final Directory _repoRoot = tomFindRepositoryRoot();

/// The repository's packages that carry a lock, by directory name.
List<String> _lockedPackages() => [
  for (final entity in _repoRoot.listSync().whereType<Directory>())
    // A probe (`buildkit_skip.yaml`) is never shipped. A lock without a
    // pubspec is no package: an ignored leftover of a retired one, which a
    // clone can hold (bigbeast held `webwork_app/pubspec.lock`).
    if (File(p.join(entity.path, 'pubspec.lock')).existsSync() &&
        File(p.join(entity.path, 'pubspec.yaml')).existsSync() &&
        !File(p.join(entity.path, 'buildkit_skip.yaml')).existsSync())
      p.basename(entity.path),
]..sort();

/// The resolved package roots of the package in [package], read from its
/// package configuration.
Map<String, Directory> _resolved(String package) {
  final config = File(
    p.join(_repoRoot.path, package, '.dart_tool', 'package_config.json'),
  );
  if (!config.existsSync()) {
    throw StateError(
      '$package has a pubspec.lock but no .dart_tool/package_config.json: run '
      '`flutter pub get` there, so its packages can be read. An unread graph '
      'is an unverified licence boundary, not a clean one.',
    );
  }
  final decoded = jsonDecode(config.readAsStringSync()) as Map<String, dynamic>;
  return {
    for (final entry in (decoded['packages'] as List).cast<Map>())
      entry['name'] as String: Directory.fromUri(
        config.uri.resolve(entry['rootUri'] as String),
      ),
  };
}

/// The package names a lock records, SDK packages excluded.
Set<String> _lockNames(String package) {
  final lock =
      loadYaml(
            File(
              p.join(_repoRoot.path, package, 'pubspec.lock'),
            ).readAsStringSync(),
          )
          as YamlMap;
  final packages = lock['packages'] as YamlMap? ?? YamlMap();
  return {
    for (final entry in packages.entries)
      if ((entry.value as YamlMap)['source'] != 'sdk') entry.key as String,
  };
}

void main() {
  final locked = _lockedPackages();
  final thirdParty = File(
    p.join(_repoRoot.path, 'THIRD_PARTY.md'),
  ).readAsStringSync();

  test('KPASS3-L1: no GPL, AGPL or LGPL package in any lock beyond the '
      'stated exceptions [1113]', () {
    // Anti-vacuity: the composition roots are among the locks read.
    expect(locked, containsAll(['tom_webwork_app', 'tom_webwork_web']));
    final found = <String, Set<String>>{};
    var read = 0;
    for (final package in locked) {
      final resolved = _resolved(package);
      for (final name in _lockNames(package)) {
        final root = resolved[name];
        if (root == null) continue; // in the lock, pruned by the resolution
        final file = tomLicenceFileOf(root);
        if (file == null) continue; // L2's concern, for what ships
        read++;
        if (tomIsGplFamily(file.readAsStringSync())) {
          found.putIfAbsent(name, () => {}).add(package);
        }
      }
    }
    expect(read, greaterThan(200), reason: 'the walk read the locks');
    final unstated = {
      for (final entry in found.entries)
        if (statedExceptions[entry.key] == null ||
            !statedExceptions[entry.key]!.locks.containsAll(entry.value))
          entry.key: entry.value,
    };
    expect(
      unstated,
      isEmpty,
      reason:
          'a GNU-family licence entered a Webwork lock: '
          '${unstated.entries.map((e) => '${e.key} (in ${e.value.join(', ')})').join('; ')}. '
          'Webwork is BSD-3; a GPL, AGPL or LGPL package may not be linked.',
    );
    // A stated exception that no lock holds any more is stale: drop it.
    expect(
      statedExceptions.keys.where((name) => !found.containsKey(name)),
      isEmpty,
      reason: 'an exception is listed for a package no lock holds',
    );
  });

  test(
    'KPASS3-L2: every package a Webwork package links carries a licence '
    'it admits, and every MPL-2.0 one is stated in THIRD_PARTY.md [1113]',
    () {
      final problems = <String>[];
      final mpl = <String, Set<String>>{};
      var walked = 0;
      for (final package in locked) {
        if (!package.startsWith('tom_webwork_') || _tooling.contains(package)) {
          continue;
        }
        final linked = tomLinkedPackages(package, _resolved(package));
        walked += linked.length;
        final audit = tomAuditLicences(
          [
            for (final entry in linked)
              if (!statedExceptions.containsKey(entry.name)) entry,
          ],
          admitted: {...TomLicence.permissive, TomLicence.mpl2},
        );
        problems.addAll(audit.problems.map((m) => '$package: $m'));
        for (final entry in audit.granted.entries) {
          if (entry.value == TomLicence.mpl2) {
            mpl.putIfAbsent(entry.key, () => {}).add(package);
          }
        }
      }
      expect(walked, greaterThan(200), reason: 'the walk followed the graphs');
      expect(problems.toSet(), isEmpty, reason: problems.toSet().join('\n'));
      // Anti-vacuity: the one MPL dependency Webwork chose is found as MPL.
      expect(mpl.keys, contains('appflowy_editor'));
      final unstated = mpl.keys.where((n) => !thirdParty.contains('`$n`'));
      expect(
        unstated,
        isEmpty,
        reason:
            'MPL-2.0 packages that THIRD_PARTY.md does not name: '
            '${unstated.join(', ')} — state each with where its source is.',
      );
    },
  );

  test('KPASS3-L3: each stated exception is in THIRD_PARTY.md with the todo '
      'that removes it [1113]', () {
    for (final entry in statedExceptions.entries) {
      expect(thirdParty, contains('`${entry.key}`'), reason: entry.key);
      expect(thirdParty, contains(entry.value.todo), reason: entry.key);
    }
  });
}
