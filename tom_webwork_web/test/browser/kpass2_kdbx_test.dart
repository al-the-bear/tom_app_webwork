/// kpass2 — KDBX in the browser root, executed in Chrome.
///
/// The browser root registers the KDBX codec, keeps its settings container in
/// IndexedDB and opens encrypted collaboration sidecars. What has to be right
/// *in the browser* is that `tom_kdbx_store` over `tom_kpasslib` — key
/// derivation, the cipher, the 64-bit header fields the old library could not
/// represent under dart2js — reads and writes a container, over the storage
/// the root actually has. So: a `.webwork.kdbx` document is created, opened,
/// edited and saved again over real IndexedDB (through `TomMediumFileStorage`,
/// a single-file container being exactly what it keeps), its password section
/// read back; a wrong key is refused; and the settings container is created
/// under a passphrase and opened by it in a second binding over the same
/// IndexedDB store, as a second visit would.
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_storage/web.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_desktop/portable.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _locator = 'browser:notes/plan.webwork.kdbx';
const _idRoot = 'a2000000-0000-4000-8000-000000000001';
const _idNote = 'a2000000-0000-4000-8000-000000000002';
const _idLogin = 'a2000000-0000-4000-8000-000000000003';

Credentials _key(String text) => Credentials(ProtectedValue.fromString(text));

WebworkDocument _document() => WebworkDocument.of(
      rootId: _idRoot,
      sections: [
        WebworkSection(
          id: _idRoot,
          headline: 'Plan',
          type: WebworkSectionType.container,
          children: const [
            WebworkChild(ref: WebworkRef(sectionId: _idNote)),
            WebworkChild(ref: WebworkRef(sectionId: _idLogin)),
          ],
        ),
        WebworkSection(
          id: _idNote,
          headline: 'Note',
          type: WebworkSectionType.text,
          content: const {'text': 'first draft'},
        ),
        WebworkSection(
          id: _idLogin,
          headline: 'Bank',
          type: WebworkSectionType.password,
          content: {
            'username': 'ada',
            'password': TomProtectedValue.of('kpass2-browser-secret'),
            'url': 'https://bank.example',
          },
        ),
      ],
    );

/// A fresh IndexedDB store per test, emptied afterwards.
TomBundleMedium _medium(String namespace) {
  final medium = tomOpenBrowserMedium(namespace);
  addTearDown(() async {
    for (final path in await medium.listFiles()) {
      await medium.delete(path);
    }
  });
  return medium;
}

WebworkDocumentStore _store(TomStorage storage, TomKdbxKeyProvider keys) =>
    WebworkDocumentStore(
      backends: [storage],
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(keys: keys),
      ],
    );

void main() {
  test(
    'KPASS2-B1: a .webwork.kdbx is created, opened, edited and saved over '
    'IndexedDB, and its password section reads back [1113]',
    () async {
      final medium = _medium('webwork.test.kpass2.document');
      final storage = TomMediumFileStorage(medium: medium, prefix: 'browser:');
      final keys = TomKdbxKeyProvider(defaultKey: _key('document key'));
      final store = _store(storage, keys);

      await store.create(_locator, _document());
      expect(await medium.exists('notes/plan.webwork.kdbx'), isTrue);

      final open = await store.open(_locator);
      expect(open.document.sections[_idNote]!.content['text'], 'first draft');
      open.document.updateContent(_idNote, const {'text': 'edited in Chrome'});
      await store.save(open);

      final again = await _store(
        storage,
        TomKdbxKeyProvider(defaultKey: _key('document key')),
      ).open(_locator);
      expect(
        again.document.sections[_idNote]!.content['text'],
        'edited in Chrome',
      );
      final login = WebworkPasswordFields.of(again.document.sections[_idLogin]!);
      expect(login.username, 'ada');
      expect(login.revealPassword(), 'kpass2-browser-secret');
    },
  );

  test('KPASS2-B2: a wrong key is refused as a key requirement [1113]',
      () async {
    final medium = _medium('webwork.test.kpass2.wrongkey');
    final storage = TomMediumFileStorage(medium: medium, prefix: 'browser:');
    await _store(storage, TomKdbxKeyProvider(defaultKey: _key('right')))
        .create(_locator, _document());
    await expectLater(
      _store(storage, TomKdbxKeyProvider(defaultKey: _key('wrong')))
          .open(_locator),
      throwsA(isA<TomKeyRequiredException>()),
    );
  });

  test(
    'KPASS2-B3: the settings container is created in IndexedDB under a '
    'passphrase and opened by it on a second visit; another passphrase is '
    'refused [1113]',
    () async {
      final medium = _medium('webwork.test.kpass2.settings');
      WebworkAppSettings visit() => WebworkAppSettings(
            TomKdbxSettingsContainer(
              locator: 'browser:$webworkSettingsFileName',
              storage: TomMediumFileStorage(medium: medium, prefix: 'browser:'),
              keys: TomKdbxKeyProvider(),
              namespace: webworkSettingsNamespace,
            ),
          );

      final first = visit();
      expect(await first.containerExists(), isFalse);
      expect(await first.unlockWithPassphrase('settings passphrase'), isTrue);
      expect(await medium.exists(webworkSettingsFileName), isTrue);
      expect(
        await first.persistToken(
          const TomToken(host: 'github.com', secret: 'ghp_browser'),
        ),
        isTrue,
      );

      final wrong = visit();
      expect(await wrong.unlockWithPassphrase('not it'), isFalse);
      expect(
        wrong.storageState,
        WebworkSettingsStorageState.passphraseRequired,
      );

      final second = visit();
      expect(await second.unlockWithPassphrase('settings passphrase'), isTrue);
      expect((await second.tokenFor('github.com'))?.secret, 'ghp_browser');
    },
  );
}
