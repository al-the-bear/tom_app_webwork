/// Finds an `expect` handed a `Future` it was not built to wait for.
///
/// `expect`'s first parameter is `dynamic`, so `expect(medium.readBytes(p),
/// payload)` — a missing `await` — is accepted by the analyzer without a word
/// and fails at run time with a message about the wrong type that names
/// neither the `await` nor the line that needed it. `expect(store.pending(),
/// isEmpty)` fails as `Class 'Future<…>' has no instance getter 'isEmpty'`.
///
/// No lint sees the shape. `unawaited_futures` reports only a Future that is a
/// whole statement, and `discarded_futures` only a Future-returning call in a
/// synchronous body that nothing receives — an argument is received, by
/// `expect`, so both stay silent in an `async` test body and in a synchronous
/// one alike. Seeing it takes the argument's static type, so this resolves
/// the suites with the analyzer rather than reading their text.
///
/// A finding is an `expect` from `package:matcher`, `package:test_api` or
/// `package:flutter_test` whose actual value is statically a `Future` and
/// whose matcher is not one of the matchers that take a Future: [asyncMatchers],
/// and the type and identity matchers in [futureTolerantMatchers] that can be
/// asked about a Future as a value. A `FutureOr` is not a finding — an API that
/// returns one is deliberately maybe-synchronous, and a test may assert which
/// it got. `expectLater` is not read: it exists to take a Future, and dropping
/// its `await` is a discarded statement, which `unawaited_futures` reports.
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:path/path.dart' as p;

/// The matchers built to receive a Future, by the name a test calls them by.
const asyncMatchers = {
  'completion',
  'completes',
  'doesNotComplete',
  'throws',
  'throwsA',
  'throwsArgumentError',
  'throwsConcurrentModificationError',
  'throwsCyclicInitializationError',
  'throwsException',
  'throwsFormatException',
  'throwsNoSuchMethodError',
  'throwsNullThrownError',
  'throwsRangeError',
  'throwsStateError',
  'throwsUnimplementedError',
  'throwsUnsupportedError',
};

/// Matchers that ask about the Future itself rather than about its value.
const futureTolerantMatchers = {
  'isA',
  'isNot',
  'isNotNull',
  'isNull',
  'same',
  'anything',
  'isInstanceOf',
  'predicate',
};

/// The libraries an `expect` may come from.
const _expectLibraries = [
  'package:matcher/',
  'package:test_api/',
  'package:flutter_test/',
];

/// One `expect` that was handed a Future it would not wait for.
class FutureExpectation {
  const FutureExpectation(this.path, this.line, this.actual, this.matcher);

  final String path;
  final int line;
  final String actual;
  final String matcher;

  @override
  String toString() =>
      '$path:$line: expect($actual, $matcher) — the actual '
      'value is a Future; await it, or use an async matcher';
}

/// What one scan saw.
class FutureExpectationReport {
  FutureExpectationReport(this.findings, this.expectsByRoot, this.filesByRoot);

  final List<FutureExpectation> findings;

  /// How many `expect` calls resolved to the test library, per root.
  ///
  /// The anti-vacuity half: a package whose dependencies were never fetched
  /// resolves nothing, every argument's type is then unknown, and the scan
  /// would report it clean for a reason that is not true.
  final Map<String, int> expectsByRoot;

  /// How many files under the scanned directories were read, per root.
  final Map<String, int> filesByRoot;
}

/// Scans the `test/` and `integration_test/` trees of [packageRoots].
///
/// Each root is a package directory with its own package config; the
/// analyzer gives each its own context. A file whose path, written with `/`,
/// contains one of [excluding] is skipped — that is how the fixture this check
/// is tested against stays out of the corpus it is run over.
Future<FutureExpectationReport> findFutureExpectations(
  List<String> packageRoots, {
  List<String> excluding = const [],
}) async {
  final roots = [
    for (final root in packageRoots) p.normalize(p.absolute(root)),
  ];
  final collection = AnalysisContextCollection(includedPaths: roots);
  final findings = <FutureExpectation>[];
  final expects = {for (final root in roots) root: 0};
  final files = {for (final root in roots) root: 0};
  try {
    for (final context in collection.contexts) {
      final root = context.contextRoot.root.path;
      for (final path in context.contextRoot.analyzedFiles()) {
        if (!path.endsWith('.dart')) continue;
        final relative = p.relative(path, from: root);
        if (!p.isWithin('test', relative) &&
            !p.isWithin('integration_test', relative)) {
          continue;
        }
        // The fragments are written with `/`, as everywhere in this tool;
        // the analyzer's path has the host's separator.
        final slashed = path.replaceAll(p.separator, '/');
        if (excluding.any(slashed.contains)) continue;
        final result = await context.currentSession.getResolvedUnit(path);
        if (result is! ResolvedUnitResult) continue;
        files[root] = (files[root] ?? 0) + 1;
        final visitor = _ExpectVisitor(result);
        result.unit.accept(visitor);
        expects[root] = (expects[root] ?? 0) + visitor.expects;
        findings.addAll(visitor.findings);
      }
    }
  } finally {
    await collection.dispose();
  }
  return FutureExpectationReport(findings, expects, files);
}

class _ExpectVisitor extends RecursiveAstVisitor<void> {
  _ExpectVisitor(this.result);

  final ResolvedUnitResult result;
  final findings = <FutureExpectation>[];
  var expects = 0;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    super.visitMethodInvocation(node);
    if (node.target != null || node.methodName.name != 'expect') return;
    final library = node.methodName.element?.library?.uri.toString() ?? '';
    if (!_expectLibraries.any(library.startsWith)) return;
    expects++;
    final arguments = node.argumentList.arguments;
    if (arguments.length < 2) return;
    final actual = arguments[0].argumentExpression;
    final type = actual.staticType;
    if (type is! InterfaceType || !type.isDartAsyncFuture) return;
    final matcher = arguments[1].argumentExpression;
    final name = _calledName(matcher);
    if (asyncMatchers.contains(name) || futureTolerantMatchers.contains(name)) {
      return;
    }
    findings.add(
      FutureExpectation(
        result.path,
        result.lineInfo.getLocation(node.offset).lineNumber,
        actual.toSource(),
        matcher.toSource(),
      ),
    );
  }

  /// The name a matcher expression is built by: `throwsA(...)` and
  /// `completes` both answer their identifier.
  static String? _calledName(Expression matcher) => switch (matcher) {
    MethodInvocation(:final methodName) => methodName.name,
    SimpleIdentifier(:final name) => name,
    PrefixedIdentifier(:final identifier) => identifier.name,
    _ => null,
  };
}

/// The `tom_webwork_*` package directories under [webworkRoot].
List<String> webworkPackageRoots(String webworkRoot) => [
  for (final entity in Directory(
    webworkRoot,
  ).listSync()..sort((a, b) => a.path.compareTo(b.path)))
    if (entity is Directory &&
        p.basename(entity.path).startsWith('tom_webwork_') &&
        File(p.join(entity.path, 'pubspec.yaml')).existsSync() &&
        // A probe (`buildkit_skip.yaml`) is no package of the product.
        !File(p.join(entity.path, 'buildkit_skip.yaml')).existsSync())
      entity.path,
];
