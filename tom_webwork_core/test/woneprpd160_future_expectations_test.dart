/// woneprpd160 — an `expect` handed an un-awaited Future is found before the
/// suite runs, in every package.
///
/// `expect` takes `dynamic`, so a dropped `await` inside one analyzes clean
/// and fails at run time with a message about the wrong type that names
/// neither the `await` nor its line — making `TomBundleMedium` asynchronous cost
/// five suite runs to find them. Neither `unawaited_futures` nor
/// `discarded_futures` reports the shape (an argument is not a discarded
/// Future), and both are on in every package for the production half, which
/// they do see. So the shape is held by `tool/future_expectations.dart`,
/// which reads each suite with its types resolved.
///
/// The corpus scan resolves fourteen packages and takes about a minute.
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import '../tool/future_expectations.dart';
import '../tool/package_seams.dart' show resolveWebworkRoot;

const _fixture = 'test/fixtures/future_expectations/';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final core = p.join(webworkRoot, 'tom_webwork_core');

  test('WONEPRPD160-1: the check reports exactly the expects handed a Future '
      'they do not wait for [1001]', () async {
    final report = await findFutureExpectations([core]);
    final fixture = File(
      p.join(core, _fixture, 'expect_on_future.dart'),
    ).readAsLinesSync();
    final expected = {
      for (var i = 0; i < fixture.length; i++)
        if (fixture[i].trimRight().endsWith('// REPORTED')) i + 1,
    };
    final fixtureDir = p.joinAll([core, ...p.posix.split(_fixture)]);
    final reported = {
      for (final finding in report.findings)
        if (p.isWithin(fixtureDir, finding.path)) finding.line,
    };
    expect(expected, hasLength(4), reason: 'precondition: the fixture marks');
    expect(reported, expected);
  });

  test('WONEPRPD160-2: no suite in any package hands an expect a Future it '
      'does not wait for [1001]', () async {
    final roots = webworkPackageRoots(webworkRoot);
    expect(
      roots,
      hasLength(greaterThanOrEqualTo(14)),
      reason: 'the package walk found too little to be the product',
    );
    final report = await findFutureExpectations(roots, excluding: [_fixture]);
    for (final root in roots) {
      if (report.filesByRoot[root] == 0) continue;
      expect(
        report.expectsByRoot[root],
        greaterThan(0),
        reason:
            'NOT MEASURED: no expect in ${p.basename(root)} resolved — '
            'run `dart pub get` (or `flutter pub get`) there; an unresolved '
            'suite has no types and would read as clean',
      );
    }
    expect(report.findings.map((f) => '$f'), isEmpty);
  });

  test('WONEPRPD160-3: every package turns on unawaited_futures and '
      'discarded_futures [1001]', () {
    for (final root in webworkPackageRoots(webworkRoot)) {
      final options = loadYaml(
        File(p.join(root, 'analysis_options.yaml')).readAsStringSync(),
      );
      final rules = (options as YamlMap)['linter']?['rules'];
      final names = rules is YamlList
          ? rules.cast<String>().toSet()
          : (rules as YamlMap?)?.entries
                    .where((e) => e.value == true)
                    .map((e) => e.key as String)
                    .toSet() ??
                const <String>{};
      expect(
        names,
        containsAll(['unawaited_futures', 'discarded_futures']),
        reason: '${p.basename(root)}/analysis_options.yaml',
      );
    }
  });
}
