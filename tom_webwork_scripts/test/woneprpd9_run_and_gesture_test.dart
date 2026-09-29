/// woneprpd9 — an edit made while a script runs is not the script's.
///
/// A run is one undo group held open across the whole run. The writes it
/// replays arrive through a port listener registered when the worker was
/// spawned, which is not the run's own context — so the host runs each one in
/// the run's context, and the document collects into the run's group only
/// what is written there.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000901';
const idNote = '7f3c9e21-2222-4a5b-8c6d-000000000902';
const idOther = '7f3c9e21-3333-4a5b-8c6d-000000000903';

const _script = '''
import 'package:webwork/webwork.dart';

int main() {
  document.require('$idNote').headline = 'script, first';
  print('between');
  document.require('$idNote').headline = 'script, second';
  return 0;
}
''';

WebworkDocument doc() {
  final d = WebworkDocument(rootId: idRoot);
  d.adoptSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    children: [
      WebworkChild(ref: WebworkRef(sectionId: idNote)),
      WebworkChild(ref: WebworkRef(sectionId: idOther)),
    ],
  ));
  d.adoptSection(WebworkSection(
      id: idNote, headline: 'Notes', type: WebworkSectionType.text));
  d.adoptSection(WebworkSection(
      id: idOther, headline: 'Other', type: WebworkSectionType.text));
  d.markClean();
  return d;
}

void main() {
  late WebworkD4rtScriptHost host;

  setUp(() => host = WebworkD4rtScriptHost());
  tearDown(() => host.dispose());

  for (final warm in [false, true]) {
    test(
        'WONEPRPD9-S${warm ? 2 : 1}: an edit made mid-run is its own entry, '
        'on a ${warm ? 'resident' : 'fresh'} worker', () async {
      if (warm) {
        // The listener that replays this run's writes was registered during
        // an earlier run, in that run's context.
        await host.run(WebworkScriptRun(
          document: doc(),
          source: const WebworkScriptSource(source: _script),
        ));
      }
      final document = doc();
      final history = WebworkUndoStack(document);
      addTearDown(history.dispose);
      var typed = false;

      final result = await host.run(WebworkScriptRun(
        document: document,
        source: const WebworkScriptSource(source: _script),
        onOutput: (_) {
          // The user, typing in another section while the script runs.
          typed = true;
          document.updateHeadline(idOther, 'typed');
        },
      ));

      expect(result.ok, isTrue, reason: '${result.error?.message}');
      expect(typed, isTrue, reason: 'anti-vacuity: the edit was made mid-run');
      expect(document.sections[idNote]!.headline, 'script, second');
      expect(history.undoCount, 2,
          reason: 'the run is one entry and the typing is another');

      await history.undo();

      expect(document.sections[idNote]!.headline, 'Notes',
          reason: 'the run is undone whole, both of its writes');
      expect(document.sections[idOther]!.headline, 'typed',
          reason: 'and it took nothing of the user\'s with it');
    });
  }
}
