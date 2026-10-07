/// woneqrc9 — the unreferenced-export audit (`tool/unreferenced_exports.dart`),
/// checked against the real tree and *proved to be checkable*.
///
/// The same two halves as the seam audit's `woneprpb16_package_seams_test.dart`:
/// the real tree holds, and a synthetic tree built to break each rule makes the
/// audit fire. A rule that is never violated says nothing about whether the
/// checker would notice if it were, and an allowlist that is never stale says
/// nothing about whether staleness is caught.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/package_seams.dart' show resolveWebworkRoot, resolveWorkspaceRoot;
import '../tool/unreferenced_exports.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);

  // Scratch trees go to <ws-root>/ztmp, never the system temp directory.
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'woneqrc9'));
  var counter = 0;

  /// Materializes a throwaway webwork root; [files] maps root-relative paths
  /// to contents.
  String fixture(Map<String, String> files) {
    final root = p.join(scratch.path, 'f${counter++}');
    final dir = Directory(root);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    for (final entry in files.entries) {
      final file = File(p.join(root, entry.key));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    return root;
  }

  String pubspec(String name) =>
      'name: $name\nenvironment:\n  sdk: ^3.10.8\n';

  /// One producer package, one consumer package (its `bin/` entry point), a test that names some of
  /// the producer's surface, and a runnable example application.
  Map<String, String> tree({String consumer = 'AlphaUsed().usedMember();'}) => {
        'tom_webwork_alpha/pubspec.yaml': pubspec('tom_webwork_alpha'),
        'tom_webwork_alpha/lib/tom_webwork_alpha.dart':
            "export 'src/alpha.dart';\n",
        'tom_webwork_alpha/lib/src/alpha.dart': '''
class AlphaUsed {
  void usedMember() {}
  void deadMember() {}
  int get insideOnly => _helper();
  int _helper() => insideOnly;
  @visibleForTesting
  int get seam => 1;
  @visibleForTesting
  int get deadSeam => 2;
}

void alphaDead() {}

void alphaForExample() {}

/// A comment naming alphaDead is not a use.
void alphaSiblingUser() => alphaSibling();

void alphaSibling() {}
''',
        'tom_webwork_alpha/test/alpha_test.dart':
            'void main() { AlphaUsed()..seam..deadMember(); }\n',
        'tom_webwork_alpha/example/pubspec.yaml':
            pubspec('tom_webwork_alpha_example'),
        'tom_webwork_alpha/example/lib/main.dart':
            'void main() => alphaForExample();\n',
        'tom_webwork_beta/pubspec.yaml': pubspec('tom_webwork_beta'),
        'tom_webwork_beta/bin/beta.dart':
            'void main() { $consumer alphaSiblingUser(); }\n',
      };

  Iterable<String> symbolsOf(List<UnreferencedExport> findings) =>
      findings.map((f) => f.symbol.symbol);

  group('the real tree', () {
    test(
        'WONEQRC9-13: every exported symbol is referenced, a declared test '
        'seam a test uses, or allowlisted with a reason — and no entry is '
        'stale', () {
      final report = auditUnreferencedExports(
        webworkRoot: webworkRoot,
        workspaceRoot: workspaceRoot,
      );
      expect(report.symbolsChecked, greaterThan(1000),
          reason: 'a scan that checked nothing proves nothing');
      expect(report.unreferenced, isEmpty,
          reason: report.unreferenced.join('\n'));
      expect(report.stale, isEmpty, reason: report.stale.join('\n'));
      expect(report.holds, isTrue);
    });

    test(
        'WONEQRC9-14: the three symbols the audit was filed on are checked, '
        'and each has a product consumer now', () {
      final report = auditUnreferencedExports(
        webworkRoot: webworkRoot,
        workspaceRoot: workspaceRoot,
      );
      // `WebworkAppSettings.isWritable` was filed too; it gave way to
      // `storageState`, which the Settings area's banner reads, so that is
      // the symbol the case stands on now.
      const filed = [
        'tom_webwork_ui WebworkScriptResultPanel',
        'tom_webwork_desktop WebworkAppSettings.storageState',
        'tom_webwork_core WebworkRoamingPreferences.defaultCategories',
      ];
      for (final symbol in filed) {
        expect(report.checked, contains(symbol),
            reason: 'the audit must look at $symbol, or passing says nothing');
      }
      final flagged = {
        for (final f in report.unreferenced)
          '${f.symbol.package} ${f.symbol.symbol}',
        for (final (_, f) in report.allowed)
          '${f.symbol.package} ${f.symbol.symbol}',
      };
      expect(flagged.intersection(filed.toSet()), isEmpty);
    });

    test('WONEQRC9-15: every allowlist entry carries a reason', () {
      for (final entry in unreferencedExportAllowlist) {
        expect(entry.reason.trim(), isNotEmpty, reason: '$entry');
        expect(entry.package, startsWith('tom_webwork_'), reason: '$entry');
      }
      expect(unreferencedExportAllowlist.length, lessThanOrEqualTo(40),
          reason: 'past ~40 the categories need reconsidering, not the list '
              'extending');
    });
  });

  group('a planted tree', () {
    test(
        'WONEQRC9-16: an unreferenced export is caught, with whether a test '
        'names it; a use in another lib, in the declaring file outside the '
        'declaration, or in an example application counts', () {
      final root = fixture(tree());
      final report = auditUnreferencedExports(
        webworkRoot: root,
        workspaceRoot: root,
        allowlist: const [],
      );

      final found = {
        for (final f in report.unreferenced) f.symbol.symbol: f,
      };
      expect(found.keys.toSet(), {
        'AlphaUsed.deadMember',
        'AlphaUsed.insideOnly',
        'AlphaUsed.deadSeam',
        'alphaDead',
      });
      expect(found['AlphaUsed.deadMember']!.namedByTests, isTrue);
      expect(found['AlphaUsed.deadMember']!.verdict,
          startsWith('named by tests only'));
      expect(found['alphaDead']!.namedByTests, isFalse,
          reason: 'a doc comment naming it is not a use');
      expect(found['AlphaUsed.insideOnly']!.verdict, contains('private'),
          reason: 'used inside its own type and nowhere else: wrong visibility');
      expect(report.checked, contains('tom_webwork_alpha alphaForExample'),
          reason: 'the example application is a consumer, so it is checked '
              'and passes');
      expect(report.holds, isFalse);
    });

    test(
        'WONEQRC9-17: a declared test seam passes while a test names it, and '
        'is a finding once none does', () {
      final report = auditUnreferencedExports(
        webworkRoot: fixture(tree()),
        workspaceRoot: scratch.path,
        allowlist: const [],
      );
      expect(symbolsOf(report.unreferenced), isNot(contains('AlphaUsed.seam')));
      expect(report.testSeams, 1);
      final dead = report.unreferenced
          .singleWhere((f) => f.symbol.symbol == 'AlphaUsed.deadSeam');
      expect(dead.symbol.declaredTestSeam, isTrue);
      expect(dead.verdict, contains('no test names'));
    });

    test(
        'WONEQRC9-18: an allowlist entry excuses its symbol — a type entry its '
        'members — and a stale one fails the audit', () {
      final root = fixture(tree(consumer: ''));
      final report = auditUnreferencedExports(
        webworkRoot: root,
        workspaceRoot: root,
        allowlist: const [
          AllowedUnreferencedExport(
              'tom_webwork_alpha', 'alphaDead', 'planted: excused'),
          AllowedUnreferencedExport(
              'tom_webwork_alpha', 'AlphaUsed', 'planted: a type entry'),
          AllowedUnreferencedExport(
              'tom_webwork_alpha', 'alphaGone', 'planted: stale'),
        ],
      );

      expect(symbolsOf(report.unreferenced), isEmpty,
          reason: report.unreferenced.join('\n'));
      expect(
        {for (final (e, f) in report.allowed) f.symbol.symbol: e.symbol},
        containsPair('AlphaUsed.usedMember', 'AlphaUsed'),
        reason: 'with the consumer gone, the type entry covers its members',
      );
      expect(report.stale.map((e) => e.symbol), ['alphaGone']);
      expect(report.holds, isFalse, reason: 'a stale entry fails the audit');
    });

    test('WONEQRC9-19: a tree with nothing exported proves nothing', () {
      final root = fixture({
        'tom_webwork_empty/pubspec.yaml': pubspec('tom_webwork_empty'),
      });
      final report = auditUnreferencedExports(
        webworkRoot: root,
        workspaceRoot: root,
        allowlist: const [],
      );
      expect(report.symbolsChecked, 0);
      expect(report.holds, isFalse);
    });
  });
}
