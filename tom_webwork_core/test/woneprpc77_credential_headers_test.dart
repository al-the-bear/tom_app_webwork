/// woneprpc77 — no live-suite header may instruct a credential this fleet has
/// never held.
///
/// `woneprpb22` established on the wire that `GITHUB_TEST_TOKEN` is a
/// **classic** PAT (`ghp_`, `x-oauth-scopes: gist, notifications, project,
/// repo, write:packages`). Eleven places told the next reader to export a
/// `github_pat_…` fine-grained token instead — one aspiration in
/// `github_live_config.dart`'s own doc, inherited into every suite header that
/// copied it, and into `run_live_tests.dart`.
///
/// That is not a cosmetic slip. It is the running instruction for reproducing
/// an account-gated suite, and it is the exact claim `woneprpb22` had to
/// withdraw (D-WP7-3) after it had already spread. A reader who follows it
/// mints the wrong credential and — because a fine-grained PAT reports no
/// scopes at all — meets a skip or a permission error whose cause is the
/// instruction rather than their setup.
///
/// **Why a guard and not just a correction.** The defect was *inheritance*: one
/// sentence copied ten times. Correcting ten copies without closing the route
/// leaves the eleventh to be written by whoever adds the next live suite, from
/// the nearest neighbour. This is the same reasoning the package-seam audit
/// runs on, one layer out — a rule about prose rather than about imports.
///
/// The rule is narrow on purpose: it forbids *instructing* the unexercised
/// kind, not *mentioning* it. Every corrected header now explains that a
/// fine-grained PAT is the intended credential and has never been held here,
/// and must stay free to say so.
library;

import 'dart:io';

import 'package:test/test.dart';

import 'package:tom_webwork_testkit/workspace_roots.dart';

/// The shell assignment this rule forbids: the token prefix GitHub gives a
/// **fine-grained** PAT.
///
/// **Assembled from adjacent literals so this file does not contain the string
/// it searches for.** The first run of the guard flagged itself, which is the
/// right behaviour from a rule that scans its own directory — and excluding
/// this file would have been the wrong fix, since the file defining a rule is
/// the likeliest one to be copied from. Adjacent string literals concatenate
/// at compile time, so the needle exists at run time and never in the source.
///
/// Matched as an assignment fragment rather than as a bare prefix so the prose
/// here, which has to name the thing in order to explain it, stays free to.
const _instructsFineGrained = 'GITHUB_TEST_TOKEN=' 'github' '_pat_';

/// Files this rule reaches: every `test/` and `tool/` Dart file in every
/// Webwork package, and the testkit's `lib/`.
///
/// Discovered rather than listed, for the reason `discoverLiveSuites` is: a
/// hand-written list is a second register of a set the directory already
/// holds, and the file missing from it would be the next one written.
List<File> _dartFilesUnder(Directory root) {
  if (!root.existsSync()) return const [];
  return root
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
}

void main() {
  group('woneprpc77 credential instructions', () {
    late List<File> scanned;

    setUpAll(() {
      final repo = findWebworkRepoRoot();
      scanned = [
        for (final package in repo.listSync().whereType<Directory>())
          if (package.path.split(Platform.pathSeparator).last
              .startsWith('tom_webwork_')) ...[
            ..._dartFilesUnder(Directory('${package.path}/test')),
            ..._dartFilesUnder(Directory('${package.path}/tool')),
            // The testkit's `lib/` is test support, and holds the contract.
            if (package.path.endsWith('tom_webwork_testkit'))
              ..._dartFilesUnder(Directory('${package.path}/lib')),
          ],
      ];
    });

    test(
        'C77-01: nothing instructs the fine-grained token this fleet has never '
        'held [0922]', () {
      // Anti-vacuity first, and it is not a formality: the walk is over a
      // directory layout, so a renamed package prefix or a moved repo root
      // would leave this asserting nothing about an empty list. A guard that
      // has stopped looking reads exactly like a guard that found nothing.
      expect(scanned.length, greaterThan(50),
          reason: 'the walk found ${scanned.length} files, which is too few to '
              'be this repository — the discovery, not the rule, is what '
              'failed');
      expect(
        scanned.map((f) => f.path),
        contains(contains('github_live_config.dart')),
        reason: 'the contract file itself must be in scope; it is where the '
            'wrong instruction originated',
      );

      final offenders = <String>[];
      for (final file in scanned) {
        if (file.readAsStringSync().contains(_instructsFineGrained)) {
          offenders.add(file.path.split('app_webwork/').last);
        }
      }
      expect(offenders, isEmpty,
          reason: 'these files instruct `$_instructsFineGrained…`, a '
              'fine-grained PAT no fleet host holds. State the PERMISSION the '
              'suite needs and leave the token kind unasserted — see '
              'tom_webwork_testkit/lib/github_live_config.dart, and woneprpd54 '
              'for the '
              'credential that would make the claim true:\n'
              '${offenders.join('\n')}');
    });

    test(
        'C77-02: every live suite that exports a token names a permission '
        'beside it [0922]', () {
      // The positive half. Removing the wrong instruction is not the same as
      // giving the reader the right one, and a bare `GITHUB_TEST_TOKEN=…` with
      // no comment is exactly the state this item would otherwise have left
      // behind: no longer wrong, and no longer useful either.
      final live = scanned.where((f) =>
          f.path.contains('live') && f.path.endsWith('_test.dart'));
      expect(live, isNotEmpty, reason: 'no live suites were discovered');

      final silent = <String>[];
      for (final file in live) {
        for (final line in file.readAsStringSync().split('\n')) {
          if (!line.contains('export GITHUB_TEST_TOKEN=')) continue;
          // A permission, a scope, or an explicit "any token" — anything that
          // tells the reader what the credential has to be able to do.
          final says = RegExp(
            r'read & write|Issues|Contents|Administration|any token|classic|'
            r'github_live_config',
            caseSensitive: false,
          ).hasMatch(line);
          if (!says) {
            silent.add('${file.path.split('app_webwork/').last}: $line');
          }
        }
      }
      expect(silent, isEmpty,
          reason: 'these export lines name no permission:\n'
              '${silent.join('\n')}');
    });
  });
}
