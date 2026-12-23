/// woneqrc9 — the unreferenced-export audit over the Webwork libraries: the
/// `unreferenced:` section of `tom_webwork_core/buildkit.yaml`
/// (tom_forge_modules), run by `buildkit -p . :unreferenced` in this CI's
/// `:seams` stage.
///
/// It lives beside that stage rather than in `tom_webwork_core`: the audit
/// is `tom_build_kit`'s, whose graph takes Tom Core from pub.dev, while the
/// Webwork libraries take it by path (webwork 05d_woneb17); this package's
/// graph has no Tom Core of its own, so it can take the audit.
///
/// The audit itself — and that it fires on a tree planted to break each rule,
/// and on a stale allowlist entry — is `tom_build_kit`'s
/// (`test/unreferenced_exports_test.dart`). This file holds what is
/// Webwork's: the real tree holds against the configuration, the symbols the
/// audit was filed on are among those it checks, and every allowlist entry is
/// a Webwork package's with a reason.
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_kit/unreferenced_exports.dart';
import 'package:tom_test_support/roots.dart';

void main() {
  // tom_webwork_core in the workspace this repository is cloned into.
  final workspace = tomFindWorkspaceRoot();
  if (workspace == null) {
    test('WONEQRC9: the audit needs the workspace', () {
      markTestSkipped(
        'no workspace above this repository, so no tom_webwork_core to audit',
      );
    });
    return;
  }
  final core = p.join(
    workspace.path,
    'tom_ai',
    'modules_forge',
    'tom_webwork_core',
  );
  final config = UnreferencedExportsConfig.load(core);

  group('the real tree', () {
    test('WONEQRC9-12: tom_webwork_core configures the audit', () {
      expect(
        config,
        isNotNull,
        reason:
            'buildkit.yaml in tom_webwork_core has an `unreferenced:` '
            'section',
      );
      expect(config!.packagePrefix, 'tom_webwork_');
      expect(config.exclude, {'tom_webwork_testkit'});
      expect(
        config.consumerRepositories.where((r) => Directory(r).existsSync()),
        isNotEmpty,
        reason: 'the Forge repository is a consumer, and is there',
      );
    });

    test('WONEQRC9-13: every exported symbol is referenced, a declared test '
        'seam a test uses, or allowlisted with a reason — and no entry is '
        'stale', () {
      final report = config!.audit();
      expect(
        report.symbolsChecked,
        greaterThan(1000),
        reason: 'a scan that checked nothing proves nothing',
      );
      expect(
        report.unreferenced,
        isEmpty,
        reason: report.unreferenced.join('\n'),
      );
      expect(report.stale, isEmpty, reason: report.stale.join('\n'));
      expect(report.holds, isTrue);
    });

    test('WONEQRC9-14: the three symbols the audit was filed on are checked, '
        'and each has a product consumer now', () {
      final report = config!.audit();
      // `WebworkAppSettings.isWritable` was filed too; it gave way to
      // `storageState`, which the Settings area's banner reads, so that is
      // the symbol the case stands on now.
      const filed = [
        'tom_webwork_ui WebworkScriptResultPanel',
        'tom_webwork_desktop WebworkAppSettings.storageState',
        'tom_webwork_core WebworkRoamingPreferences.defaultCategories',
      ];
      for (final symbol in filed) {
        expect(
          report.checked,
          contains(symbol),
          reason: 'the audit must look at $symbol, or passing says nothing',
        );
      }
      final flagged = {
        for (final f in report.unreferenced)
          '${f.symbol.package} ${f.symbol.symbol}',
        for (final (_, f) in report.allowed)
          '${f.symbol.package} ${f.symbol.symbol}',
      };
      expect(flagged.intersection(filed.toSet()), isEmpty);
    });

    test('WONEQRC9-15: every allowlist entry is a Webwork package\'s, with a '
        'reason, and the list stays short', () {
      for (final entry in config!.allowlist) {
        expect(entry.reason.trim(), isNotEmpty, reason: '$entry');
        expect(entry.package, startsWith('tom_webwork_'), reason: '$entry');
      }
      expect(
        config.allowlist.length,
        lessThanOrEqualTo(40),
        reason:
            'past ~40 the categories need reconsidering, not the list '
            'extending',
      );
    });
  });
}
