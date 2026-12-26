/// 06_woneb3 — the local copies of unsaved documents in the browser, executed
/// in Chrome.
///
/// The browser root keeps the copies in IndexedDB (D4 §4.3). What has to be
/// right *in the browser* is that a copy the autosave wrote survives the tab
/// going away: a second visit — a fresh medium over the same IndexedDB store,
/// a fresh lifecycle — opens the document with the unsaved changes, unsaved,
/// while storage still holds what was saved. Run for a plaintext and an
/// encrypted document; the encrypted copy holds none of the text.
@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_storage/web.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = '0b3b0000-0000-4000-8000-000000000001';
const _idNote = '0b3b0000-0000-4000-8000-000000000002';
const _secret = 'Capybara-unsaved-in-Chrome';

Credentials get _key => Credentials(ProtectedValue.fromString('woneb3-web'));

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

/// An IndexedDB store, emptied after the test.
TomBundleMedium _medium(String namespace) {
  final medium = tomOpenBrowserMedium(namespace);
  addTearDown(() async {
    for (final path in await medium.listFiles()) {
      await medium.delete(path);
    }
  });
  return medium;
}

/// One visit of the page: a lifecycle over [documents], keeping its copies
/// in the IndexedDB store [copiesNamespace] opened afresh.
WebworkLifecycleController _visit(
  TomStorage documents,
  String copiesNamespace,
) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(defaultKey: _key),
    store: TomInMemoryKeyStore(),
  );
  return WebworkLifecycleController(
    keys: keys,
    backends: const [],
    store: WebworkDocumentStore(
      backends: [documents],
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(keys: TomKdbxKeyProvider(defaultKey: _key)),
      ],
    ),
    localCopiesMedium: tomOpenBrowserMedium(copiesNamespace),
  );
}

void main() {
  for (final locator in const [
    'browser:notes/plan.webwork.zip',
    'browser:notes/plan.webwork.kdbx',
  ]) {
    test('WONEB3-W1: $locator — unsaved changes the autosave wrote survive '
        'the tab and come back unsaved', () async {
      final documents = TomMediumFileStorage(
        medium: _medium('webwork.test.woneb3.documents'),
        prefix: 'browser:',
      );
      const copiesNamespace = 'webwork.test.woneb3.copies';
      final copiesMedium = _medium(copiesNamespace);

      final first = _visit(documents, copiesNamespace);
      await first.store.create(locator, _document());
      final open = await first.open(locator);
      open.document.updateContent(_idNote, const {'text': _secret});
      final autosave = WebworkAutosave(
        copies: first.localCopies!,
        handleOf: (_) => open,
        interval: () => const Duration(seconds: 5),
      );
      autosave.changed(locator);
      await autosave.flush();
      autosave.dispose();

      if (locator.endsWith('.kdbx')) {
        final name = WebworkLocalCopies.nameOf(locator);
        final bytes = await copiesMedium.readBytes('$name.copy');
        expect(latin1.decode(bytes).contains(_secret), isFalse);
      }

      // The tab is closed without saving; the next visit opens afresh.
      final second = _visit(documents, copiesNamespace);
      final reopened = await second.open(locator);
      expect(reopened.document.sections[_idNote]!.content['text'], _secret);
      expect(reopened.document.dirty, isTrue);
      expect(
        (await second.store.open(locator))
            .document
            .sections[_idNote]!
            .content['text'],
        'saved draft',
        reason: 'nothing reached storage without Save',
      );

      // Save stores it and drops the copy.
      await second.save(reopened);
      expect(await second.localCopies!.has(locator), isFalse);
    });
  }
}
