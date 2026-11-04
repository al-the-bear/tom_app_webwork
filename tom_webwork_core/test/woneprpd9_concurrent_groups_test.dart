/// woneprpd9 — two actors, one document, two undo entries.
///
/// A group used to collect every inverse produced while it was open, whoever
/// produced it. Two things hold a group open across an `await`: a script run
/// and the board's drop. A card dragged while a script was running put one
/// actor's writes into the other's entry, and Undo reversed a mixture.
///
/// An asynchronous group now collects the writes made **in its own context**
/// and no others. Everything else goes where it would have gone had the group
/// not been open.
library;

import 'dart:async';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = 'a0000000-0000-4000-8000-000000000001';
const idA = 'b0000000-0000-4000-8000-00000000000a';
const idB = 'b0000000-0000-4000-8000-00000000000b';
const idC = 'b0000000-0000-4000-8000-00000000000c';

class _Recorder implements WebworkMutationRecorder {
  final List<WebworkMutation> entries = [];

  @override
  void record(WebworkMutation mutation) => entries.add(mutation);

  @override
  void recordAnnotation(WebworkAnnotationEdit edit) =>
      throw UnsupportedError('no annotation is recorded in this test');

  @override
  Future<T> group<T>(String label, Future<T> Function() body) => body();
}

void main() {
  late WebworkDocument doc;
  late _Recorder history;

  String headline(String id) => doc.sections[id]!.headline;

  setUp(() {
    doc = WebworkDocument(rootId: idRoot)
      ..createSection(
          id: idRoot, headline: 'Root', type: WebworkSectionType.container);
    for (final id in [idA, idB, idC]) {
      doc.createSection(
          id: id,
          headline: 'before',
          type: WebworkSectionType.text,
          parentId: idRoot);
    }
    history = _Recorder();
    doc.recorder = history;
  });

  test('WONEPRPD9-1: two groups open at once each collect their own writes',
      () async {
    final scriptMayWrite = Completer<void>();
    final gestureMayEnd = Completer<void>();

    final script = doc.runGroupAsync('Run "Tidy"', () async {
      doc.updateHeadline(idA, 'script 1');
      await scriptMayWrite.future;
      doc.updateHeadline(idA, 'script 2');
    });
    final gesture = doc.runGroupAsync('Move card', () async {
      doc.updateHeadline(idB, 'gesture');
      scriptMayWrite.complete();
      await gestureMayEnd.future;
    });
    gestureMayEnd.complete();
    await Future.wait([script, gesture]);

    expect(history.entries.map((e) => e.label),
        unorderedEquals(['Run "Tidy"', 'Move card']));

    history.entries.singleWhere((e) => e.label == 'Move card').undo(doc);
    expect(headline(idB), 'before');
    expect(headline(idA), 'script 2',
        reason: 'undoing the gesture leaves the script\'s work alone');

    history.entries.singleWhere((e) => e.label == 'Run "Tidy"').undo(doc);
    expect(headline(idA), 'before');
  });

  test('WONEPRPD9-2: an edit made by hand while a run is open is an entry of '
      'its own', () async {
    final release = Completer<void>();
    final script = doc.runGroupAsync('Run "Tidy"', () async {
      doc.updateHeadline(idA, 'script');
      await release.future;
    });

    // Typed by the user, from outside the run.
    doc.updateHeadline(idC, 'typed');
    expect(history.entries.single.label, isNot('Run "Tidy"'),
        reason: 'recorded at once, as it would be with no run in flight');

    release.complete();
    await script;

    expect(history.entries, hasLength(2));
    history.entries.last.undo(doc);
    expect(headline(idA), 'before');
    expect(headline(idC), 'typed');
  });

  test('WONEPRPD9-3: a run that fails rolls back its own writes and nobody '
      'else\'s', () async {
    final release = Completer<void>();
    final script = doc.runGroupAsync<void>('Run "Tidy"', () async {
      doc.updateHeadline(idA, 'script');
      await release.future;
      throw StateError('the script failed');
    });
    final gesture = doc.runGroupAsync('Move card', () async {
      doc.updateHeadline(idB, 'gesture');
      release.complete();
      await Future<void>.delayed(Duration.zero);
      doc.updateHeadline(idB, 'gesture, later');
    });

    await expectLater(script, throwsStateError);
    await gesture;

    expect(headline(idA), 'before');
    expect(headline(idB), 'gesture, later');
    expect(history.entries.single.label, 'Move card',
        reason: 'the other group stayed open through the rollback and '
            'closed normally');
  });

  test('WONEPRPD9-4: a group opened inside a run is part of that run',
      () async {
    await doc.runGroupAsync('Run "Tidy"', () async {
      doc.updateHeadline(idA, 'outer');
      await doc.runGroupAsync('inner step', () async {
        await Future<void>.delayed(Duration.zero);
        doc.updateHeadline(idB, 'inner');
      });
      doc.runGroup('sync step', () => doc.updateHeadline(idC, 'sync'));
    });

    expect(history.entries.single.label, 'Run "Tidy"');
    history.entries.single.undo(doc);
    expect([headline(idA), headline(idB), headline(idC)],
        ['before', 'before', 'before']);
  });

  test('WONEPRPD9-5: a callback registered elsewhere joins the run only '
      'when it is run in the run\'s context', () async {
    // The shape of a port listener set up before the run began: it fires in
    // the context it was registered in, which is not the run's.
    final port = StreamController<void Function()>(sync: true);
    port.stream.listen((write) => write());

    await doc.runGroupAsync('Run "Tidy"', () async {
      final mine = Zone.current;
      port.add(() => doc.updateHeadline(idA, 'unbound'));
      port.add(() => mine.run(() => doc.updateHeadline(idB, 'bound')));
    });
    await port.close();

    expect(history.entries.map((e) => e.label).toList(),
        [isNot('Run "Tidy"'), 'Run "Tidy"'],
        reason: 'the unbound write was recorded on its own, at once');
    history.entries.last.undo(doc);
    expect(headline(idB), 'before');
    expect(headline(idA), 'unbound');
  });

  test('WONEPRPD9-6: with one actor nothing changes — one run, one entry',
      () async {
    await doc.runGroupAsync('Run "Tidy"', () async {
      doc.updateHeadline(idA, 'one');
      await Future<void>.delayed(Duration.zero);
      doc.updateHeadline(idB, 'two');
    });
    doc.beginGroup('By hand');
    doc.updateHeadline(idC, 'three');
    doc.endGroup();

    expect(history.entries.map((e) => e.label), ['Run "Tidy"', 'By hand']);
  });

  group('the history\'s own group', () {
    late WebworkUndoStack stack;

    setUp(() => stack = WebworkUndoStack(doc));
    tearDown(() => stack.dispose());

    test('WONEPRPD9-7: an edit recorded while a history group is open is an '
        'entry of its own', () async {
      final release = Completer<void>();
      final gesture = stack.group('Move card', () async {
        doc.updateHeadline(idA, 'gesture 1');
        await release.future;
        doc.updateHeadline(idB, 'gesture 2');
      });

      doc.updateHeadline(idC, 'typed');
      expect(stack.undoCount, 1,
          reason: 'recorded at once, not held until the gesture closes');

      release.complete();
      await gesture;
      expect(stack.undoCount, 2);

      await stack.undo();
      expect([headline(idA), headline(idB), headline(idC)],
          ['before', 'before', 'typed'],
          reason: 'the gesture is undone whole, and the typing is not part '
              'of it');
    });

    test('WONEPRPD9-8: a history group holding one entry is that entry',
        () async {
      await stack.group('Import calendar', () async {
        doc.updateHeadline(idA, 'only');
      });

      expect(stack.undoCount, 1);
      await stack.undo();
      expect(headline(idA), 'before');
    });
  });
}
