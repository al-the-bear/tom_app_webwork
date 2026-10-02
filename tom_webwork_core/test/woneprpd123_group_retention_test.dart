/// woneprpd123 — a group keeps one field edit per section, and nothing a
/// group undoes, redoes or rolls back changes because of it.
///
/// `webworkUndoHistoryDepth` bounds the history in entries; a group is one
/// entry. Measured, a script loop at the §6.2 budget made one entry hold
/// hundreds of megabytes of previous bodies. `WebworkMutationGroup` now keeps
/// only the first edit per section, which is the one that decides the result
/// when the group is undone newest-first. The property that has to hold is
/// that this is *invisible*: the random sequences below mix field edits with
/// structure, deletion and creation, and undo must land exactly on the state
/// before the group and redo exactly on the state after it.
library;

import 'dart:math';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _root = '00000000-0000-4000-8000-000000001230';
String _id(int n) =>
    '00000000-0000-4000-8000-${(1231 + n).toString().padLeft(12, '0')}';

WebworkDocument _document() {
  final doc = WebworkDocument(rootId: _root)
    ..attachSection(
      WebworkSection(
        id: _root,
        headline: 'Root',
        type: WebworkSectionType.container,
      ),
    );
  for (var i = 0; i < 4; i++) {
    doc.createSection(
      id: _id(i),
      type: WebworkSectionType.text,
      headline: 'S$i',
      content: {'text': 'body $i'},
      parentId: _root,
    );
  }
  doc.markClean();
  return doc;
}

/// Every section's fields and children, in a comparable form.
Map<String, String> _snapshot(WebworkDocument doc) => {
  for (final s in doc.sections.values)
    s.id: [
      s.headline,
      s.type.name,
      s.categories.join(','),
      '${s.content}',
      s.children.map((c) => c.ref.sectionId).join('>'),
    ].join(' | '),
};

/// One random mutation over the live sections.
void _step(WebworkDocument doc, Random rng, int i) {
  final ids = doc.sections.keys.where((id) => id != _root).toList();
  switch (rng.nextInt(7)) {
    case 0 || 1 || 2:
      if (ids.isEmpty) return;
      doc.updateContent(ids[rng.nextInt(ids.length)], {'text': 'write $i'});
    case 3:
      if (ids.isEmpty) return;
      doc.updateHeadline(ids[rng.nextInt(ids.length)], 'H$i');
    case 4:
      if (ids.isEmpty) return;
      doc.updateCategories(ids[rng.nextInt(ids.length)], ['c${i % 3}']);
    case 5:
      if (ids.length < 2) return;
      doc.deleteSection(ids[rng.nextInt(ids.length)]);
    case 6:
      doc.createSection(
        id: _id(100 + i),
        type: WebworkSectionType.text,
        headline: 'new $i',
        content: {'text': 'fresh $i'},
        parentId: _root,
      );
  }
}

void main() {
  group('WONEPRPD123 a group keeps one field edit per section', () {
    test('WONEPRPD123-1: ten thousand writes to one section hold one previous '
        'body, and undo/redo are exact [0930]', () async {
      final doc = _document();
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);
      final before = _snapshot(doc);

      final group = doc.beginGroup('Run script');
      for (var i = 0; i < 10000; i++) {
        doc.updateContent(_id(0), {'text': 'x' * (i % 97)});
      }
      doc.endGroup();

      expect(
        group.steps,
        hasLength(1),
        reason: 'the bound: one field edit per section, however many writes',
      );
      expect(stack.undoCount, 1, reason: 'still one history entry');
      final after = _snapshot(doc);

      await stack.undo();
      expect(_snapshot(doc), before);
      await stack.redo();
      expect(_snapshot(doc), after);
    });

    test(
      'WONEPRPD123-2: mixed random groups undo and redo exactly [0930]',
      () async {
        for (var seed = 0; seed < 60; seed++) {
          final doc = _document();
          final stack = WebworkUndoStack(doc);
          final rng = Random(seed);
          final before = _snapshot(doc);
          doc.runGroup('Run script', () {
            for (var i = 0; i < 40; i++) {
              _step(doc, rng, i);
            }
          });
          final after = _snapshot(doc);
          await stack.undo();
          expect(_snapshot(doc), before, reason: 'undo, seed $seed');
          await stack.redo();
          expect(_snapshot(doc), after, reason: 'redo, seed $seed');
          await stack.undo();
          expect(_snapshot(doc), before, reason: 'undo again, seed $seed');
          stack.dispose();
        }
      },
    );

    test('WONEPRPD123-3: a failed run rolls back exactly [0930]', () {
      for (var seed = 0; seed < 30; seed++) {
        final doc = _document();
        final rng = Random(1000 + seed);
        final before = _snapshot(doc);
        expect(
          () => doc.runGroup('Run script', () {
            for (var i = 0; i < 40; i++) {
              _step(doc, rng, i);
            }
            throw StateError('the script failed');
          }),
          throwsStateError,
        );
        expect(_snapshot(doc), before, reason: 'rollback, seed $seed');
      }
    });

    test(
      'WONEPRPD123-4: nested groups keep the outer result exact [0930]',
      () async {
        final doc = _document();
        final stack = WebworkUndoStack(doc);
        addTearDown(stack.dispose);
        final before = _snapshot(doc);
        doc.runGroup('Outer', () {
          doc.updateContent(_id(1), {'text': 'outer 1'});
          doc.runGroup('Inner', () {
            doc.updateContent(_id(1), {'text': 'inner'});
            doc.updateHeadline(_id(1), 'renamed');
          });
          doc.updateContent(_id(1), {'text': 'outer 2'});
        });
        final after = _snapshot(doc);
        await stack.undo();
        expect(_snapshot(doc), before);
        await stack.redo();
        expect(_snapshot(doc), after);
      },
    );
  });
}
