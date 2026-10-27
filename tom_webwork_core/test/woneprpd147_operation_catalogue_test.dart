/// woneprpd147 — the diagnostics log's operation names are listed where a
/// reader can find them, and the list is the producers'.
///
/// D3 §7.1 lines are filtered by operation, so a reader following a report
/// needs to know what the names are. The list lives in this package's README
/// ("What the log records"); this test reads every `tom_webwork_*` package's
/// `lib/`, and those of `tom_core_storage`, whose cache logs into the same
/// sink, `tom_core_sync`, whose engine and scheduler do, and
/// `tom_llm` and `tom_core_agentic`'s `agent_sdk.dart`, whose AI sessions do, and holds the two to each other in both directions — a name logged
/// and not listed, and a name listed that nothing logs any more, both fail.
///
/// A producer is recognised in the four shapes the code uses: an
/// `operation: '…'` argument, a `const …Operation = '…'` name, and the
/// first argument of a file's private `_log('…'` or `_report('…'` helper. An
/// `operation:` argument in any other shape must be one of the indirections
/// named below, so a new one fails here until it is read.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_test_support/roots.dart';

/// The non-literal `operation:` arguments, each resolved through one of the
/// recognised shapes: a helper's parameter, or a named constant.
const _indirections = {
  'operation',
  'webworkScriptRunOperation',
  'webworkCollaborationDiscoveryOperation',
};

/// Interpolations the producers use, and what each stands for.
const _interpolations = {r'${step.id}': '(open|create|save|convert)'};

final _literal = RegExp(r"operation: '([^']+)'");
final _constant = RegExp(r"const \w+Operation = '([^']+)'");
final _helper = RegExp(r"_(?:log|report)\(\s*'([a-z][^']*)'");
// A shared package that reports through a callback the composition root binds
// to the diagnostics port (`LlmTrailLog`), naming the operation as the first
// argument.
final _callback = RegExp(r"log\?\.call\(\s*'([a-z][^']*)'");
final _indirect = RegExp(r"operation: ([A-Za-z_]\w*)[,)]");

void main() {
  final repo = tomFindRepositoryRoot();

  Set<String> producers() {
    final found = <String>{};
    // By path, because the shared packages live in different repositories;
    // a missing one fails rather than silently dropping its names, which is
    // what a package that moved would otherwise do.
    const sharedPaths = {
      'tom_core_storage': 'tom_ai/core/tom_core_storage',
      'tom_core_sync': 'tom_ai/core_extension/tom_core_sync',
      'tom_llm': 'tom_ai/basics/tom_llm',
      'tom_core_agentic': 'tom_ai/core_extension/tom_core_agentic',
    };
    final shared = sharedPaths.keys.toSet();
    final sharedDirs = [
      for (final path in sharedPaths.values)
        Directory('${repo.parent.path}/$path'),
    ];
    for (final dir in sharedDirs) {
      expect(dir.existsSync(), isTrue,
          reason: '${dir.path} is a producer this catalogue reads');
    }
    for (final package in [
      ...repo.listSync().whereType<Directory>(),
      ...sharedDirs,
    ]) {
      final name = package.uri.pathSegments.reversed.firstWhere(
        (s) => s.isNotEmpty,
      );
      if (!name.startsWith('tom_webwork_') && !shared.contains(name)) {
        continue;
      }
      final lib = Directory('${package.path}/lib');
      if (!lib.existsSync()) continue;
      for (final file
          in lib
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        final text = file.readAsStringSync();
        if (!text.contains('TomDiagnostic') &&
            !text.contains('webworkLogScriptRun') &&
            !text.contains('LlmTrailLog')) {
          continue;
        }
        for (final re in [_literal, _constant, _helper, _callback]) {
          for (final m in re.allMatches(text)) {
            found.add(m.group(1)!);
          }
        }
        for (final m in _indirect.allMatches(text)) {
          expect(
            _indirections,
            contains(m.group(1)),
            reason:
                '${file.path} logs under `${m.group(1)}`, which this '
                'test cannot resolve to a name — add its shape here',
          );
        }
      }
    }
    return found;
  }

  Set<String> catalogue() {
    final readme = File(
      '${repo.path}/tom_webwork_core/README.md',
    ).readAsStringSync();
    final start = readme.indexOf('### What the log records');
    expect(start, isNonNegative, reason: 'the README lists the operations');
    final end = readme.indexOf('\n## ', start);
    final section = readme.substring(start, end);
    final names = <String>{};
    for (final row in section.split('\n').where((l) => l.startsWith('| `'))) {
      final cell = row.split('|')[1];
      names.addAll(
        RegExp(r'`([a-z][\w.-]*)`').allMatches(cell).map((m) => m.group(1)!),
      );
    }
    return names;
  }

  RegExp pattern(String producer) {
    var source = RegExp.escape(producer);
    for (final entry in _interpolations.entries) {
      source = source.replaceAll(RegExp.escape(entry.key), entry.value);
    }
    expect(
      source,
      isNot(contains(r'\$')),
      reason: '`$producer` interpolates something this test does not know',
    );
    return RegExp('^$source\$');
  }

  test('WONEPRPD147-C1: every operation logged is listed, and every one listed '
      'is logged [1001]', () {
    final logged = producers();
    final listed = catalogue();
    // Anti-vacuity: the walk found the producers and the table was parsed.
    expect(logged, contains('sync.cycle'));
    expect(listed, contains('document.save'));

    final patterns = {for (final p in logged) p: pattern(p)};
    final unlisted = [
      for (final p in logged)
        if (!listed.any(patterns[p]!.hasMatch)) p,
    ];
    final stale = [
      for (final name in listed)
        if (!patterns.values.any((re) => re.hasMatch(name))) name,
    ];
    expect(unlisted, isEmpty, reason: 'logged but not in the README table');
    expect(stale, isEmpty, reason: 'in the README table but nothing logs it');
  });
}
