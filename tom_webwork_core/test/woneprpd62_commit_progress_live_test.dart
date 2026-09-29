/// woneprpd62 — commit progress, against an upload that takes seconds.
///
/// `woneprpc54_commit_progress_test.dart` pins that the reports happen, in
/// what order and with what values. Its backend answers instantly, so every
/// report lands in the same instant. What the reports are FOR is a transfer
/// that takes long enough to be mistaken for a hang, and only a real one shows
/// whether they arrive spread over it or bunched at its end.
///
/// The figures are at the end of this header; a run prints its own.
///
/// ```bash
/// export GITHUB_TEST_TOKEN=…                   # Contents: read & write
/// export GITHUB_TEST_REPO=owner/repo           # optional; workspace default
/// dart test test/woneprpd62_commit_progress_live_test.dart
/// ```
///
/// **Which credential.** Contents: read & write on the scratch repository.
/// This suite creates a branch per run, so `GitHubLiveBranch` refuses a
/// classic PAT carrying `repo` unless `WEBWORK_ALLOW_WIDE_TOKEN=1` is set.
/// See `support/github_live_config.dart`.
///
/// **It uploads about 53 MiB**, because the question is about objects large
/// enough to take seconds and has no small version. Without a token it is
/// skipped, and says so on the line that reports it.
///
/// Serialised against every other live suite by `tool/run_live_tests.dart`
/// and, for every other way of starting it, by [LiveGitHubLock].
///
/// ## Measured
///
/// 2026-09-30, from mbp, three runs. Milliseconds between the report that
/// names an object and the next report:
///
/// | | object | run 1 | run 2 | run 3 |
/// |---|---|---|---|---|
/// | three objects, one commit | 2 MiB | 1946 | 1920 | 2475 |
/// | | 4 MiB | 2543 | 3051 | 2486 |
/// | | 8 MiB | 3937 | 3612 | 3201 |
/// | | then tree, commit, ref | 5175 | 5233 | 5136 |
/// | one object | 39 MiB | 8254 | 6620 | 8343 |
/// | | then tree, commit, ref | 4673 | 4860 | 4932 |
///
/// What that says:
///
/// * **The reports are spread over the transfer.** Nothing is bunched at the
///   end: each object holds the bar for as long as it takes to send.
/// * **An interval is not proportional to its object.** Four times the bytes
///   took 1.3 to 2 times as long, and in one run 2 MiB and 4 MiB took the
///   same. Each upload costs a second or more before a byte of
///   it counts, so an interval is a fixed part plus the object. The suite
///   asserts that a larger object takes longer, and not a ratio.
/// * **Throughput was 4.7 to 5.9 MiB/s on the large object**, against the
///   ~1.5 MiB/s woneprpb15 timed in August. A near-ceiling asset was 7 to 8
///   seconds that day and not 27. It is a property of the day and the
///   connection; the design does not depend on which.
/// * **About five seconds pass after the last object**, while the tree, the
///   commit and the ref are written, whatever the size of the save. That is
///   the state a report with no `currentPath` stands for, and for a small
///   save it is most of the save.
/// * **No request was refused in any run**, so a re-sent upload was not
///   seen live. `woneprpd62_retried_upload_reports_once_test.dart` holds that
///   one offline.
@Timeout(Duration(minutes: 30))
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import 'support/github_live.dart';

const mib = 1024 * 1024;

/// Incompressible, as an image is.
Uint8List noise(int bytes, int seed) {
  final random = Random(seed);
  final out = Uint8List(bytes);
  for (var i = 0; i < bytes; i++) {
    out[i] = random.nextInt(256);
  }
  return out;
}

/// One report and when it arrived, counted from the start of the commit.
typedef Seen = ({WebworkCommitProgress progress, Duration at});

String rate(int bytes, Duration took) => took.inMilliseconds == 0
    ? 'instant'
    : '${(bytes / mib / (took.inMilliseconds / 1000)).toStringAsFixed(2)} '
        'MiB/s';

void main() {
  final config = GitHubLiveConfig.fromEnvironment();
  if (config == null) {
    registerLiveSkip('D62L', 'commit progress over a real upload');
    return;
  }

  late GitHubApiClient client;
  late GitHubLiveBranch branch;
  var branchMade = false;
  late WebworkGitHubStorage storage;
  late LiveGitHubLock lock;

  setUpAll(() async {
    lock = await LiveGitHubLock.acquire('woneprpd62-commit-progress');
    client = GitHubApiClient(token: config.token);
    branch = await GitHubLiveBranch.create(
      client,
      repoSlug: config.repo,
      suite: 'd62',
    );
    branchMade = true;
    storage = WebworkGitHubStorage.withClient(client);
  });

  tearDownAll(() async {
    if (branchMade) await branch.dispose();
    storage.close();
    await lock.release();
  });

  /// Commits [writes] and returns every report with its arrival time, and
  /// when the commit itself returned.
  Future<({List<Seen> reports, Duration done})> commit(
    String path,
    Map<String, Uint8List> writes,
  ) async {
    final reports = <Seen>[];
    final clock = Stopwatch()..start();
    await storage.commit(
      branch.locator(path),
      WebworkChangeset(writes: writes),
      message: 'd62: $path',
      onProgress: (progress) =>
          reports.add((progress: progress, at: clock.elapsed)),
    );
    return (reports: reports, done: clock.elapsed);
  }

  test(
    'D62L-1: over a multi-megabyte changeset the reports arrive spread over '
    'the transfer, and a larger object holds the bar longer [0930]',
    () async {
      final sizes = {'a-2.bin': 2 * mib, 'b-4.bin': 4 * mib, 'c-8.bin': 8 * mib};
      final run = await commit('d62/bundle.webwork', {
        for (final entry in sizes.entries)
          entry.key: noise(entry.value, entry.value),
      });
      final reports = run.reports;

      // One per object, then one with nothing in flight. A request the retry
      // policy re-sent must not report twice.
      expect(reports, hasLength(sizes.length + 1));
      expect(reports.last.progress.currentPath, isNull);
      expect(reports.last.progress.bytesCompleted, 14 * mib);

      final took = <String, Duration>{};
      for (var i = 0; i < sizes.length; i++) {
        final named = reports[i].progress;
        expect(sizes.keys, contains(named.currentPath));
        expect(named.currentBytes, sizes[named.currentPath]);
        took[named.currentPath!] = reports[i + 1].at - reports[i].at;
      }

      print('D62L-1 three objects in one commit, '
          '${run.done.inMilliseconds} ms in all:');
      for (final entry in sizes.entries) {
        final t = took[entry.key]!;
        print('  ${entry.key}: ${entry.value ~/ mib} MiB, reported '
            '${t.inMilliseconds} ms before the next — '
            '${rate(entry.value, t)}');
      }
      print('  after the last object: '
          '${(run.done - reports.last.at).inMilliseconds} ms for tree, '
          'commit and ref');

      // Spread, not bunched: the last report is not the first one's
      // neighbour, and the larger object held the bar longer.
      expect(reports.last.at - reports.first.at,
          greaterThan(const Duration(seconds: 1)),
          reason: 'fourteen megabytes went by in under a second, so the '
              'upload is not where a save spends its time');
      // Longer, and not four times longer: every upload costs a fixed part
      // before its bytes count, so the ratio is not asserted. Measured at 2.0,
      // 1.9 and 1.3 for four times the bytes.
      expect(took['c-8.bin']!, greaterThan(took['a-2.bin']!),
          reason: 'the 8 MiB object did not hold the bar longer than the '
              '2 MiB one, so an interval is measuring something other than '
              'the object that sat in it');
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );

  test(
    'D62L-2: a single object near the ceiling gives exactly two reports, '
    'seconds apart — one naming it, one with nothing in flight [0930]',
    () async {
      const size = 39 * mib;
      expect(size, lessThan(WebworkGitHubStorage.maxBlobBytes));
      final run = await commit('d62/asset.webwork.kdbx', {
        WebworkChangeset.containerPath: noise(size, 62),
      });
      final reports = run.reports;

      expect(reports, hasLength(2));
      expect(reports.first.progress.currentBytes, size);
      expect(reports.first.progress.bytesCompleted, 0);
      expect(reports.last.progress.currentPath, isNull);
      expect(reports.last.progress.bytesCompleted, size);

      final gap = reports.last.at - reports.first.at;
      print('D62L-2 one ${size ~/ mib} MiB object: the two reports were '
          '${gap.inMilliseconds} ms apart — ${rate(size, gap)}; '
          '${(run.done - reports.last.at).inMilliseconds} ms more for tree, '
          'commit and ref');

      expect(gap, greaterThan(const Duration(seconds: 3)),
          reason: 'the bar does not move while one object is in flight, and '
              'this is how long it did not move. Under a few seconds, naming '
              'the object would not be needed');
      expect(reports.first.at, lessThan(const Duration(seconds: 2)),
          reason: 'the report naming the object comes before it is sent, '
              'not after');
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
