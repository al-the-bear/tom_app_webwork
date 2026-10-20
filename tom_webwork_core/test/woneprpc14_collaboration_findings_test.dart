/// woneprpc14 — a §4.1 finding is a payload *and* a sentence, from one
/// producer.
///
/// D3 §7.1's redaction rule is structural: secrets cannot reach a log because
/// the payload is still data when the sink receives it. A finding that is also
/// addressed to a person threatens that rule twice over — hand the sink the
/// rendered sentence and the rule is gone; render the sentence somewhere else
/// and the two halves drift until the log says one thing and the snack bar
/// another.
///
/// So `WebworkCollaborationDiscovery.warnings` emits both halves together, and
/// these tests hold the two properties that make that worth doing: the fields
/// are data a caller can branch on, and the message is never among them.
library;

import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _folder = '/docs';
const _scope = WebworkAnnotationScope(_folder);

WebworkCollaborationDiscovery _found(Set<WebworkCollaborationForm> present) =>
    WebworkCollaborationDiscovery(scope: _scope, present: present);

void main() {
  test('WONEPRPC14-1: a folder holding both files produces one finding that '
      'names both [0918]', () {
    final findings = _found(WebworkCollaborationForm.values.toSet()).warnings;
    expect(findings, hasLength(1));
    final finding = findings.single;

    expect(finding.level, TomDiagnosticLevel.warn,
        reason: 'the folder works; one of its two files is being ignored');
    expect(finding.operation, webworkCollaborationDiscoveryOperation);
    expect(finding.message, contains(WebworkCollaborationFiles.kdbx));
    expect(finding.message, contains(WebworkCollaborationFiles.yaml));
  });

  test('WONEPRPC14-2: the payload is data, and says which file lost [0918]',
      () {
    final finding = _found(WebworkCollaborationForm.values.toSet())
        .warnings
        .single;

    expect(finding.fields, {
      'folder': _folder,
      'present': ['kdbx', 'yaml'],
      'using': 'kdbx',
      'ignored': ['yaml'],
    });

    // The half that actually enforces §7.1: a reader of the log gets the facts
    // and never the sentence, so nothing a producer interpolated can arrive
    // here disguised as a field.
    expect(finding.event.fields.values, isNot(contains(finding.message)));
    expect(finding.event.toMap()['operation'],
        webworkCollaborationDiscoveryOperation);
    expect(finding.event.level, TomDiagnosticLevel.warn);
  });

  test('WONEPRPC14-3: a folder holding one file, or none, reports nothing '
      '[0918]', () {
    for (final present in [
      <WebworkCollaborationForm>{},
      {WebworkCollaborationForm.kdbx},
      {WebworkCollaborationForm.yaml},
    ]) {
      expect(_found(present).warnings, isEmpty, reason: '$present');
    }
  });

  test('WONEPRPC14-4: each event is stamped when it is logged, not when the '
      'finding was made [0918]', () async {
    final finding = _found(WebworkCollaborationForm.values.toSet())
        .warnings
        .single;
    final first = finding.event;
    await Future<void>.delayed(const Duration(milliseconds: 2));
    final second = finding.event;

    // A finding routinely travels out of a factory across an await before
    // anything logs it. Reusing one event would date every line to the moment
    // discovery ran, which is not when the record was made.
    expect(second.at.isAfter(first.at), isTrue);
    expect(second.fields, first.fields);
  });

  test('WONEPRPC14-5: the in-memory sink keeps what a snack bar would lose, '
      'and stays bounded [0918]', () {
    final sink = TomInMemoryDiagnostics(capacity: 2);
    final finding = _found(WebworkCollaborationForm.values.toSet())
        .warnings
        .single;

    for (var i = 0; i < 4; i++) {
      sink.log(finding.event);
    }
    expect(sink.events, hasLength(2), reason: 'oldest out, never unbounded');
    expect(sink.events.last.operation, webworkCollaborationDiscoveryOperation);
  });
}
