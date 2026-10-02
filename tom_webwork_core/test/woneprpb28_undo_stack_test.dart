/// woneprpb28 — the D2 §7 undo history, and `updatePreferences` as its first
/// client.
///
/// D32 §4.3.2 says editing a document's scripting preferences is "undoable, on
/// the change stream, marking the document dirty". woneprp9 delivered the last
/// two; there was no undo stack in `tom_webwork_core`, so the first was a claim
/// the code could not meet — and a permission narrowing a user cannot take back
/// is a worse trap than one they cannot make.
///
/// The DONE-WHEN of the todo is the spine of this file:
///
/// * undo after a preference change restores the previous mapping
///   byte-identically, **including the absent-key case** (`null`);
/// * redo re-applies it;
/// * neither touches any section's `modified`.
///
/// Around that sit the §7 properties the stack has to hold for every other
/// client that will follow: one gesture is one entry, a group is one entry, the
/// history spans saves, and undoing past a save re-dirties the document (§8.1).
library;

import 'package:test/test.dart';
import 'package:tom_forge_core/tom_forge_undo.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _scripting = WebworkPreferences.scriptingGroup;

WebworkDocument documentWithRoot() {
  final doc = WebworkDocument(rootId: 'root');
  doc.attachSection(WebworkSection(
    id: 'root',
    headline: 'Root',
    type: WebworkSectionType.container,
  ));
  doc.markClean();
  return doc;
}

void main() {
  group('WONEPRPB28 §7 — the stack is the Forge contract, reused', () {
    test('WONEPRPB28-1: installs itself as the document recorder [0810]', () {
      final doc = documentWithRoot();
      final stack = WebworkUndoStack(doc);

      expect(doc.recorder, same(stack));
      expect(stack.manager, isA<ForgeUndoManager>());
      expect(stack.canUndo, isFalse);
      expect(stack.canRedo, isFalse);
    });

    test('WONEPRPB28-2: dispose detaches only its own binding [0810]', () {
      final doc = documentWithRoot();
      final first = WebworkUndoStack(doc);
      final second = WebworkUndoStack(doc);

      // `second` replaced `first` as the recorder; disposing the superseded
      // one must not silence the live one.
      first.dispose();
      expect(doc.recorder, same(second));

      second.dispose();
      expect(doc.recorder, isNull);
    });
  });

  group('WONEPRPB28 §4.3.2 — preferences are undoable', () {
    test('WONEPRPB28-3: undo restores the previous mapping exactly [0810]',
        () async {
      final doc = documentWithRoot();
      doc.updatePreferences(_scripting, {'timeout': 30, 'dcliBridges': false});
      final before = doc.preferences[_scripting];
      final stack = WebworkUndoStack(doc);

      doc.updatePreferences(_scripting, {'timeout': 5, 'dcliBridges': false});
      expect(doc.preferences[_scripting], {'timeout': 5, 'dcliBridges': false});

      await stack.undo();
      expect(doc.preferences[_scripting], before);
      expect(doc.preferences[_scripting], {'timeout': 30, 'dcliBridges': false});
    });

    test('WONEPRPB28-4: the absent-key case round-trips [0810]', () async {
      // The `null` mapping removes the group. Its inverse is not "an empty
      // map" — a group that is absent and a group that is present-and-empty
      // are different documents, and only one of them serializes a
      // `preferences:` key.
      final doc = documentWithRoot();
      final stack = WebworkUndoStack(doc);

      expect(doc.preferences[_scripting], isNull);
      doc.updatePreferences(_scripting, {'timeout': 5});
      expect(doc.preferences[_scripting], {'timeout': 5});

      await stack.undo();
      expect(doc.preferences[_scripting], isNull,
          reason: 'the group was absent before, so it must be absent again');
      expect(doc.preferences.isEmpty, isTrue);

      await stack.redo();
      expect(doc.preferences[_scripting], {'timeout': 5});

      await stack.undo();
      expect(doc.preferences[_scripting], isNull);
    });

    test('WONEPRPB28-5: removing a group undoes to the group [0810]', () async {
      final doc = documentWithRoot();
      doc.updatePreferences(_scripting, {'timeout': 30});
      final stack = WebworkUndoStack(doc);

      doc.updatePreferences(_scripting, null);
      expect(doc.preferences[_scripting], isNull);

      await stack.undo();
      expect(doc.preferences[_scripting], {'timeout': 30});
    });

    test('WONEPRPB28-6: redo re-applies, and alternates without drift [0810]',
        () async {
      final doc = documentWithRoot();
      doc.updatePreferences(_scripting, {'timeout': 30});
      final stack = WebworkUndoStack(doc);
      doc.updatePreferences(_scripting, {'timeout': 5});

      for (var i = 0; i < 3; i++) {
        await stack.undo();
        expect(doc.preferences[_scripting], {'timeout': 30}, reason: 'pass $i');
        await stack.redo();
        expect(doc.preferences[_scripting], {'timeout': 5}, reason: 'pass $i');
      }
    });

    test('WONEPRPB28-7: neither direction touches a section modified [0810]',
        () async {
      final doc = documentWithRoot();
      final stack = WebworkUndoStack(doc);
      final stamp = doc.root.modified;

      doc.updatePreferences(_scripting, {'timeout': 5});
      await stack.undo();
      await stack.redo();

      expect(doc.root.modified, stamp);
    });

    test('WONEPRPB28-8: a no-op write pushes no entry [0810]', () {
      final doc = documentWithRoot();
      doc.updatePreferences(_scripting, {'timeout': 5});
      final stack = WebworkUndoStack(doc);

      expect(doc.updatePreferences(_scripting, {'timeout': 5}), isNull);
      expect(stack.canUndo, isFalse,
          reason: 'an entry that undoes nothing costs the user a keypress to '
              'discover');
    });
  });

  group('WONEPRPB28 §7 — grouping and the save boundary', () {
    test('WONEPRPB28-9: one group is one entry, undone whole [0810]', () async {
      final doc = documentWithRoot();
      final stack = WebworkUndoStack(doc);

      doc.runGroup('Narrow permissions', () {
        doc.updatePreferences(_scripting, {'timeout': 5});
        doc.updateHeadline('root', 'Renamed');
      });

      expect(stack.undoCount, 1);
      await stack.undo();
      expect(stack.undoCount, 0);
      expect(doc.preferences[_scripting], isNull);
      expect(doc.root.headline, 'Root');

      await stack.redo();
      expect(doc.preferences[_scripting], {'timeout': 5});
      expect(doc.root.headline, 'Renamed');
    });

    test('WONEPRPB28-10: a failed group leaves no entry [0810]', () {
      final doc = documentWithRoot();
      final stack = WebworkUndoStack(doc);

      expect(
        () => doc.runGroup('Doomed', () {
          doc.updatePreferences(_scripting, {'timeout': 5});
          throw StateError('boom');
        }),
        throwsStateError,
      );

      expect(stack.undoCount, 0,
          reason: 'the rollback must not deposit an entry whose undo '
              're-applies the run it just discarded');
      expect(doc.preferences[_scripting], isNull);
    });

    test('WONEPRPB28-11: the history spans a save [0810]', () async {
      final doc = documentWithRoot();
      final stack = WebworkUndoStack(doc);

      doc.updatePreferences(_scripting, {'timeout': 5});
      doc.markClean();
      expect(doc.dirty, isFalse);
      expect(stack.undoCount, 1,
          reason: '§7: saving does not clear the stacks');

      await stack.undo();
      expect(doc.preferences[_scripting], isNull);
      expect(doc.dirty, isTrue,
          reason: '§8.1: undoing past a save makes the document unsaved again');
    });

    test('WONEPRPB28-12: a new edit clears the redo history [0810]', () async {
      final doc = documentWithRoot();
      final stack = WebworkUndoStack(doc);

      doc.updatePreferences(_scripting, {'timeout': 5});
      await stack.undo();
      expect(stack.canRedo, isTrue);

      doc.updatePreferences(_scripting, {'timeout': 9});
      expect(stack.canRedo, isFalse);
      expect(stack.undoCount, 1);
    });
  });

  group('WONEPRPB28 §7 — section edits redo through captured inverses', () {
    test('WONEPRPB28-13: a field edit restores stamp and body [0810]',
        () async {
      final doc = documentWithRoot();
      doc.createSection(
          id: 's1', type: WebworkSectionType.text, headline: 'One');
      final stack = WebworkUndoStack(doc);
      final before = doc.sections['s1']!.modified;

      doc.updateHeadline('s1', 'Two');
      final after = doc.sections['s1']!.modified;

      await stack.undo();
      expect(doc.sections['s1']!.headline, 'One');
      expect(doc.sections['s1']!.modified, before,
          reason: 'a restored body under a fresh stamp still looks edited');

      await stack.redo();
      expect(doc.sections['s1']!.headline, 'Two');
      expect(doc.sections['s1']!.modified, after,
          reason: 'the redo restores the stamp the edit produced, not a new '
              'one — otherwise undo/redo would drift the document forward');
    });

    test('WONEPRPB28-14: creation and deletion round-trip [0810]', () async {
      final doc = documentWithRoot();
      final stack = WebworkUndoStack(doc);

      doc.createSection(
          id: 's1', type: WebworkSectionType.text, parentId: 'root', index: 0);
      expect(doc.sections.containsKey('s1'), isTrue);
      expect(doc.root.children, hasLength(1));

      await stack.undo();
      expect(doc.sections.containsKey('s1'), isFalse);
      expect(doc.root.children, isEmpty);

      await stack.redo();
      expect(doc.sections.containsKey('s1'), isTrue);
      expect(doc.root.children, hasLength(1));
    });

    test('WONEPRPB28-15: undo emits with origin undo, redo does too [0810]',
        () async {
      final doc = documentWithRoot();
      final stack = WebworkUndoStack(doc);
      doc.updatePreferences(_scripting, {'timeout': 5});

      final origins = <WebworkChangeOrigin>[];
      doc.changes.listen((e) => origins.add(e.origin));

      await stack.undo();
      await stack.redo();

      expect(origins, [WebworkChangeOrigin.undo, WebworkChangeOrigin.undo],
          reason: 'an undo *is* a mutation; a consumer that had to tell the '
              'difference would be a consumer with a second code path');
    });
  });
}
