/// woneprpb30 — the host writes its own §7.6 audit line.
///
/// The claim under test is about *who*, not about *what*: the field set is
/// settled in `tom_webwork_core`'s `woneprpb30_script_run_diagnostics_test`,
/// and repeating it here would be two copies of one assertion. What only this
/// package can show is that a run logs **without anyone asking it to**.
///
/// §7.6 calls the record an audit. An audit that happens when the caller
/// remembers to call the logger is a report — it is present on the path the
/// author of the logging was thinking about and absent on the one that
/// actually went wrong. `run()` funnels every ending through one
/// `WebworkScriptResult`, so there is exactly one place to write, and these
/// tests walk the endings to prove that place is on all of them.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000001';
const idNote = '7f3c9e21-2222-4a5b-8c6d-000000000002';

final t0 = DateTime.utc(2026, 9, 5, 9);

WebworkDocument sampleDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.adoptSection(WebworkSection(
    id: idRoot,
    headline: 'Programmable Handbook',
    type: WebworkSectionType.container,
    created: t0,
    children: [WebworkChild(ref: WebworkRef(sectionId: idNote))],
  ));
  doc.adoptSection(WebworkSection(
    id: idNote,
    headline: 'Note',
    type: WebworkSectionType.text,
    created: t0,
    content: {'text': 'A note.'},
  ));
  return doc;
}

Future<WebworkScriptResult> runWith(
  WebworkDiagnostics sink,
  WebworkDocument document,
  String source, {
  ScriptProfile profile = ScriptProfile.full,
}) =>
    WebworkD4rtScriptHost(diagnostics: sink).run(WebworkScriptRun(
      document: document,
      source: WebworkScriptSource(
        source: source,
        sourceHash: webworkScriptSourceHash(source),
      ),
      profile: profile,
    ));

void main() {
  group('woneprpb30 — the host audits its own runs', () {
    test('WONEPRPB30-10: a successful run writes one script.run line [0905]',
        () {
      final sink = WebworkInMemoryDiagnostics();
      return runWith(sink, sampleDoc(), 'int main() => 7;').then((result) {
        expect(result.status, ScriptRunStatus.ok);
        expect(sink.events, hasLength(1));
        expect(sink.events.single.operation, webworkScriptRunOperation);
        expect(sink.events.single.level, WebworkDiagnosticLevel.info);
        // The line identifies *this* run, so a reader with a panel in front of
        // them can find the record behind what the panel says.
        expect(sink.events.single.fields['runId'], result.record.runId);
        expect(sink.events.single.fields['sourceHash'], result.record.sourceHash);
      });
    });

    test(
        'WONEPRPB30-11: a failing run writes one too, at error level — the '
        'ending nobody would have remembered to log [0905]', () async {
      final sink = WebworkInMemoryDiagnostics();
      final result = await runWith(sink, sampleDoc(), 'int main() => nope;');

      expect(result.status, isNot(ScriptRunStatus.ok));
      expect(sink.events, hasLength(1));
      expect(sink.events.single.level, WebworkDiagnosticLevel.error);
      expect(sink.events.single.fields['status'], result.record.status.name);
    });

    test(
        'WONEPRPB30-12: a narrowing document is visible in the log, and does '
        'not raise the level [0905]', () async {
      // The §4.3.2 pair, seen from the diagnostics side: the fact is recorded,
      // and it is recorded as a fact rather than as a complaint (D-D32-5).
      final doc = sampleDoc();
      doc.updatePreferences('scripting', {
        'full': {'dcliBridges': false},
      });

      final sink = WebworkInMemoryDiagnostics();
      final result = await runWith(sink, doc, 'int main() => 1;');

      expect(result.record.documentWithheld, contains('dcliBridges'));
      expect(webworkDiagnosticShowsNarrowing(sink.events.single), isTrue);
      expect(sink.events.single.level, WebworkDiagnosticLevel.info);
      expect(sink.events.single.fields['documentWithheld'], ['dcliBridges']);
    });

    test(
        'WONEPRPB30-13: the log holds a hash, never the program [0905]',
        () async {
      // A script is arbitrary text somebody pasted into a document, so a log
      // that quoted it would be a log that cannot be attached to a bug report.
      const source = '''
int main() {
  final apiKey = 'hunter2-do-not-log-me';
  return apiKey.length;
}
''';
      final sink = WebworkInMemoryDiagnostics();
      await runWith(sink, sampleDoc(), source);

      final wire = sink.events.single.toMap().toString();
      expect(wire, isNot(contains('hunter2-do-not-log-me')));
      expect(wire, isNot(contains('apiKey')));
      expect(wire, contains(webworkScriptSourceHash(source)));
    });

    test(
        'WONEPRPB30-14: a host with no sink bound runs exactly as one with '
        '[0905]', () async {
      // The default is the discard sink rather than a nullable field, so there
      // is no null check at the log site and no build in which forgetting to
      // bind diagnostics changes what a script does.
      final quiet = await WebworkD4rtScriptHost().run(WebworkScriptRun(
        document: sampleDoc(),
        source: WebworkScriptSource(
          source: 'int main() => 7;',
          sourceHash: webworkScriptSourceHash('int main() => 7;'),
        ),
      ));
      final sink = WebworkInMemoryDiagnostics();
      final loud = await runWith(sink, sampleDoc(), 'int main() => 7;');

      expect(quiet.status, loud.status);
      expect(quiet.value, loud.value);
      expect(sink.events, hasLength(1));
    });
  });
}
