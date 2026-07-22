/// swd20 — Document lifecycle (spec_app_shell §4): format detection, create,
/// byte-backed save/open round-trips for ZIP and KDBX, plaintext password
/// stripping (P7/W13), and the KDBX key-required flow (P8).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idPass = '00000000-0000-4000-8000-000000000009';

WebworkLifecycleController controller({Credentials? defaultKey}) {
  final provider = WebworkKeyProvider();
  if (defaultKey != null) provider.defaultKey = defaultKey;
  final keys = WebworkKeyController(
    provider: provider,
    store: InMemoryWebworkKeyStore(),
  );
  return WebworkLifecycleController(keys: keys);
}

WebworkDocument docWithPassword() {
  final d = WebworkDocument(rootId: idRoot);
  d.add(WebworkSection(
    id: idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
    children: [WebworkChild(ref: WebworkRef(sectionId: idPass))],
  ));
  d.add(WebworkSection(
      id: idPass, headline: 'Login', type: WebworkSectionType.password));
  return d;
}

void main() {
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

  group('createDocument', () {
    test('builds a single root container titled as requested', () {
      final doc = controller().createDocument(title: 'Notes', rootId: idRoot);
      expect(doc.rootId, idRoot);
      expect(doc.root.type, WebworkSectionType.container);
      expect(doc.root.headline, 'Notes');
    });
  });

  group('ZIP save/open', () {
    test('round-trips a document through a ZIP bundle', () async {
      final c = controller();
      final doc = c.createDocument(title: 'Notes', rootId: idRoot);
      final outcome = await c.saveBytes(doc, 'a.webwork.zip');
      expect(outcome.bytes, isNotNull);
      final reopened = await c.openBytes('a.webwork.zip', outcome.bytes!);
      expect(reopened.root.headline, 'Notes');
    });

    test('a plaintext ZIP save strips passwords and lists a warning', () async {
      final c = controller();
      final outcome = await c.saveBytes(docWithPassword(), 'a.webwork.zip');
      expect(outcome.warnings, hasLength(1));
      final reopened = await c.openBytes('a.webwork.zip', outcome.bytes!);
      expect(reopened.sections.containsKey(idPass), isFalse);
    });
  });

  group('KDBX key flow', () {
    test('saving KDBX without a configured key throws key-required', () async {
      final c = controller(); // no default key
      expect(
        () => c.saveBytes(docWithPassword(), 'a.webwork.kdbx'),
        throwsA(isA<WebworkKeyRequiredException>()),
      );
    });

    test('with a default key, KDBX round-trips and keeps passwords', () async {
      final creds = Credentials(ProtectedValue.fromString('k'));
      final c = controller(defaultKey: creds);
      final outcome = await c.saveBytes(docWithPassword(), 'a.webwork.kdbx');
      expect(outcome.warnings, isEmpty);
      final reopened = await c.openBytes('a.webwork.kdbx', outcome.bytes!);
      expect(reopened.sections.containsKey(idPass), isTrue);
    });

    test('opening a KDBX with no key throws key-required', () async {
      final creds = Credentials(ProtectedValue.fromString('k'));
      final withKey = controller(defaultKey: creds);
      final outcome =
          await withKey.saveBytes(docWithPassword(), 'a.webwork.kdbx');

      final withoutKey = controller(); // fresh provider, no key
      expect(
        () => withoutKey.openBytes('a.webwork.kdbx', outcome.bytes!),
        throwsA(isA<WebworkKeyRequiredException>()),
      );
    });
  });
}
