/// woneqr34 item 2 — a merge leaves the shell's history and index bound.
///
/// D2 §7 makes applying a merge result one composite group on the open
/// document. The shell used to watch for the opposite: a save that lost its
/// race handed the handle a new document, and the shell threw its undo history
/// away and re-followed the new model. These pin the replacement contract at
/// the shell — the same history object, one more entry, and an index that
/// already answers from the merged text.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '34a00001-0000-4000-8000-000000000001';
const idIntro = '34a00002-0000-4000-8000-000000000002';
const idNotes = '34a00003-0000-4000-8000-000000000003';

WebworkDocument seed() => WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef.section(idIntro)),
          WebworkChild(ref: WebworkRef.section(idNotes)),
        ],
      ),
      WebworkSection(
        id: idIntro,
        headline: 'Intro',
        type: WebworkSectionType.text,
        content: const {'text': 'base'},
      ),
      WebworkSection(
          id: idNotes, headline: 'Notes', type: WebworkSectionType.container),
    ]);

WebworkAppState buildState() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    sync: WebworkSyncController.unsynced(),
  );
}

void main() {
  late Directory dir;

  setUp(() {
    dir = workspaceZtmp().createTempSync('woneqr34_ui_merge');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test(
      'WONEQR34-UI-1: a save that loses its race keeps the shell\'s undo '
      'history, adds one entry for the merge, and the merge undoes in one step '
      '[1002]', () async {
    final state = buildState();
    addTearDown(state.dispose);
    final locator = '${dir.path}/doc.webwork';
    await state.lifecycle.create(locator, seed());

    final mine = await state.lifecycle.open(locator);
    state.workspace.openDocument(mine);
    final history = state.undoFor(locator)!;
    mine.document.updateHeadline(idIntro, 'Mine');
    expect(history.undoCount, 1);

    final theirs = await state.lifecycle.open(locator);
    theirs.document.updateContent(idIntro, const {'text': 'theirs'});
    theirs.document.updateHeadline(idNotes, 'Agenda');
    await state.lifecycle.save(theirs);

    final result = await state.lifecycle.save(mine);
    expect(result.attempts, 2, reason: 'precondition: the save lost a race');
    state.workspace.documentSaved(locator);

    expect(identical(state.undoFor(locator), history), isTrue,
        reason: 'the history is the one the user was building');
    expect(identical(state.workspace.documents[locator], mine.document),
        isTrue);
    expect(history.undoCount, 2);
    expect(history.manager.nextUndoLabel, webworkMergeLabel);
    expect(
      state.search
          .query(const WebworkSearchQuery(text: 'Agenda'))
          .map((e) => e.sectionId),
      [idNotes],
      reason: 'the index followed the merge on the change stream',
    );

    await state.undo(locator);
    final intro = mine.document.sections[idIntro]!;
    expect(intro.content['text'], 'base', reason: 'the merge, undone whole');
    expect(intro.headline, 'Mine', reason: 'and the edit before it kept');
    expect(mine.document.sections[idNotes]!.headline, 'Notes');

    await state.undo(locator);
    expect(mine.document.sections[idIntro]!.headline, 'Intro');
  });
}
