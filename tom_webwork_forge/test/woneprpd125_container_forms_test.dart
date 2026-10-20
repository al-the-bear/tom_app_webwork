/// woneprpd125 — `ForgeWebworkEditor` claims the three D12 §2.1 container
/// forms, and nothing else.
///
/// The bytes are real: each form is written by Webwork's own lifecycle to a
/// temporary directory and read back, so what the probe is asked about is what
/// a Forge user would actually open. A `canHandleContent` that accepted
/// everything would pass a test that only offered it Webwork files, so each
/// case that must be refused is offered too.
///
/// **Deadline.** Saving a KDBX runs a key derivation, so this file states its
/// own harness bound.
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_forge_core/tom_forge_core.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = '00000000-0000-4000-8000-000000001251';

WebworkDocument _doc() => WebworkDocument.of(rootId: _idRoot, sections: [
  WebworkSection(
    id: _idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
  ),
]);

void main() {
  // The editor follows the keyboard focus from its constructor (D12 §3.1),
  // which needs a binding even outside a widget test.
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late ForgeWebworkEditor editor;
  late String bundle, zip, kdbx;

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('woneprpd125');
    final provider = TomKdbxKeyProvider();
    final keys = WebworkKeyController(
      provider: provider,
      store: TomInMemoryKeyStore(),
    );
    final lifecycle = WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(keys: provider),
      ],
    );
    bundle = '${dir.path}/doc.webwork';
    zip = '${dir.path}/doc.webwork.zip';
    kdbx = '${dir.path}/doc.webwork.kdbx';
    await keys.registerOverride(
      kdbx,
      const TomKeyMaterial(passphrase: 'correct horse'),
    );
    for (final locator in [bundle, zip, kdbx]) {
      await lifecycle.save(
        WebworkOpenDocument(locator: locator, document: _doc()),
      );
    }
    final app = WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: lifecycle,
      keys: keys,
    );
    app.workspace.openDocument(
      WebworkOpenDocument(locator: zip, document: _doc()),
    );
    editor = ForgeWebworkEditor(app: app, documentLocator: zip);
  });

  tearDownAll(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  /// Both phases, as Forge runs them: `canHandle`, then the bytes when asked.
  FileHandlingResult open(String path, [List<int>? bytes]) {
    final uri = Uri.file(path);
    final first = editor.canHandle(uri);
    if (first != FileHandlingResult.inspect) return first;
    return editor.canHandleContent(uri, bytes ?? File(path).readAsBytesSync());
  }

  group('WONEPRPD125 the three container forms', () {
    test('WONEPRPD125-F1: a directory bundle is claimed without reading bytes '
        '[0930]', () {
      expect(Directory(bundle).existsSync(), isTrue);
      expect(
        editor.canHandle(Uri.directory(bundle)),
        FileHandlingResult.accept,
      );
      expect(editor.canHandle(Uri.file(bundle)), FileHandlingResult.accept);
    });

    test('WONEPRPD125-F2: the zip and the KDBX forms are claimed by their '
        'bytes [0930]', () {
      expect(editor.canHandle(Uri.file(zip)), FileHandlingResult.inspect);
      expect(open(zip), FileHandlingResult.accept);
      expect(open(kdbx), FileHandlingResult.accept);
    });

    test('WONEPRPD125-F3: a plain KeePass database is declined [0930]', () {
      // KDBX bytes under a KeePass name: what TomPass opens, never Webwork.
      final keepass = '${dir.path}/passwords.kdbx';
      File(kdbx).copySync(keepass);
      expect(open(keepass), FileHandlingResult.reject);
    });

    test('WONEPRPD125-F4: a mis-named file of each single-file form is '
        'refused by its bytes [0930]', () {
      expect(
        open('${dir.path}/x.webwork.zip', File(kdbx).readAsBytesSync()),
        FileHandlingResult.reject,
      );
      expect(
        open('${dir.path}/x.webwork.kdbx', File(zip).readAsBytesSync()),
        FileHandlingResult.reject,
      );
    });

    test('WONEPRPD125-F5: a file of none of the forms is rejected unread '
        '[0930]', () {
      expect(
        editor.canHandle(Uri.file('${dir.path}/notes.md')),
        FileHandlingResult.reject,
      );
      expect(
        editor.canHandle(Uri.file('${dir.path}/data.zip')),
        FileHandlingResult.reject,
      );
      expect(
        open('${dir.path}/fake.webwork.zip', utf8.encode('not a zip')),
        FileHandlingResult.reject,
      );
    });
  });
}
