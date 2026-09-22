/// woneprpc107 — `agentsApi` gates a registration, and the recursion guard is
/// real.
///
/// The item's DONE-WHEN, end to end: "a `full`-profile script reaches the
/// agents corpus and an `agent`-profile one cannot import it; a document that
/// withholds `agentsApi` makes the `full` run behave like the `agent` one on
/// that axis (the exact shape of B29-7, for the second flag); and a test shows
/// a script cannot start another script."
///
/// The shape is `woneprpb29`'s R2 group, for the other flag — deliberately, so
/// the two gates are demonstrably the same mechanism rather than two that
/// resemble each other. What is *not* a copy is the last group: the dcli gate
/// exists to narrow ergonomics, and this one exists to bound a call graph.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000401';
const idNote = '7f3c9e21-2222-4a5b-8c6d-000000000402';

WebworkDocument sampleDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.adoptSection(WebworkSection(
    id: idRoot,
    headline: 'Programmable Handbook',
    type: WebworkSectionType.container,
    children: [WebworkChild(ref: WebworkRef(sectionId: idNote))],
  ));
  doc.adoptSection(WebworkSection(
    id: idNote,
    headline: 'Chapter One',
    type: WebworkSectionType.text,
    content: {
      'blocks': [
        {
          'type': 'paragraph',
          'id': 'p1',
          'data': {
            'delta': [
              {'insert': 'The quick brown fox.'},
            ],
          },
        },
      ],
    },
  ));
  doc.markClean();
  return doc;
}

Future<WebworkScriptResult> runScript(
  WebworkDocument document,
  String source, {
  ScriptProfile profile = ScriptProfile.full,
  ScriptingPermissionSet settings = ScriptingPermissionSet.empty,
  String? documentLocator,
  WebworkD4rtScriptHost? host,
}) =>
    (host ?? WebworkD4rtScriptHost()).run(WebworkScriptRun(
      document: document,
      documentLocator: documentLocator,
      source: WebworkScriptSource(
        source: source,
        sourceHash: webworkScriptSourceHash(source),
      ),
      profile: profile,
      settings: settings,
    ));

/// A program whose only requirement is that `package:webwork/agents.dart`
/// resolves.
///
/// It imports *and names* a member, so a build that registered the library but
/// nothing in it would fail here too.
const agentsProgram = '''
import 'package:webwork/agents.dart';

int main() => agents.tools.length;
''';

void main() {
  // ───────────────────────────────────────────────────────────────────────
  group('R1 the gate — a fact about a program, for the second flag', () {
    test('WONEPRPC107-S1: a full-profile script reaches the agents corpus '
        '[0922]', () async {
      final result = await runScript(sampleDoc(), agentsProgram);

      expect(result.error?.message, isNull);
      expect(result.status, ScriptRunStatus.ok);
      expect(result.value, 9,
          reason: 'the closed ten, minus the one that runs a program');
      expect(result.record.permissions.agentsApi, isTrue);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC107-S2: an agent-profile script does not [0922]', () async {
      final result = await runScript(
        sampleDoc(),
        agentsProgram,
        profile: ScriptProfile.agent,
      );

      expect(result.status, ScriptRunStatus.failed);
      expect(result.record.permissions.agentsApi, isFalse);
      // The import does not resolve, so it fails at load rather than at first
      // use — which is what an unregistered library means in d4rt, and what
      // makes the guard structural rather than a check somebody could skip.
      expect(result.error!.message, contains('package:webwork/agents.dart'));
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC107-S3: a document that withholds agentsApi makes a full run '
        'behave like an agent one on that axis [0922]', () async {
      final doc = sampleDoc();
      doc.updatePreferences('scripting', {
        'full': {'agentsApi': false},
      });

      final result = await runScript(doc, agentsProgram);

      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.message, contains('package:webwork/agents.dart'));
      // The record and the run cannot disagree: the same resolution built both.
      expect(result.record.profile, ScriptProfile.full);
      expect(result.record.permissions.agentsApi, isFalse);
      expect(result.record.documentWithheld, contains('agentsApi'));
      expect(result.record.documentNarrowed, isTrue);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC107-S4: the settings ceiling withholds it too [0922]',
        () async {
      final result = await runScript(
        sampleDoc(),
        agentsProgram,
        settings: ScriptingPermissionSet.fromMap({
          'full': {'agentsApi': false},
        }),
      );

      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.message, contains('package:webwork/agents.dart'));
      expect(result.record.permissions.agentsApi, isFalse);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC107-S5: the dcli gate and the agents gate are independent '
        '[0922]', () async {
      // Two gated corpora make four bridge sets, not two. A worker that keyed
      // its resident interpreters on one flag would hand a run the other
      // corpus because an earlier run with the same key had registered it —
      // which is the exact hazard `woneprpc103` found for the first flag, one
      // flag later.
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);

      final doc = sampleDoc();
      doc.updatePreferences('scripting', {
        'full': {'dcliBridges': false},
      });

      // dcli withheld, agents granted.
      final withAgents = await runScript(doc, agentsProgram, host: host);
      expect(withAgents.status, ScriptRunStatus.ok);

      // Same worker, immediately afterwards, same `dcliBridges: false` —
      // and the agents corpus must not come with it.
      final agentRun = await runScript(
        sampleDoc(),
        agentsProgram,
        profile: ScriptProfile.agent,
        host: host,
      );
      expect(agentRun.status, ScriptRunStatus.failed,
          reason: 'both runs have dcliBridges false; only the bridge *set* '
              'tells them apart');
      expect(host.workerSpawnCount, 1, reason: 'two interpreters, one isolate');
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R2 a script cannot start another script', () {
    test('WONEPRPC107-S6: webwork_run_script is not in the surface at all '
        '[0922]', () async {
      // Not "refused at call time": **absent**. The refusal's own code is what
      // says which, and the distinction is D35 §3.6's: a tool the registry
      // holds and this presentation does not must be indistinguishable from a
      // typo, whereas `E_SCRIPT_EXECUTION_DISABLED` would tell the caller the
      // tool exists and that consent is the only thing between them and it.
      //
      // Asserting merely that the call was *refused* does not discriminate:
      // the script context grants no consent either, so a presentation that
      // wrongly offered the tool would refuse it too — for the wrong reason,
      // with the wrong information in the message. The mutation that removed
      // the filter left this test green until it read the code.
      final result = await runScript(sampleDoc(), '''
import 'package:webwork/agents.dart';

List<String> main() {
  var out = <String>[];
  out.add(agents.tools.contains('webwork_run_script').toString());
  try {
    agents.invoke('webwork_run_script', {'sectionId': '$idNote'});
    out.add('called');
  } catch (e) {
    out.add(e.code);
    out.add(e.message);
  }
  return out;
}
''');

      expect(result.error?.message, isNull);
      expect((result.value! as List).cast<String>(), [
        'false',
        'E_INVALID_ARGUMENT',
        'No tool named "webwork_run_script".',
      ]);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC107-S7: authoring a script is offered; running it is not '
        '[0922]', () async {
      // D35 §3.4's separation, from inside a script. The section is created —
      // a reviewable artefact — and `run: true` is refused, because a script
      // context grants no execution consent. Both halves matter: a surface
      // that refused *authoring* would make the agent path worse without
      // making the guard stronger.
      final doc = sampleDoc();
      final result = await runScript(doc, '''
import 'package:webwork/agents.dart';

List<String> main() {
  var out = <String>[];
  var made = agents.invoke('webwork_create_script_section', {
    'headline': 'Written by a script',
    'source': 'int main() => 1;',
    'parentId': '$idRoot',
  });
  out.add(made['sectionId'].toString());
  try {
    agents.invoke('webwork_create_script_section', {
      'headline': 'And run',
      'source': 'int main() => 1;',
      'run': true,
    });
    out.add('ran');
  } catch (e) {
    out.add('refused');
  }
  return out;
}
''');

      expect(result.error?.message, isNull);
      final out = (result.value! as List).cast<String>();
      expect(out[1], 'refused');
      // And the refused call created nothing: the consent gate is checked
      // before the section exists.
      final scripts = doc.sections.values
          .where((s) => s.type == WebworkSectionType.script)
          .toList();
      expect(scripts, hasLength(1));
      expect(scripts.single.id, out[0]);
      expect(scripts.single.headline, 'Written by a script');
    }, timeout: const Timeout(Duration(seconds: 90)));
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R3 what the corpus is for', () {
    test('WONEPRPC107-S8: it reaches the index and the TOC, which the DOM does '
        'not [0922]', () async {
      // Withholding the corpus removes no capability — a `full` script reaches
      // the same document through `document`. What the corpus adds is the
      // half of the surface that is not a DOM walk: the D2 §5 index and the
      // §6 table of contents, in the same words an agent uses.
      final result = await runScript(
        sampleDoc(),
        '''
import 'package:webwork/agents.dart';

List<String> main() {
  var out = <String>[];
  var docs = agents.invoke('webwork_list_documents');
  out.add(docs[0]['documentLocator'].toString());
  out.add(docs[0]['title'].toString());
  var hits = agents.invoke('webwork_find_sections', {'query': 'quick fox'});
  out.add(hits.length.toString());
  out.add(hits[0]['sectionId'].toString());
  var toc = agents.invoke('webwork_get_toc');
  out.add(toc.length.toString());
  out.add(toc[1]['headline'].toString());
  return out;
}
''',
        documentLocator: 'handbook.webwork',
      );

      expect(result.error?.message, isNull);
      expect((result.value! as List).cast<String>(), [
        'handbook.webwork',
        'Programmable Handbook',
        '1',
        idNote,
        '2',
        'Chapter One',
      ]);
      expect(result.record.mutationCount, 0, reason: 'reads write nothing');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC107-S9: a tool write is a D2 mutation in the run\'s one undo '
        'group [0922]', () async {
      // Seam S8: a tool is not a second write path. In a worker isolate that is
      // not a preference — a write that did not pass the sink would change the
      // replica and never reach the document the user is editing.
      final doc = sampleDoc();
      final undo = WebworkUndoStack(doc);
      addTearDown(undo.dispose);

      final result = await runScript(doc, '''
import 'package:webwork/agents.dart';

String main() {
  agents.invoke('webwork_update_section', {
    'sectionId': '$idNote',
    'headline': 'Renamed by a tool',
  });
  var made = agents.invoke('webwork_create_section', {
    'type': 'todo',
    'headline': 'Chores',
    'parentId': '$idRoot',
  });
  return made['sectionId'].toString();
}
''');

      expect(result.error?.message, isNull);
      expect(doc.sections[idNote]!.headline, 'Renamed by a tool');
      expect(doc.sections[result.value! as String]!.type,
          WebworkSectionType.todo);
      expect(result.record.mutationCount, 2);
      expect(undo.undoCount, 1, reason: 'the run is one composite entry');

      await undo.undo();
      expect(doc.sections[idNote]!.headline, 'Chapter One');
      expect(doc.sections.containsKey(result.value! as String), isFalse);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC107-S10: a refusal carries its code into the script [0922]',
        () async {
      // D35 §3.6 makes the error set part of the contract, so a script has to
      // be able to read a code rather than match prose.
      final result = await runScript(sampleDoc(), '''
import 'package:webwork/agents.dart';

List<String> main() {
  var out = <String>[];
  try {
    agents.invoke('webwork_get_section', {'sectionId': 'nope'});
  } catch (e) {
    out.add(e.code);
    out.add(e.message);
  }
  try {
    agents.invoke('webwork_create_section', {'type': 'password', 'headline': 'x'});
  } catch (e) {
    out.add(e.code);
    out.add(e.argument.toString());
  }
  return out;
}
''');

      expect(result.error?.message, isNull);
      expect((result.value! as List).cast<String>(), [
        'E_NOT_FOUND',
        'No such section.',
        'E_INVALID_ARGUMENT',
        'type',
      ]);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });
}
