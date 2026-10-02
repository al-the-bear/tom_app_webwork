/// REPO-WIDE GUARD (app_webwork) — no package in this repository resolves a
/// `tom_*` version behind one already in the pub cache.
///
/// This is `app_webwork`'s own copy of the d4rt repository's
/// `tom_d4rt_ast/test/scc45_resolution_guard_test.dart`, which is the model
/// and carries the history of the defect family; `tom_ai/core` and
/// `tom_ai/ai_build` carry the same copy. What follows states only what this
/// copy needs to be read on its own.
///
/// WHY A FROZEN LOCK MATTERS. `dart pub get` is LOCK-PRESERVING: a lower-bound
/// constraint admits every newer release without ever selecting one once a
/// lock exists. `pubspec.lock` is gitignored, so the staleness is per-machine
/// and invisible in any diff — two hosts run the same suite against different
/// dependency sets and nothing records which. A suite green against a frozen
/// lock certifies a version nobody installs.
///
/// WHAT THIS REPOSITORY HAD, measured 2026-09-22 and re-measured 2026-10-01 by
/// the sweep that added this file: five frozen resolutions in two packages.
/// `tom_webwork_scripts` — the one package that names the interpreter —
/// resolved `tom_d4rt` 1.29.0, a February release, while 1.210.0 was cached;
/// every script it ran and every assertion it made was about an interpreter
/// 181 minor versions behind the one the rest of the workspace runs. `pub
/// upgrade` moved four of the five. The fifth is the one exception below.
///
/// WHY IT LIVES HERE. `tom_webwork_core` is the package every other package
/// depends on and the one suite that always runs; the repository has no
/// repo-level test package, and the README contract test already walks the
/// repository from here for the same reason. The root is found by landmark
/// through the testkit, never by counting `..` (the TEST-ROOT seam).
///
/// MANY GUARDS, NOT ONE. A single workspace guard would need one exception
/// list spanning a dozen repositories with no owner; each repository carries
/// its own copy with its own owner-named list. `_bin/check_frozen_locks.py
/// app_webwork` is the same question asked read-only from outside.
///
/// ZERO NEW DEPENDENCIES, like the model: the lock is parsed by indentation,
/// since it is machine-written and its shape is fixed.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';

/// Only this workspace's own packages: a third-party dependency cannot suffer
/// an unpropagated publish from here.
const _ownedPrefix = 'tom_';

/// Resolutions exempted from FROZENLOCKS-2, keyed `<package>/<dependency>` —
/// one pair, never a whole package, so a second freeze in the same package is
/// still reported. Each entry names the reason it is frozen and who unfreezes
/// it. AN EXCEPTION WITHOUT AN OWNER IS A LEAK: if you add one and cannot name
/// who unfreezes it, find that out first.
///
/// FROZENLOCKS-3 deletes any entry that stops describing a frozen lock.
const Map<String, String> _frozenLockExceptions = <String, String>{
  'tom_webwork_app/tom_d4rt_dcli':
      '1.4.0 while 1.5.0 is cached. 1.5.0 needs `dcli` 10 and so `win32` 6; '
      'the app cannot take that while the `appflowy_editor` fork '
      '(tom/6.2.0-flutter-3.44) pins `file_picker` ^10.2.0, whose releases '
      'below 12 need `win32` 5 (`file_picker` 12 drops `win32`, but changes '
      'the API the fork calls). Its `device_info_plus` pin, the first '
      'blocker, is already widened to <14. Owned by the webwork quest; '
      '`tom_webwork_scripts` floors the package at ^1.4.0 for the same '
      'reason.',
};

/// Below this many distinct cached `tom_*` packages, a pass means nothing: the
/// discriminator can only see a freeze whose newer version is cached here.
const int _minimumCachedPackages = 5;

class _Resolution {
  const _Resolution(this.name, this.source, this.version, this.dependency);
  final String name;
  final String source;
  final String version;

  /// The lock's own classification: `direct main`, `direct dev`, `direct
  /// overridden` or `transitive`.
  final String dependency;

  bool get isDirect => dependency.startsWith('direct');
}

/// Directories whose packages are nobody's to upgrade: build output, the
/// Node payload under `tom_webwork_ai`, and the untracked scratch the suites
/// write under `testlog/` and `ztmp/` — machine state, never a package a
/// reader resolves.
bool _pruned(Directory dir) {
  final name = p.basename(dir.path);
  return name.startsWith('.') ||
      name == 'build' ||
      name == 'node_modules' ||
      name == 'ztmp' ||
      name == 'testlog';
}

/// Every directory under [root] with a pubspec and a lock.
///
/// Walks nested packages too: `tom_webwork_scripts/script_api` carries its own
/// ignored lock, and a guard that inspected only top-level packages would
/// report green through exactly the case that hides.
List<Directory> _packagesUnder(Directory root) {
  final found = <Directory>[];
  void walk(Directory dir, int depth) {
    if (depth > 5 || _pruned(dir)) return;
    if (File(p.join(dir.path, 'pubspec.yaml')).existsSync() &&
        File(p.join(dir.path, 'pubspec.lock')).existsSync()) {
      found.add(dir);
    }
    for (final child in dir.listSync().whereType<Directory>()) {
      walk(child, depth + 1);
    }
  }

  walk(root, 0);
  return found;
}

List<_Resolution> _lockedTomPackages(Directory package) {
  final lock = File(p.join(package.path, 'pubspec.lock'));
  if (!lock.existsSync()) return const [];
  final namePattern = RegExp(r'^  ([A-Za-z0-9_]+):\s*$');
  final fieldPattern = RegExp(
    r'^    (dependency|source|version):\s*"?([^"]*)"?\s*$',
  );
  final out = <_Resolution>[];
  String? current, source, version, dependency;
  void flush() {
    if (current != null &&
        current!.startsWith(_ownedPrefix) &&
        source != null &&
        version != null) {
      out.add(_Resolution(current!, source!, version!, dependency ?? ''));
    }
    current = source = version = dependency = null;
  }

  for (final line in lock.readAsLinesSync()) {
    final name = namePattern.firstMatch(line);
    if (name != null) {
      flush();
      current = name.group(1);
      continue;
    }
    final field = fieldPattern.firstMatch(line);
    if (field == null || current == null) continue;
    switch (field.group(1)) {
      case 'source':
        source = field.group(2);
      case 'version':
        version = field.group(2);
      default:
        dependency = field.group(2);
    }
  }
  flush();
  return out;
}

int _compareVersions(String a, String b) {
  List<int> parts(String v) => v
      .split(RegExp(r'[-+]'))
      .first
      .split('.')
      .map((part) => int.tryParse(part) ?? 0)
      .toList();
  final pa = parts(a), pb = parts(b);
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

/// Pub's own order: `PUB_CACHE` when set and non-empty, then the platform
/// default. The Windows default matters: a guard that looked only at
/// `$HOME/.pub-cache` reports an empty cache there, and so passes blind.
Directory _pubCacheRoot() {
  final explicit = Platform.environment['PUB_CACHE'];
  if (explicit != null && explicit.trim().isNotEmpty) {
    return Directory(explicit);
  }
  if (Platform.isWindows) {
    final local = Platform.environment['LOCALAPPDATA'];
    if (local != null && local.isNotEmpty) {
      return Directory(p.join(local, 'Pub', 'Cache'));
    }
  }
  return Directory(p.join(Platform.environment['HOME'] ?? '', '.pub-cache'));
}

Directory get _hostedCache =>
    Directory(p.join(_pubCacheRoot().path, 'hosted', 'pub.dev'));

String? _newestCachedVersion(String name) {
  final dir = _hostedCache;
  if (!dir.existsSync()) return null;
  final prefix = '$name-';
  final stable = dir
      .listSync()
      .whereType<Directory>()
      .map((d) => p.basename(d.path))
      .where((n) => n.startsWith(prefix))
      .map((n) => n.substring(prefix.length))
      .where((v) => !v.contains('-') && RegExp(r'^\d').hasMatch(v))
      .toList();
  if (stable.isEmpty) return null;
  stable.sort(_compareVersions);
  return stable.last;
}

String _relativeTo(Directory root, Directory dir) =>
    p.relative(dir.path, from: root.path).replaceAll(r'\', '/');

/// Every lock under [root] resolving a hosted `tom_*` older than the cache
/// holds, each line as `PACKAGE locks DEPENDENCY V while W is already in the
/// pub cache`. THE CACHE IS THE DISCRIMINATOR: comparing against a sibling's
/// pubspec cannot tell a frozen lock from an unpublished sibling, while a
/// newer version sitting in the cache proves pub had it and did not take it.
List<String> _staleLocks(Directory root, Map<String, String> exceptions) {
  final out = <String>[];
  for (final package in _packagesUnder(root)) {
    final rel = _relativeTo(root, package);
    for (final res in _lockedTomPackages(package)) {
      if (res.source != 'hosted') continue;
      if (exceptions.containsKey('$rel/${res.name}')) continue;
      final newest = _newestCachedVersion(res.name);
      if (newest != null && _compareVersions(res.version, newest) < 0) {
        out.add(
          '$rel locks ${res.name} ${res.version} while $newest is '
          'already in the pub cache',
        );
      }
    }
  }
  return out;
}

/// The `<package>/<dependency>` key of a [_staleLocks] line.
String _keyOf(String line) {
  final words = line.split(' ');
  return '${words[0]}/${words[2]}';
}

/// Dependency names [package]'s pubspec declares with a `path:` key.
Set<String> _declaredPathDependencies(Directory package) {
  final keyPattern = RegExp(r'^(\s+)([A-Za-z0-9_]+):\s*$');
  final declared = <String>{};
  String? openKey;
  var openIndent = 0;
  final pubspec = File(p.join(package.path, 'pubspec.yaml'));
  for (final raw in pubspec.readAsLinesSync()) {
    final line = raw.split('#').first;
    if (line.trim().isEmpty) continue;
    final indent = line.length - line.trimLeft().length;
    if (openKey != null) {
      if (indent > openIndent) {
        if (line.trimLeft().startsWith('path:')) declared.add(openKey);
        continue;
      }
      openKey = null;
    }
    if (keyPattern.firstMatch(line) case final m?) {
      openKey = m.group(2);
      openIndent = m.group(1)!.length;
    }
  }
  return declared;
}

void main() {
  final root = findWebworkRepoRoot();

  group('frozen locks (app_webwork): resolutions match declarations', () {
    var cachedPackages = 0;

    setUpAll(() {
      final cache = _hostedCache;
      final byPackage = <String, int>{};
      if (cache.existsSync()) {
        for (final entry in cache.listSync().whereType<Directory>()) {
          final dir = p.basename(entry.path);
          if (!dir.startsWith(_ownedPrefix)) continue;
          final dash = dir.lastIndexOf('-');
          if (dash <= 0) continue;
          byPackage.update(
            dir.substring(0, dash),
            (n) => n + 1,
            ifAbsent: () => 1,
          );
        }
      }
      cachedPackages = byPackage.length;
      // Printed on every run: a pass is a statement about THIS machine's cache,
      // and the number is what makes a green interpretable.
      // ignore: avoid_print
      print(
        '[frozen locks] pub-cache sensitivity: '
        '${byPackage.values.fold(0, (a, b) => a + b)} tom_* version '
        'directories across $cachedPackages packages, '
        '${byPackage.values.where((n) => n > 1).length} holding more than '
        'one version.',
      );
    });

    bool canDiscriminate(String caseName) {
      if (cachedPackages >= _minimumCachedPackages) return true;
      markTestSkipped(
        '$caseName cannot answer on this machine: its pub cache '
        'holds $cachedPackages distinct tom_* package(s), below the '
        '$_minimumCachedPackages needed to tell a frozen lock from a current '
        'one. A pass here would be indistinguishable from a clean repo.',
      );
      return false;
    }

    test('FROZENLOCKS-1: no undeclared path resolution [1001]', () {
      final offenders = <String>[];
      for (final package in _packagesUnder(root)) {
        // An overrides file is a declaration too: the two roots unify
        // `tom_vscode_scripting_api` on its path through one.
        if (File(p.join(package.path, 'pubspec_overrides.yaml')).existsSync()) {
          continue;
        }
        final declared = _declaredPathDependencies(package);
        for (final res in _lockedTomPackages(package)) {
          // DIRECT only: a transitive source is decided by the dependency
          // that declares it. Every package here path-links core, and core
          // path-links `tom_forge_core` and `tom_github_api`, so a lock
          // resolves those from path through core without naming them. The
          // defect this catches — a declaration dropped while the lock keeps
          // resolving the path — is always a direct dependency.
          if (!res.isDirect) continue;
          if (res.source == 'path' && !declared.contains(res.name)) {
            offenders.add(
              '${_relativeTo(root, package)} resolves ${res.name} '
              'from path (${res.version}) but declares no path dependency',
            );
          }
        }
      }
      expect(
        offenders,
        isEmpty,
        reason:
            'These test against a local working tree while their '
            'pubspec advertises a published version. Run `pub get` in each; '
            'pub discards a path resolution the pubspec no longer declares.\n'
            '${offenders.join('\n')}',
      );
    });

    test('FROZENLOCKS-2: no lock is behind a version already in the pub '
        'cache [1001]', () {
      if (!canDiscriminate('FROZENLOCKS-2')) return;
      final offenders = _staleLocks(root, _frozenLockExceptions);
      expect(
        offenders,
        isEmpty,
        reason:
            '`pub get` is lock-preserving, so these locks were passed '
            'over by a resolution that had the newer version on hand.\n'
            'REMEDY: `dart pub upgrade` (or `flutter pub upgrade`) in each '
            'package, AND in every nested package under it; then run the '
            'suite. If an upgrade does NOT move a version, the cause is the '
            'other one — a constraint holding it, or unpublished work in the '
            'sibling working tree — and the fix is to raise or publish, not '
            'to re-resolve.\n${offenders.join('\n')}',
      );
    });

    test('FROZENLOCKS-3: every exception is still load-bearing [1001]', () {
      if (!canDiscriminate('FROZENLOCKS-3')) return;
      // Measured with NO exceptions applied: the question is which pairs are
      // still frozen, and the exception list would hide exactly those.
      final stillFrozen = _staleLocks(root, const {}).map(_keyOf).toSet();
      final obsolete = _frozenLockExceptions.keys.toSet().difference(
        stillFrozen,
      );
      expect(
        obsolete,
        isEmpty,
        reason:
            'Exempted but no longer frozen — the exemption now grants '
            'only the right to freeze again unnoticed. Delete: '
            '${obsolete.join(', ')}',
      );
    });
  });
}
