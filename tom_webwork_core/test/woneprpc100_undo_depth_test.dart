/// woneprpc100 — the D2 §7 history's depth is Webwork's number, and what
/// happens at it is pinned.
///
/// The stack is built on Forge's `DefaultUndoManager`, whose `maxEntries`
/// defaults to 100 — a number chosen for a diagram editor and inherited here
/// without anyone deciding. Measured through the real C1 editor,
/// `appflowy_editor` does not coalesce consecutive keystrokes, so ten
/// character insertions are ten entries; 100 is therefore about one sentence
/// of typing, and a user who cannot undo the last half-minute of their own
/// work does not have a history.
///
/// What is tested here is the **boundary**, because that is the part a reader
/// cannot infer from the constant: the oldest entry is dropped, the newest is
/// kept, the count stops growing, and the drop is silent. Each of those is a
/// decision (see `webworkUndoHistoryDepth`), and a decision nothing asserts is
/// a default waiting to be re-inherited.
library;

import 'package:test/test.dart';
import 'package:tom_forge_core/tom_forge_undo.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _idRoot = '00000000-0000-4000-8000-000000000801';
const _idText = '00000000-0000-4000-8000-000000000802';

WebworkDocument _doc() {
  final d = WebworkDocument(rootId: _idRoot);
  d.attachSection(WebworkSection(
      id: _idRoot, headline: 'Root', type: WebworkSectionType.container));
  d.attachSection(WebworkSection(
      id: _idText, headline: 'start', type: WebworkSectionType.text));
  d.markClean();
  return d;
}

void main() {
  group('WONEPRPC100 the history depth is chosen, not inherited', () {
    test('WONEPRPC100-1: the depth is Webwork\'s, not the Forge default '
        '[0922]', () {
      // The whole point of the item: 100 is the manager's default and this is
      // not it. Asserting the *inequality* as well as the value is what makes
      // a silent revert to the inherited number fail here.
      expect(webworkUndoHistoryDepth, isNot(100),
          reason: 'inheriting the diagram editor\'s bound is the state this '
              'item existed to leave');
      expect(webworkUndoHistoryDepth, 1000);

      final stack = WebworkUndoStack(_doc());
      addTearDown(stack.dispose);
      expect(stack.manager.maxEntries, webworkUndoHistoryDepth,
          reason: 'the constant has to reach the manager, or it is a number in '
              'a doc comment');
    });

    test('WONEPRPC100-2: at the bound the oldest goes and the newest stays '
        '[0922]', () async {
      final document = _doc();
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);

      // One past the bound, each write distinguishable by its headline.
      for (var i = 0; i <= webworkUndoHistoryDepth; i++) {
        document.updateHeadline(_idText, 'edit-$i');
      }

      expect(stack.undoCount, webworkUndoHistoryDepth,
          reason: 'the count stops growing rather than the push being refused');
      expect(document.sections[_idText]!.headline,
          'edit-$webworkUndoHistoryDepth');

      // Undo everything the history still holds. The *first* write's inverse
      // was dropped, so the earliest state reachable is the one it produced —
      // not the original 'start'.
      while (stack.canUndo) {
        await stack.undo();
      }
      expect(document.sections[_idText]!.headline, 'edit-0',
          reason: 'the oldest entry is the one dropped, so undoing everything '
              'left reaches the state after the first write and not before it');
      expect(document.sections[_idText]!.headline, isNot('start'),
          reason: 'and the pre-history state is genuinely unreachable — which '
              'is what a bound MEANS, and the thing a reader should be able to '
              'find asserted somewhere');
    });

    test('WONEPRPC100-3: the drop is silent, by decision [0922]', () async {
      // Deliberate, and pinned so that adding a notice later is a decision
      // someone makes rather than a default that creeps in: past the bound
      // *every* write drops an entry, so a notice would be permanently on.
      final document = _doc();
      final events = <UndoEvent>[];
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);
      stack.manager.onUndoEvent.listen(events.add);

      for (var i = 0; i <= webworkUndoHistoryDepth; i++) {
        document.updateHeadline(_idText, 'edit-$i');
      }
      await Future<void>.delayed(Duration.zero);

      expect(events.where((e) => e.type == UndoEventType.pushed).length,
          webworkUndoHistoryDepth + 1,
          reason: 'every write is still announced as a push — the truncation '
              'is not reported as a failed one');
      expect(events.map((e) => e.type).toSet(), {UndoEventType.pushed},
          reason: 'and nothing else is emitted: there is no truncation event, '
              'which is what "silent" means here');
    });

    test('WONEPRPC100-4: a group is one entry however much it writes [0922]',
        () async {
      // Why a D32 §3.1 script run needs no exemption: the run is wrapped in
      // one group, so a script writing in a loop spends ONE entry rather than
      // exhausting the history. (What a count cannot bound is the memory that
      // one composite entry retains — see `woneprpd123`.)
      final document = _doc();
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);

      await document.runGroupAsync('Script run', () async {
        for (var i = 0; i < 50; i++) {
          document.updateHeadline(_idText, 'scripted-$i');
        }
      });

      expect(stack.undoCount, 1,
          reason: 'fifty writes inside one group are one entry');
      await stack.undo();
      expect(document.sections[_idText]!.headline, 'start',
          reason: 'and undoing it reverses all fifty, newest first');
    });
  });
}
