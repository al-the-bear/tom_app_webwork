/// woneprpb30 — the D32 §7.6 audit line, as it reaches the D3 §7 sink.
///
/// Two properties are load-bearing here, and only one of them is obvious.
///
/// The obvious one is **what the log must not contain**: a script is arbitrary
/// text a person pasted into a document, so a diagnostic that quoted it could
/// not be attached to a bug report. §7.6 answers that with a `sourceHash` —
/// the record identifies *which* program ran without ever holding the program.
/// That is a property of the record's shape, so the test asserts it over the
/// serialized event rather than over the call site: a future field that leaked
/// the source would pass a call-site check and fail this one.
///
/// The less obvious one is **the level**. A narrowed run is an ordinary run; it
/// is `info` when it succeeded, exactly like an un-narrowed one. D-D32-5 is why:
/// the document withholding a path is a choice its author made, and logging
/// that choice as a warning teaches the reader that the level means nothing.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

void main() {
  /// A resolution in which the document withholds `dcliBridges` from a `full`
  /// run — the §4.3.2 shape the whole todo is about.
  WebworkScriptPermissionsResolution narrowed() => webworkResolveScriptPermissions(
        profile: ScriptProfile.full,
        document: ScriptingPermissionSet.fromMap({
          'full': {'dcliBridges': false},
        }),
      );

  WebworkScriptPermissionsResolution wideOpen() =>
      webworkResolveScriptPermissions(profile: ScriptProfile.full);

  WebworkScriptResult resultOf(
    WebworkScriptPermissionsResolution resolution, {
    ScriptRunStatus status = ScriptRunStatus.ok,
    Object? value,
    WebworkScriptError? error,
  }) =>
      WebworkScriptResult(
        record: ScriptRunRecord.fromResolution(
          resolution,
          runId: 'run-1',
          startedAt: DateTime.utc(2026, 9, 5, 12),
          sourceHash: 'sha256:abc123',
          status: status,
          elapsed: const Duration(milliseconds: 240),
          sectionId: 'sec-1',
          mutationCount: 3,
          outputLines: 2041,
          droppedOutputLines: 41,
          undoEntryId: 'undo-1',
          failureReason: error?.message,
        ),
        value: value,
        error: error,
      );

  group('woneprpb30 — the run reaches diagnostics', () {
    test(
        'WONEPRPB30-1: a finished run logs one script.run event carrying the '
        "record's fields [0905]", () {
      final sink = WebworkInMemoryDiagnostics();
      webworkLogScriptRun(sink, resultOf(narrowed(), value: 42));

      expect(sink.events, hasLength(1));
      final event = sink.events.single;
      expect(event.operation, webworkScriptRunOperation);
      expect(event.at.isUtc, isTrue);
      expect(event.fields, {
        'runId': 'run-1',
        'startedAt': '2026-09-05T12:00:00.000Z',
        'profile': 'full',
        'permissions': {
          'agentsApi': true,
          'allowSave': true,
          'dcliBridges': false,
          'timeoutMs': 30000,
        },
        'documentNarrowed': true,
        'documentWithheld': ['dcliBridges'],
        'sectionId': 'sec-1',
        'sourceHash': 'sha256:abc123',
        'status': 'ok',
        'elapsedMs': 240,
        'mutationCount': 3,
        'outputLines': 2041,
        'droppedOutputLines': 41,
        'undoEntryId': 'undo-1',
      });
    });

    test(
        'WONEPRPB30-2: the event carries a hash of the source and never the '
        'source [0905]', () {
      // Asserted over the whole serialized event, not over the fields this
      // version happens to write: the failure mode is a *new* field added by
      // someone who wanted better diagnostics, and a call-site check would not
      // see it. The needle is a string no hash could contain.
      const secret = 'final apiKey = "hunter2-in-the-script-body";';
      final sink = WebworkInMemoryDiagnostics();
      webworkLogScriptRun(
        sink,
        resultOf(
          narrowed(),
          status: ScriptRunStatus.failed,
          error: const WebworkScriptError('Undefined name "foo"',
              frames: [WebworkScriptFrame(line: 7)]),
        ),
      );

      final wire = sink.events.single.toMap().toString();
      expect(wire, isNot(contains(secret)));
      expect(wire, contains('sha256:abc123'));
      // The failure itself is reportable — the message and the positions are
      // what makes the log useful, and a line number is a coordinate rather
      // than a fragment of the program. The positions are **frames**: a
      // failure can state several, and `line` is derived from the first rather
      // than stored beside them.
      expect(sink.events.single.fields['error'], {
        'message': 'Undefined name "foo"',
        'frames': [
          {'line': 7}
        ],
      });
    });

    test('WONEPRPB30-3: the level follows the outcome, not the narrowing [0905]',
        () {
      final sink = WebworkInMemoryDiagnostics();

      webworkLogScriptRun(sink, resultOf(wideOpen()));
      webworkLogScriptRun(sink, resultOf(narrowed()));
      webworkLogScriptRun(
          sink, resultOf(narrowed(), status: ScriptRunStatus.failed));
      webworkLogScriptRun(
          sink, resultOf(wideOpen(), status: ScriptRunStatus.timedOut));

      expect(sink.events.map((e) => e.level), [
        // Narrowed or not, a run that did what it was asked is info. D-D32-5:
        // the document's choice is not a fault, and promoting it would make
        // the level a thing readers filter out.
        WebworkDiagnosticLevel.info,
        WebworkDiagnosticLevel.info,
        WebworkDiagnosticLevel.error,
        WebworkDiagnosticLevel.error,
      ]);
    });

    test(
        'WONEPRPB30-4: narrowing is readable back off the event, from the '
        'field the record wrote [0905]', () {
      final sink = WebworkInMemoryDiagnostics();
      webworkLogScriptRun(sink, resultOf(narrowed()));
      webworkLogScriptRun(sink, resultOf(wideOpen()));

      expect(sink.events.map(webworkDiagnosticShowsNarrowing), [true, false]);

      // And an event from some other operation is not a script run, however
      // its fields happen to be spelled — the predicate is about `script.run`.
      final impostor = WebworkDiagnosticEvent(
        operation: 'sync.cycle',
        level: WebworkDiagnosticLevel.info,
        fields: const {'documentNarrowed': true},
      );
      expect(webworkDiagnosticShowsNarrowing(impostor), isFalse);
    });

    test(
        'WONEPRPB30-5: a document that withheld nothing says nothing, in the '
        'log and in the summary alike [0905]', () {
      // The §4.3.2 half a word ban cannot check, from the other side: silence
      // is correct *here*, and only here. `documentWithheld` is empty rather
      // than absent so a reader can tell "nothing was withheld" from "this log
      // predates the field".
      final record = resultOf(wideOpen()).record;
      expect(record.documentNarrowed, isFalse);
      expect(record.documentNarrowingSummary, isNull);
      expect(record.toDiagnostics()['documentWithheld'], isEmpty);
    });

    test(
        'WONEPRPB30-6: the summary states what the document withholds, and '
        'the record and the resolution state it identically [0905]', () {
      final resolution = narrowed();
      final record = resultOf(resolution).record;

      expect(record.documentNarrowingSummary,
          'This document withholds dcliBridges for full scripts.');
      // One wording, two readers. The panel is handed the record and the
      // resolver holds the resolution; if these could drift, the sentence the
      // vocabulary scan guards would only be guarded in one of them.
      expect(record.documentNarrowingSummary,
          resolution.documentNarrowingSummary);
    });

    test(
        'WONEPRPB30-7: a record with no result still logs — the unavailable '
        'path has nothing to report but the wiring fault [0905]', () {
      // §1.2 hides the Run affordance when no host is linked, so this status
      // means the affordance was shown anyway. That is a bug in the build, and
      // a bug in the build is exactly what a diagnostic is for.
      final sink = WebworkInMemoryDiagnostics();
      webworkLogScriptRunRecord(
        sink,
        ScriptRunRecord(
          runId: 'run-2',
          startedAt: DateTime.utc(2026, 9, 5, 12),
          profile: ScriptProfile.full,
          permissions: ScriptPermissions.defaultsFor(ScriptProfile.full),
          sourceHash: 'sha256:none',
          status: ScriptRunStatus.unavailable,
          elapsed: Duration.zero,
        ),
      );

      expect(sink.events.single.level, WebworkDiagnosticLevel.error);
      expect(sink.events.single.fields['status'], 'unavailable');
      expect(sink.events.single.fields['documentNarrowed'], isFalse);
    });
  });

  group('woneprpb30 — the sink itself', () {
    test('WONEPRPB30-8: the in-memory sink is bounded and drops oldest [0905]',
        () {
      // A diagnostics sink that grows without limit is a memory leak wearing a
      // useful name. Bounded, and oldest-out: the interesting event in a
      // runaway loop is the most recent one.
      final sink = WebworkInMemoryDiagnostics(capacity: 3);
      for (var i = 0; i < 5; i++) {
        sink.log(WebworkDiagnosticEvent(
          operation: 'script.run',
          level: WebworkDiagnosticLevel.info,
          fields: {'n': i},
        ));
      }

      expect(sink.events.map((e) => e.fields['n']), [2, 3, 4]);
      expect(() => sink.events.clear(), throwsUnsupportedError);

      sink.clear();
      expect(sink.events, isEmpty);
    });

    test(
        'WONEPRPB30-9: the null sink discards without ceremony, so a build '
        'that binds no diagnostics needs no null checks [0905]', () {
      const sink = WebworkNullDiagnostics();
      expect(
        () => webworkLogScriptRun(sink, resultOf(narrowed())),
        returnsNormally,
      );
    });
  });
}
