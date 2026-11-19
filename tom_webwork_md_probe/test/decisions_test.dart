/// The Dart host decides the text exactly as the extension's host does:
/// every case of test/fixtures/decisions.json (written by
/// tool/decision_fixture.cjs from the extension's own TypeScript) gives the
/// same text, or the same refusal, through lib/src/decisions.dart.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_md_probe/src/decisions.dart';

/// A change time the runtime takes from the clock: the same decision made a
/// minute later is the same decision.
String _timeless(String text) => text.replaceAll(
  RegExp(
    r'\{@(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2})?(?:Z|[+-]\d{2}:\d{2}))\}',
  ),
  '{@T}',
);

void main() {
  final fixture =
      jsonDecode(File('test/fixtures/decisions.json').readAsStringSync())
          as Map<String, Object?>;
  final cases = (fixture['cases'] as List).cast<Map<String, Object?>>();

  test('PROBE-D0: the fixture holds every kind of decision', () {
    expect(cases.map((c) => c['fn']).toSet(), {
      'applyMdLineEdit',
      'reviewMarkEdit',
      'decideAllChanges',
      'decideAuthorChanges',
    });
    expect(cases.length, greaterThanOrEqualTo(20));
  });

  for (final c in cases) {
    test('PROBE-D: ${c['name']}', () {
      final file = c['file'] as String;
      final args = c['args'] as Map<String, Object?>;
      final want = c['result'] as Map<String, Object?>;
      switch (c['fn']) {
        case 'applyMdLineEdit':
          final got = applyMdLineEdit(
            file,
            startLine: args['startLine'] as int,
            endLine: args['endLine'] as int,
            expected: args['expected'] as String,
            replacement: args['replacement'] as String,
          );
          expect(got.ok, want['ok']);
          expect(got.text, want['text']);
          expect(got.reason, want['reason']);
        case 'reviewMarkEdit':
          final got = reviewMarkEdit(
            file,
            startLine: args['startLine'] as int,
            endLine: args['endLine'] as int,
            expected: args['expected'] as String,
            markup: args['markup'] as String,
            occurrence: args['occurrence'] as int,
            decision: args['decision'] as String,
            text: args['text'] as String?,
          );
          expect(got.ok, want['ok'], reason: got.reason);
          if (got.ok) {
            expect(_timeless(got.text!), _timeless(want['text'] as String));
          } else {
            expect(got.reason, want['reason']);
          }
        case 'decideAllChanges':
          final (text, decided) = decideAllChanges(
            file,
            accept: args['decision'] == 'accept',
          );
          expect(text, want['text']);
          expect(decided, want['decided']);
        case 'decideAuthorChanges':
          final (text, decided) = decideAuthorChanges(
            file,
            author: args['author'] as String,
            accept: args['decision'] == 'accept',
          );
          expect(text, want['text']);
          expect(decided, want['decided']);
      }
    });
  }
}
