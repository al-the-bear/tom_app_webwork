/// wonetesta19 — D13 §12.7 rule 2: a request draws on an encrypted document
/// when its focus is one, its context includes a section of one, or — for an
/// agent run — any open document is one.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _plainRoot = '00000000-0000-4000-8000-0000000019a1';
const _vaultRoot = '00000000-0000-4000-8000-0000000019b1';
const _vaultNote = '00000000-0000-4000-8000-0000000019b2';

WebworkDocument _doc(String root, [String? child]) =>
    WebworkDocument.of(rootId: root, sections: [
      WebworkSection(
        id: root,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: [
          if (child != null) WebworkChild(ref: WebworkRef(sectionId: child)),
        ],
      ),
      if (child != null)
        WebworkSection(
          id: child,
          headline: 'Note',
          type: WebworkSectionType.text,
          content: {'text': 'x'},
        ),
    ]);

WebworkAppState _app({bool vaultOpen = true}) {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [MemoryStorage(MemoryRemote())],
      codecs: const [WebworkBundleDocumentCodec()],
    ),
    keys: keys,
  );
  app.workspace.openDocument(WebworkOpenDocument(
      locator: 'mem:/notes.webwork', document: _doc(_plainRoot)));
  if (vaultOpen) {
    app.workspace.openDocument(WebworkOpenDocument(
        locator: '/data/vault.webwork.kdbx',
        document: _doc(_vaultRoot, _vaultNote)));
  }
  return app;
}

void main() {
  test('WONETESTA19-U1: the focus, the context and the tool scope [1012]', () {
    final app = _app();
    addTearDown(app.dispose);
    expect(
        webworkDrawsOnEncryptedDocument(app, locator: 'mem:/notes.webwork'),
        isFalse);
    expect(
        webworkDrawsOnEncryptedDocument(app,
            locator: '/data/vault.webwork.kdbx'),
        isTrue);
    expect(
        webworkDrawsOnEncryptedDocument(
          app,
          locator: 'mem:/notes.webwork',
          metadata: const WebworkAiContextMetadata(
            approxTokens: 10,
            truncated: false,
            includedSectionIds: [_plainRoot, _vaultNote],
            elidedSectionIds: [],
          ),
        ),
        isTrue);
    expect(
        webworkDrawsOnEncryptedDocument(app,
            locator: 'mem:/notes.webwork', toolScope: true),
        isTrue);

    final plain = _app(vaultOpen: false);
    addTearDown(plain.dispose);
    expect(
        webworkDrawsOnEncryptedDocument(plain,
            locator: 'mem:/notes.webwork', toolScope: true),
        isFalse);
  });

  test('WONETESTA19-U2: the flag travels into the trail on the run\'s prompt '
      '[1012]', () {
    const request = WebworkAiRequest(
      task: WebworkAiTask.summarize,
      prompt: 'p',
      drawsOnEncryptedDocument: true,
    );
    final prompt = WebworkAiUserPrompt.of(request);
    expect(prompt.drawsOnEncryptedDocument, isTrue);
    final back = WebworkAiTrailEvent.fromMap(prompt.toMap());
    expect((back as WebworkAiUserPrompt).drawsOnEncryptedDocument, isTrue);
    expect(const WebworkAiUserPrompt(instruction: 'i').toMap(),
        isNot(contains('drawsOnEncryptedDocument')));
  });
}
