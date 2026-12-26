/// 06_woneb4 — continue where you left off in the browser, executed in
/// Chrome.
///
/// The browser root keeps a session's device state in a device file beside
/// the settings container in IndexedDB (the area layout with every tab's
/// place), and the unsaved changes in the local copies' store. A second
/// visit — fresh media over the same IndexedDB stores, a fresh app — asks
/// whether to continue — here no shell is bound, so it continues, as the
/// VM tests' dialogs do on Continue — and brings back the document with its
/// unsaved changes, its tab and the place in it.
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_storage/web.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/portable.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _locator = 'browser:notes/plan.webwork.zip';
const _idRoot = '0b4b0000-0000-4000-8000-000000000001';
const _idNote = '0b4b0000-0000-4000-8000-000000000002';
const _documents = 'webwork.test.woneb4.documents';
const _deviceStore = 'webwork.test.woneb4.device';
const _copies = 'webwork.test.woneb4.copies';

WebworkDocument _document() => WebworkDocument.of(
  rootId: _idRoot,
  sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Plan',
      type: WebworkBodyKind.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: _idNote))],
    ),
    WebworkSection(
      id: _idNote,
      headline: 'Note',
      type: WebworkBodyKind.richtext,
      content: const {'text': 'saved draft'},
    ),
  ],
);

/// One visit of the page: everything opened afresh over the stores.
({WebworkAppState app, TomDeviceSettings device}) _visit() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [
        TomMediumFileStorage(
          medium: tomOpenBrowserMedium(_documents),
          prefix: 'browser:',
        ),
      ],
      localCopiesMedium: tomOpenBrowserMedium(_copies),
    ),
    keys: keys,
  );
  final device = TomDeviceSettings(
    locator: 'browser:${WebworkDeviceKeys.fileName}',
    storage: TomMediumFileStorage(
      medium: tomOpenBrowserMedium(_deviceStore),
      prefix: 'browser:',
    ),
  );
  return (app: app, device: device);
}

Future<void> _restore(WebworkAppState app, TomDeviceSettings device) async {
  await device.load();
  await restoreWebworkWorkspace(
    app,
    store: WebworkDeviceLayoutStore(
      device,
      save: (message) async {
        await device.save(message: message);
        return true;
      },
    ),
  );
}

void main() {
  tearDown(() async {
    for (final name in const [_documents, _deviceStore, _copies]) {
      final medium = tomOpenBrowserMedium(name);
      for (final path in await medium.listFiles()) {
        await medium.delete(path);
      }
    }
  });

  test('WONEB4-W1: a second visit brings back the document, its unsaved '
      'changes, its tab and the place in it', () async {
    // First visit.
    final first = _visit();
    await _restore(first.app, first.device);
    await first.app.lifecycle.store.create(_locator, _document());
    final open = await first.app.lifecycle.open(_locator);
    first.app.workspace.openDocument(open);
    final note = first.app.tabs.openSection(
      locator: _locator,
      sectionId: _idNote,
    );
    first.app.tabs
      ..setViewMode(note, WebworkViewMode.source)
      ..setPlace(note, scroll: 90, selection: 'b3');
    open.document.updateContent(_idNote, const {'text': 'unsaved in Chrome'});
    await webworkKeepUnsavedOnDevice(first.app);
    first.app.dispose();

    // Second visit: no shell is bound, so nobody is asked and it continues.
    final second = _visit();
    addTearDown(second.app.dispose);
    await _restore(second.app, second.device);

    final document = second.app.workspace.documents[_locator]!;
    expect(document.sections[_idNote]!.content['text'], 'unsaved in Chrome');
    expect(document.dirty, isTrue);
    final tab = second.app.tabs.sectionTabs.singleWhere(
      (t) => t.sectionId == _idNote,
    );
    expect(tab.viewMode, WebworkViewMode.source);
    expect(tab.scroll, 90);
    expect(tab.selection, 'b3');
  });
}
