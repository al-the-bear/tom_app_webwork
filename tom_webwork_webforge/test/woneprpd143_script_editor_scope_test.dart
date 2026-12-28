/// woneprpd143 — this root's (Webforge's) script-editor summary scope is current, and
/// agrees with the editor the shared session mounts.
///
/// D33 §3.2's regeneration obligation, held by a test because this project runs
/// no CI: the committed bundles must equal a fresh bundler build (the bundler
/// is deterministic, so any difference is real). And the generated helper must
/// register the scope id and implicit imports `tom_webwork_script_editor` assumes —
/// the session maps an analyzer line back to the author's line through those
/// imports, so a disagreement puts every diagnostic on the wrong line.
// TEST-DEADLINE: the bundler may take webworkScriptSummaryBuildBound (8 min).
@Timeout(Duration(minutes: 16))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_testkit/script_editor_summaries.dart';
import 'package:tom_webwork_script_editor/tom_webwork_script_editor.dart';

void main() {
  test('WONEPRPD143-B1: the committed summary bundles are what the bundler '
      'builds now', () async {
    final stale = await staleWebworkScriptSummaries(Directory.current.path);
    expect(
      stale,
      isEmpty,
      reason:
          'assets/summaries/${stale.join(', ')} is stale. Regenerate as '
          'buildkit.yaml says — the stub first if a bridge changed, and '
          'delete sdk_summary.sum first after a Flutter upgrade, because the '
          'bundler reuses one it finds.',
    );
  });

  test('WONEPRPD143-B2: the generated helper registers the scope the shared '
      'editor mounts', () {
    final helper = File(
      'lib/generated/summary_scopes.g.dart',
    ).readAsStringSync();
    expect(helper, contains("= '$webworkScriptEditorScope';"));
    final imports = webworkScriptEditorImplicitImports
        .map((i) => "'$i'")
        .join(', ');
    expect(helper, contains('implicitImports: [$imports]'));
  });

  test('WRUI3-S1: the bundler\'s stamps are gitignored and not shipped', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final declared = RegExp(
      r'^\s*- (assets/summaries/\S*)',
      multiLine: true,
    ).allMatches(pubspec).map((m) => m.group(1)).toList();
    expect(declared, [
      for (final file in webworkScriptSummaryFiles) 'assets/summaries/$file',
    ]);
    for (final file in webworkScriptSummaryFiles) {
      final ignored = Process.runSync('git', [
        'check-ignore',
        '-q',
        '--no-index',
        'assets/summaries/$file.stamp',
      ]);
      expect(ignored.exitCode, 0, reason: '$file.stamp is not gitignored');
    }
  });
}
