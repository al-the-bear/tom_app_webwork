/// swd20 — Workspace controller: multi-document panes/tabs, split, drag-move,
/// activity-panel collapse, view mode, and dirty tracking (spec_app_shell §2).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idA = '00000000-0000-4000-8000-000000000002';
const idB = '00000000-0000-4000-8000-000000000003';

WebworkDocument doc({String root = idRoot}) {
  final d = WebworkDocument(rootId: root);
  d.adoptSection(WebworkSection(
    id: root,
    headline: 'Root',
    type: WebworkSectionType.container,
    children: [
      WebworkChild(ref: WebworkRef(sectionId: idA)),
      WebworkChild(ref: WebworkRef(sectionId: idB)),
    ],
  ));
  d.adoptSection(WebworkSection(id: idA, headline: 'A', type: WebworkSectionType.text));
  d.adoptSection(WebworkSection(id: idB, headline: 'B', type: WebworkSectionType.text));
  return d;
}

/// A save handle for a document that has never been written. A null head means
/// "no container yet", which is exactly what a document these tests never
/// persist should carry.
WebworkOpenDocument opened(String locator, [WebworkDocument? document]) =>
    WebworkOpenDocument(locator: locator, document: document ?? doc());

void main() {
  group('documents', () {
    test('openDocument reveals the root section as a tab', () {
      final c = WebworkWorkspaceController();
      c.openDocument(opened('a.webwork'));
      expect(c.documents.keys, ['a.webwork']);
      expect(c.activeTab!.sectionId, idRoot);
    });

    test('closeDocument drops model and its tabs, collapsing empty panes', () {
      final c = WebworkWorkspaceController();
      c.openDocument(opened('a.webwork'));
      c.openSection(locator: 'a.webwork', sectionId: idA, split: true);
      expect(c.panes, hasLength(2));
      c.closeDocument('a.webwork');
      expect(c.documents, isEmpty);
      expect(c.panes, hasLength(1));
      expect(c.activeTab, isNull);
    });
  });

  group('tabs', () {
    test('openSection reveals an existing tab instead of duplicating', () {
      final c = WebworkWorkspaceController();
      c.openDocument(opened('a.webwork'));
      c.openSection(locator: 'a.webwork', sectionId: idA);
      c.openSection(locator: 'a.webwork', sectionId: idA);
      expect(c.activePane.tabs, hasLength(2)); // root + A, not root + A + A
    });

    test('the same section can be open in two panes as distinct tabs', () {
      final c = WebworkWorkspaceController();
      c.openDocument(opened('a.webwork'));
      final first = c.activeTab!;
      final second =
          c.openSection(locator: 'a.webwork', sectionId: idRoot, split: true);
      expect(identical(first, second), isFalse);
      expect(c.panes, hasLength(2));
    });

    test('closeTab removes the tab and prunes an emptied non-last pane', () {
      final c = WebworkWorkspaceController();
      c.openDocument(opened('a.webwork'));
      c.openSection(locator: 'a.webwork', sectionId: idA, split: true);
      c.closeTab(1, 0);
      expect(c.panes, hasLength(1));
    });

    test('reorderTab moves within a pane', () {
      final c = WebworkWorkspaceController();
      c.openDocument(opened('a.webwork'));
      c.openSection(locator: 'a.webwork', sectionId: idA);
      c.reorderTab(0, 0, 1);
      expect(c.activePane.tabs.first.sectionId, idA);
    });

    test('moveTab across panes removes the emptied source pane', () {
      final c = WebworkWorkspaceController();
      c.openDocument(opened('a.webwork'));
      c.openSection(locator: 'a.webwork', sectionId: idA, split: true);
      // Pane 1 has one tab (A); move it back to pane 0.
      c.moveTab(fromPaneIndex: 1, fromTabIndex: 0, toPaneIndex: 0);
      expect(c.panes, hasLength(1));
      expect(c.activePane.tabs.map((t) => t.sectionId), containsAll([idRoot, idA]));
    });
  });

  group('panes', () {
    test('splitRight refuses a 5th pane', () {
      final c = WebworkWorkspaceController();
      c.openDocument(opened('a.webwork'));
      expect(c.splitRight(), 1);
      expect(c.splitRight(), 2);
      expect(c.splitRight(), 3);
      expect(c.splitRight(), -1);
      expect(c.panes, hasLength(WebworkWorkspaceController.maxPanes));
    });

    test('closePane never removes the last pane; clears it instead', () {
      final c = WebworkWorkspaceController();
      c.openDocument(opened('a.webwork'));
      c.closePane(0);
      expect(c.panes, hasLength(1));
      expect(c.panes.first.isEmpty, isTrue);
    });
  });

  group('activity panel', () {
    test('re-selecting the active area collapses the side panel', () {
      final c = WebworkWorkspaceController();
      c.setActivityArea(WebworkActivityArea.search);
      expect(c.activityArea, WebworkActivityArea.search);
      expect(c.sidePanelCollapsed, isFalse);
      c.setActivityArea(WebworkActivityArea.search);
      expect(c.sidePanelCollapsed, isTrue);
      c.setActivityArea(WebworkActivityArea.explorer);
      expect(c.sidePanelCollapsed, isFalse);
    });
  });

  group('view mode & dirty', () {
    test('view mode is per tab', () {
      final c = WebworkWorkspaceController();
      c.openDocument(opened('a.webwork'));
      final tab = c.activeTab!;
      c.setViewMode(tab, WebworkViewMode.source);
      expect(tab.viewMode, WebworkViewMode.source);
    });

    test('dirty tracking is a projection of the documents themselves', () {
      final c = WebworkWorkspaceController();
      final open = opened('a.webwork');
      c.openDocument(open);
      expect(c.hasDirtyDocuments, isFalse);

      // No shell-side marking: a §2.3 mutation is the only way a document
      // becomes dirty, and the controller reads the document.
      open.document.updateHeadline(open.document.rootId, 'Edited');
      expect(c.isDirty('a.webwork'), isTrue);
      expect(c.dirtyDocuments, {'a.webwork'});

      // What a save does, from the controller's point of view.
      open.document.markClean();
      expect(c.hasDirtyDocuments, isFalse);

      // And a document that is not open is not dirty, whatever its model says.
      open.document.updateHeadline(open.document.rootId, 'Edited again');
      c.closeDocument('a.webwork');
      expect(c.isDirty('a.webwork'), isFalse);
      expect(c.hasDirtyDocuments, isFalse);
    });
  });
}
