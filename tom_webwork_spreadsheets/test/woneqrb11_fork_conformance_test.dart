/// woneqrb11 — the `pluto_grid` fork differs from its upstream release only
/// by the commits recorded for it.
///
/// This package consumes `pluto_grid` from the `al-the-bear/tom_pluto_grid`
/// fork for one thing: per-row heights (D7 §6), which upstream 8.1.0 lacks.
/// A fork's content is recorded in `pluto_grid_fork.yaml` and this test holds
/// the pin to it, as `tom_webwork_documents` holds its `appflowy_editor` fork
/// (WONEQR44-10): the commits between the recorded upstream base and the
/// pinned commit are **exactly** the recorded ones, in order.
///
/// **No network.** The pinned commit comes from `pubspec.lock` (or, without a
/// lock, from the pubspec's branch as the checkout knows it), and the history
/// from a local repository: `TOM_PLUTO_GRID_FORK` when set, else a checkout
/// at `opensource/tom_pluto_grid` beside any ancestor of this package, else
/// the pub cache's git mirror of the fork. With none of them the test is
/// skipped and says why — it never fetches.
///
/// Every `git` it spawns reads a local repository and returns in well under a
/// second; the deadline is thirty times that, for a cold disk.
@Timeout(Duration(seconds: 30))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

/// What `pluto_grid_fork.yaml` records.
class ForkRecord {
  ForkRecord(this.url, this.branch, this.base, this.version, this.commits);

  factory ForkRecord.read(File file) {
    final yaml = loadYaml(file.readAsStringSync()) as YamlMap;
    final upstream = yaml['upstream'] as YamlMap;
    return ForkRecord(
      yaml['url'] as String,
      yaml['branch'] as String,
      upstream['base'] as String,
      '${upstream['version']}',
      [
        for (final commit in yaml['commits'] as YamlList)
          (
            sha: (commit as YamlMap)['sha'] as String,
            subject: commit['subject'] as String,
          ),
      ],
    );
  }

  final String url;
  final String branch;
  final String base;
  final String version;
  final List<({String sha, String subject})> commits;
}

/// The `pluto_grid` dependency as the pubspec and the lock state it.
({String url, String ref, String? resolved}) pinned() {
  final pubspec = loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
  final git =
      ((pubspec['dependencies'] as YamlMap)['pluto_grid'] as YamlMap)['git']
          as YamlMap;
  String? resolved;
  final lock = File('pubspec.lock');
  if (lock.existsSync()) {
    final packages =
        (loadYaml(lock.readAsStringSync()) as YamlMap)['packages'] as YamlMap;
    final description =
        (packages['pluto_grid'] as YamlMap)['description'] as YamlMap;
    resolved = description['resolved-ref'] as String?;
  }
  return (
    url: git['url'] as String,
    ref: git['ref'] as String,
    resolved: resolved,
  );
}

ProcessResult git(String repo, List<String> args) =>
    Process.runSync('git', ['-C', repo, ...args]);

bool hasCommit(String repo, String rev) =>
    git(repo, ['cat-file', '-e', '$rev^{commit}']).exitCode == 0;

/// Every local repository that may hold the fork's history, in the order
/// they are preferred.
List<String> candidateRepositories() {
  final out = <String>[];
  final env = Platform.environment['TOM_PLUTO_GRID_FORK'];
  if (env != null && env.isNotEmpty) out.add(env);
  var dir = Directory.current.absolute;
  while (true) {
    final checkout = '${dir.path}/opensource/tom_pluto_grid';
    if (Directory(checkout).existsSync()) out.add(checkout);
    if (dir.parent.path == dir.path) break;
    dir = dir.parent;
  }
  final home =
      Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
  final pubCache =
      Platform.environment['PUB_CACHE'] ??
      (Platform.isWindows
          ? '${Platform.environment['LOCALAPPDATA']}/Pub/Cache'
          : '$home/.pub-cache');
  final cache = Directory('$pubCache/git/cache');
  if (cache.existsSync()) {
    for (final entry in cache.listSync()) {
      if (entry is Directory &&
          entry.path
              .split(Platform.pathSeparator)
              .last
              .startsWith('tom_pluto_grid-')) {
        out.add(entry.path);
      }
    }
  }
  return out;
}

/// The first candidate holding both [base] and the pinned commit, with that
/// commit; or the reason there is none.
({String? repo, String? commit, String? why}) locate(
  ForkRecord record,
  ({String url, String ref, String? resolved}) pin,
) {
  final candidates = candidateRepositories();
  if (candidates.isEmpty) {
    return (
      repo: null,
      commit: null,
      why:
          'no local copy of the fork: set TOM_PLUTO_GRID_FORK, check it out '
          'at opensource/tom_pluto_grid, or run `flutter pub get` so the pub '
          'cache holds its git mirror',
    );
  }
  for (final repo in candidates) {
    final commit =
        pin.resolved ??
        [
          for (final rev in ['origin/${pin.ref}', pin.ref])
            if (git(repo, [
                  'rev-parse',
                  '--verify',
                  '-q',
                  '$rev^{commit}',
                ]).exitCode ==
                0)
              (git(repo, ['rev-parse', '$rev^{commit}']).stdout as String)
                  .trim(),
        ].firstOrNull;
    if (commit != null &&
        hasCommit(repo, commit) &&
        hasCommit(repo, record.base)) {
      return (repo: repo, commit: commit, why: null);
    }
  }
  return (
    repo: null,
    commit: null,
    why:
        'none of ${candidates.join(', ')} holds both the upstream base '
        '${record.base} and the pinned commit ${pin.resolved ?? pin.ref}',
  );
}

void main() {
  final record = ForkRecord.read(File('pluto_grid_fork.yaml'));
  final pin = pinned();
  final found = locate(record, pin);

  group(
    'WONEQRB11-6: the pluto_grid fork carries only its recorded commits',
    () {
      test(
        'WONEQRB11-6a: the pubspec pins the recorded fork and branch [1005]',
        () {
          expect(pin.url, record.url);
          expect(pin.ref, record.branch);
          expect(
            record.commits,
            isNotEmpty,
            reason: 'a fork that carries nothing is no reason to fork',
          );
          if (pin.resolved != null) {
            expect(
              pin.resolved,
              record.commits.last.sha,
              reason:
                  'the lock resolves to the newest recorded commit; a pin '
                  'past it carries a commit the record does not name',
            );
          }
        },
      );

      test('WONEQRB11-6b: base..pin is exactly the recorded commits, in order '
          '[1005]', () {
        final repo = found.repo!;
        final listed = git(repo, [
          'rev-list',
          '--reverse',
          '--first-parent',
          '${record.base}..${found.commit}',
        ]);
        expect(listed.exitCode, 0, reason: '${listed.stderr}');
        final shas = (listed.stdout as String)
            .split('\n')
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .toList();
        expect(
          shas,
          [for (final c in record.commits) c.sha],
          reason:
              'the fork differs from upstream ${record.version} by the '
              'recorded commits and nothing else (checked in $repo)',
        );
        for (final commit in record.commits) {
          final subject =
              (git(repo, ['log', '-1', '--format=%s', commit.sha]).stdout
                      as String)
                  .trim();
          expect(subject, commit.subject, reason: commit.sha);
        }
        // The base is the upstream release the record names.
        final pubspec =
            git(repo, ['show', '${record.base}:pubspec.yaml']).stdout as String;
        expect(
          (loadYaml(pubspec) as YamlMap)['version'].toString(),
          record.version,
        );
      }, skip: found.why);
    },
  );
}
