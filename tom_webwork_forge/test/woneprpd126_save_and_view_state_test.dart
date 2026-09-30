/// woneprpd126 — D12 §2.2/§2.3: a hosted save writes the container through
/// Webwork's own store, and the view state Forge persists is the view only.
///
/// **Deadline.** A save runs through the storage layer, so this file states
/// its own harness bound.
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_editors_shared/tom_editors_shared.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _locator = 'mem:/vault/doc.webwork.zip';
const _idRoot = 'd1260000-0000-4000-8000-000000000001';
const _idA = 'd1260000-0000-4000-8000-000000000002';
const _idB = 'd1260000-0000-4000-8000-000000000003';
const _secret = 'the body that must never reach Forge';

WebworkDocument _doc() => WebworkDocument(rootId: _idRoot)
  ..adoptSection(
    WebworkSection(
      id: _idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: _idA)),
        WebworkChild(ref: WebworkRef(sectionId: _idB)),
      ],
    ),
  )
  ..adoptSection(
    WebworkSection(
      id: _idA,
      headline: 'Chapter A',
      type: WebworkSectionType.text,
      content: const {'text': _secret},
    ),
  )
  ..adoptSection(
    WebworkSection(
      id: _idB,
      headline: 'Chapter B',
      type: WebworkSectionType.text,
    ),
  );

/// A hosted editor over an in-memory remote that already holds the document.
Future<({WebworkAppState app, ForgeWebworkEditor editor})> _hosted() async {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: InMemoryWebworkKeyStore(),
  );
  final lifecycle = WebworkLifecycleController(
    keys: keys,
    backends: [MemoryStorage(MemoryRemote())],
    codecs: const [WebworkBundleDocumentCodec()],
  );
  final open = WebworkOpenDocument(locator: _locator, document: _doc());
  await lifecycle.save(open);
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: lifecycle,
    keys: keys,
  );
  app.workspace.openDocument(open);
  return (
    app: app,
    editor: ForgeWebworkEditor(app: app, documentLocator: _locator),
  );
}

void main() {
  group('WONEPRPD126 §2.3 saving', () {
    testWidgets(
      'WONEPRPD126-1: a hosted save writes the container through the store '
      'and clears the tab [0930]',
      (tester) async {
        final h = (await tester.runAsync(_hosted))!;
        addTearDown(h.editor.dispose);
        addTearDown(h.app.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: Builder(builder: h.editor.buildMain)),
          ),
        );
        final document = h.app.workspace.documents[_locator]!;
        document.updateHeadline(_idB, 'Chapter B, saved from Forge');
        await tester.pump();
        expect(h.editor.isDirty.value, isTrue);

        await tester.runAsync(() async {
          expect(
            h.editor.executeAction(StandardEditingActions.saveActionId),
            isTrue,
          );
          for (var i = 0; i < 40 && document.dirty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        });
        await tester.pumpAndSettle();

        expect(document.dirty, isFalse, reason: 'the store cleared it');
        expect(
          h.editor.isDirty.value,
          isFalse,
          reason: "Forge's tab indicator",
        );
        final reread = (await tester.runAsync(
          () => h.app.lifecycle.open(_locator),
        ))!;
        expect(
          reread.document.sections[_idB]!.headline,
          'Chapter B, saved from Forge',
          reason: 'the container on the remote holds the edit',
        );
      },
    );

    test('WONEPRPD126-2: with nothing rendered there is nowhere to ask from, '
        'and the save says so [0930]', () async {
      final h = await _hosted();
      addTearDown(h.editor.dispose);
      addTearDown(h.app.dispose);
      expect(
        h.editor.executeAction(StandardEditingActions.saveActionId),
        isFalse,
      );
    });

    test(
      'WONEPRPD126-3: no document bytes travel through Forge [0930]',
      () async {
        final h = await _hosted();
        addTearDown(h.editor.dispose);
        addTearDown(h.app.dispose);
        expect(h.editor.getContent(), isNull);
        expect(
          h.editor.supportedActionIds,
          contains(StandardEditingActions.saveActionId),
        );
        // The host's save paths ask this first; non-null means the host writes
        // nothing of its own and marks nothing clean.
        expect(
          saveOwnedEditor(h.editor, trigger: ForgeSaveTrigger.automatic),
          isFalse,
          reason: 'an automatic save leaves Webwork to decide when to write',
        );
      },
    );
  });

  group('WONEPRPD126 §2.2 view state', () {
    test('WONEPRPD126-4: a round trip restores the tabs and touches no '
        'content [0930]', () async {
      final h = await _hosted();
      addTearDown(h.editor.dispose);
      addTearDown(h.app.dispose);
      final ws = h.app.workspace;
      ws.openSection(locator: _locator, sectionId: _idA);
      ws.openSection(locator: _locator, sectionId: _idB);
      ws.openSection(locator: _locator, sectionId: _idA);
      final document = ws.documents[_locator]!;
      final saves = document.saveCount;

      final state = h.editor.saveState()!;
      final encoded = jsonEncode(state);
      expect(
        encoded,
        isNot(contains(_secret)),
        reason: 'the view state carries ids, never content',
      );
      expect(encoded, isNot(contains('Chapter')));

      while (ws.panes.first.tabs.isNotEmpty) {
        ws.closeTab(0, 0);
      }
      h.editor.restoreState(jsonDecode(encoded) as Map<String, dynamic>);

      final tabs = ws.panes.first.tabs.map((t) => t.sectionId).toList();
      expect(tabs, containsAll([_idRoot, _idA, _idB]));
      expect(
        ws.panes.first.tabs[ws.panes.first.activeIndex].sectionId,
        _idA,
        reason: 'the active tab comes back active',
      );
      expect(document.dirty, isFalse);
      expect(document.saveCount, saves);
    });

    test('WONEPRPD126-5: a section that is gone is skipped, not recreated '
        '[0930]', () async {
      final h = await _hosted();
      addTearDown(h.editor.dispose);
      addTearDown(h.app.dispose);
      h.editor.restoreState({
        'version': ForgeWebworkEditor.viewStateVersion,
        'sections': ['d1260000-0000-4000-8000-00000000dead'],
        'active': 'd1260000-0000-4000-8000-00000000dead',
      });
      expect(
        h.app.workspace.panes.first.tabs.map((t) => t.sectionId),
        isNot(contains('d1260000-0000-4000-8000-00000000dead')),
      );
      expect(h.app.workspace.documents[_locator]!.dirty, isFalse);
    });
  });
}
