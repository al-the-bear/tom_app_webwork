/// swd20 / woneprp5 — Document lifecycle (spec_app_shell §4) over the D3 §2
/// storage layer: format detection, create, save/open round-trips for every
/// serialization, plaintext password stripping (P7/W13), the KDBX key-required
/// flow (P8), and the compare-and-swap a save now commits under.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idPass = '00000000-0000-4000-8000-000000000009';

WebworkLifecycleController controller({Credentials? defaultKey}) {
  final provider = TomKdbxKeyProvider();
  if (defaultKey != null) provider.defaultKey = defaultKey;
  final keys = WebworkKeyController(
    provider: provider,
    store: TomInMemoryKeyStore(),
  );
  // The codecs a desktop root registers. The shell registers none of its own,
  // so a controller built without them serves plaintext bundles only.
  return WebworkLifecycleController(
    keys: keys,
    backends: const [TomLocalFileSystemStorage()],
    codecs: [
      const WebworkBundleDocumentCodec(),
      WebworkKdbxDocumentCodec(keys: provider),
    ],
  );
}

WebworkDocument docWithPassword() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: WebworkRef(sectionId: idPass))],
    ),
    WebworkSection(
    id: idPass, headline: 'Login', type: WebworkSectionType.password),
  ]);
  return d;
}

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('webwork-lifecycle'));
  tearDown(() => dir.deleteSync(recursive: true));

  String at(String name) => '${dir.path}/$name';

  group('WebworkDocumentFormat.fromLocator', () {
    test('detects kdbx / zip / folder by suffix', () {
      expect(WebworkDocumentFormat.fromLocator('a.webwork.kdbx'),
          WebworkDocumentFormat.kdbx);
      expect(WebworkDocumentFormat.fromLocator('a.webwork.zip'),
          WebworkDocumentFormat.zipBundle);
      expect(WebworkDocumentFormat.fromLocator('a.webwork'),
          WebworkDocumentFormat.folderBundle);
    });

    test('only kdbx is encrypted', () {
      expect(WebworkDocumentFormat.kdbx.isEncrypted, isTrue);
      expect(WebworkDocumentFormat.zipBundle.isEncrypted, isFalse);
      expect(WebworkDocumentFormat.folderBundle.isEncrypted, isFalse);
    });

    test('an unknown suffix is a FormatException', () {
      expect(() => WebworkDocumentFormat.fromLocator('a.txt'),
          throwsFormatException);
    });
  });

  group('newDocument', () {
    test('builds a single root container titled as requested', () {
      final doc = controller().newDocument(title: 'Notes', rootId: idRoot, categories: const []);
      expect(doc.rootId, idRoot);
      expect(doc.root.type, WebworkSectionType.container);
      expect(doc.root.headline, 'Notes');
    });

    test('writes nothing until it is created at a locator', () {
      controller().newDocument(title: 'Notes', rootId: idRoot, categories: const []);
      expect(dir.listSync(), isEmpty);
    });
  });

  group('round-trips', () {
    test('a folder bundle', () async {
      final c = controller();
      final doc = c.newDocument(title: 'Notes', rootId: idRoot, categories: const []);
      final open = await c.create(at('a.webwork'), doc);
      expect(open.head, isNotNull);

      final reopened = await c.open(at('a.webwork'));
      expect(reopened.document.root.headline, 'Notes');
    });

    test('a ZIP bundle', () async {
      final c = controller();
      final doc = c.newDocument(title: 'Notes', rootId: idRoot, categories: const []);
      await c.create(at('a.webwork.zip'), doc);

      final reopened = await c.open(at('a.webwork.zip'));
      expect(reopened.document.root.headline, 'Notes');
    });

    test('a KDBX container, keeping its password sections', () async {
      final c = controller(
        defaultKey: Credentials(ProtectedValue.fromString('k')),
      );
      final result = await c.store.save(WebworkOpenDocument(
        locator: at('a.webwork.kdbx'),
        document: docWithPassword(),
      ));
      expect(result.warnings, isEmpty);

      final reopened = await c.open(at('a.webwork.kdbx'));
      expect(reopened.document.sections.containsKey(idPass), isTrue);
    });
  });

  group('password stripping (P7/W13)', () {
    test('a plaintext save drops passwords and lists a warning', () async {
      final c = controller();
      final result = await c.store.save(WebworkOpenDocument(
        locator: at('a.webwork.zip'),
        document: docWithPassword(),
      ));
      expect(result.warnings, hasLength(1));

      final reopened = await c.open(at('a.webwork.zip'));
      expect(reopened.document.sections.containsKey(idPass), isFalse);
    });
  });

  group('KDBX key flow (P8)', () {
    test('saving without a configured key throws key-required', () {
      final c = controller(); // no default key
      expect(
        () => c.create(at('a.webwork.kdbx'), docWithPassword()),
        throwsA(isA<TomKeyRequiredException>()),
      );
    });

    test('opening with no key throws key-required', () async {
      final withKey = controller(
        defaultKey: Credentials(ProtectedValue.fromString('k')),
      );
      await withKey.create(at('a.webwork.kdbx'), docWithPassword());

      final withoutKey = controller(); // fresh provider, no key
      expect(
        () => withoutKey.open(at('a.webwork.kdbx')),
        throwsA(isA<TomKeyRequiredException>()),
      );
    });
  });

  group('codecs are the root\'s to register (wonecodeprpd7)', () {
    test('with no KDBX codec an encrypted locator is refused by name',
        () async {
      final keys = WebworkKeyController(
        provider: TomMemoryKeyRegistry(),
        store: TomInMemoryKeyStore(),
      );
      final bundleOnly = WebworkLifecycleController(
        keys: keys,
        backends: const [TomLocalFileSystemStorage()],
      );
      await expectLater(
        bundleOnly.create(at('vault.webwork.kdbx'), docWithPassword()),
        throwsA(isA<TomStorageException>().having(
          (e) => '$e',
          'message',
          contains('No document codec handles .webwork.kdbx containers'),
        )),
      );
      // And the plaintext forms are untouched by the absence.
      final created = await bundleOnly.create(
        at('notes.webwork'),
        bundleOnly.newDocument(
            title: 'Notes', rootId: idRoot, categories: const []),
      );
      expect(created.locator, endsWith('notes.webwork'));
    });
  });

  group('compare-and-swap', () {
    test('a second save from the same handle succeeds', () async {
      final c = controller();
      final open = await c.create(
        at('a.webwork'),
        c.newDocument(title: 'Notes', rootId: idRoot, categories: const []),
      );
      final first = open.head;

      open.document.updateHeadline(idRoot, 'Renamed');
      final result = await c.save(open);
      expect(result.attempts, 1);
      expect(result.conflicts, isEmpty);
      expect(open.head, isNot(first));

      expect((await c.open(at('a.webwork'))).document.root.headline, 'Renamed');
    });

    test('a stale handle converges rather than clobbering', () async {
      final c = controller();
      final locator = at('a.webwork');
      final mine = await c.create(
        locator,
        c.newDocument(title: 'Notes', rootId: idRoot, categories: const []),
      );

      // Somebody else saves the same document meanwhile.
      final theirs = await c.open(locator);
      theirs.document.attachSection(WebworkSection(
        id: '00000000-0000-4000-8000-00000000000b',
        headline: 'Theirs',
        type: WebworkSectionType.text,
      ));
      await c.save(theirs);

      // Our handle still points at the pre-race revision.
      mine.document.attachSection(WebworkSection(
        id: '00000000-0000-4000-8000-00000000000a',
        headline: 'Mine',
        type: WebworkSectionType.text,
      ));
      final result = await c.save(mine);

      expect(result.attempts, greaterThan(1));
      final converged = (await c.open(locator)).document.sections;
      expect(converged.keys, contains('00000000-0000-4000-8000-00000000000a'));
      expect(converged.keys, contains('00000000-0000-4000-8000-00000000000b'));
    });
  });
}
