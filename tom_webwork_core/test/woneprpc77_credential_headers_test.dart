/// woneprpc77 — the live suites' credential instructions agree with the
/// credential contract.
///
/// `GITHUB_TEST_TOKEN` is one of two kinds (package:tom_test_support's
/// `github_live.dart`): a **fine-grained** PAT on the scratch repository with
/// the permissions a suite needs (the recommended one), or a **classic** PAT
/// carrying `repo`, which the branch-creating suites accept only together with
/// `TOM_ALLOW_WIDE_TOKEN=1`, because it can write to every repository the
/// account reaches.
///
/// An instruction that contradicts the contract is the running instruction for
/// reproducing an account-gated suite: a reader who follows it meets a skip or
/// a refusal whose cause is the instruction rather than their setup. The
/// defect spreads by inheritance — one sentence copied into every suite header
/// written from the nearest neighbour — so a guard closes the route rather
/// than a one-off correction.
///
///   C77-01 the contract names both kinds and the opt-in; no export line offers
///          a classic PAT for the round-trip token without
///          `TOM_ALLOW_WIDE_TOKEN` (a classic PAT asked for its `project`
///          scope, which no fine-grained token carries, is not the round-trip
///          token's case: that suite applies no refusal)
///   C77-02 every live suite that exports a token names a permission beside it
library;

import 'dart:io';

import 'package:test/test.dart';

import 'package:tom_test_support/roots.dart';

/// Files this rule reaches: every `test/` and `tool/` Dart file in every
/// Webwork package, and the live contract's library in `tom_test_support`.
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

/// The live contract's library in the workspace, or null outside one.
File? _contract() {
  final workspace = tomFindWorkspaceRoot();
  if (workspace == null) return null;
  final file = File(
    '${workspace.path}/tom_ai/basics/tom_test_support/lib/github_live.dart',
  );
  return file.existsSync() ? file : null;
}

void main() {
  group('woneprpc77 credential instructions', () {
    late List<File> scanned;

    setUpAll(() {
      final repo = tomFindRepositoryRoot();
      scanned = [
        for (final package in repo.listSync().whereType<Directory>())
          if (package.path.split(Platform.pathSeparator).last
              .startsWith('tom_webwork_')) ...[
            ..._dartFilesUnder(Directory('${package.path}/test')),
            ..._dartFilesUnder(Directory('${package.path}/tool')),
          ],
        // The contract itself, where the wrong instruction originated. It is
        // in the workspace, beside this repository; a standalone checkout has
        // no copy to read.
        ?_contract(),
      ];
    });

    test(
        'C77-01: the instructions offer the kinds the contract accepts '
        '[0922]', () {
      // Anti-vacuity first: the walk is over a directory layout, so a renamed
      // package prefix or a moved repo root would leave this asserting nothing
      // about an empty list. A guard that has stopped looking reads exactly
      // like a guard that found nothing.
      expect(scanned.length, greaterThan(50),
          reason: 'the walk found ${scanned.length} files, which is too few to '
              'be this repository — the discovery, not the rule, is what '
              'failed');
      final contract = _contract();
      if (contract != null) {
        expect(scanned.map((f) => f.path), contains(endsWith('github_live.dart')),
            reason: 'the contract file itself must be in scope');
        final text = contract.readAsStringSync();
        for (final needed in ['fine-grained', 'classic', 'TOM_ALLOW_WIDE_TOKEN']) {
          expect(text, contains(needed),
              reason: 'the contract must name the two kinds it accepts and the '
                  'opt-in of the wide one; `$needed` is missing');
        }
      }

      final offenders = <String>[];
      for (final file in scanned) {
        final lines = file.readAsStringSync().split('\n');
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (!line.contains('export GITHUB_TEST_TOKEN=')) continue;
          final offersClassic = RegExp(r'classic|ghp_').hasMatch(line);
          if (!offersClassic || line.contains('`project`')) continue;
          final window = lines
              .sublist(i, (i + 3).clamp(0, lines.length))
              .join('\n');
          if (!window.contains('TOM_ALLOW_WIDE_TOKEN')) {
            offenders.add('${file.path.split('app_webwork/').last}:${i + 1}');
          }
        }
      }
      expect(offenders, isEmpty,
          reason: 'these lines offer a classic PAT without '
              '`TOM_ALLOW_WIDE_TOKEN=1`, which the branch-creating suites '
              'refuse — name the opt-in beside it, or a fine-grained PAT '
              '(package:tom_test_support/github_live.dart):\n'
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
            r'github_live',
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
