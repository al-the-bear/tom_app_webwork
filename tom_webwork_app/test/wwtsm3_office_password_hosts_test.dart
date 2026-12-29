/// webwork wwtsm3 — the desktop root's office password hosts, in order:
/// Webwork's KDBX documents first, the Tom Secrets Manager last.
///
/// - WWTSM3-1: the LibreOfficeKit module asks [WebworkOfficePasswordHost],
///   then [TomSecretsOfficePasswords];
/// - WWTSM3-2: a KDBX document's file section is kept by Webwork's host: its
///   remembered password is given without running the secrets helper, its
///   place is the document, offered in the prompt;
/// - WWTSM3-3: a Workspace root's file is the secrets host's: the helper is
///   asked, the place is the manager, offered after the open, and *Never
///   for this file* lands in the kit's state store.
@Timeout(Duration(seconds: 120))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/testing.dart';
import 'package:tom_file_system/tom_file_system.dart' show TomMemoryFileSystem;
import 'package:tom_forge_kit/tom_forge_kit.dart' show ForgeMemoryStateStore;
import 'package:tom_forge_office_lok/tom_forge_office_lok.dart'
    show ForgeOfficeLokModule, ForgeOfficePasswordHosts;
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_office_secrets/tom_office_secrets.dart'
    show TomSecretsOfficePasswords;
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart'
    show WebworkOfficePasswordHost;
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _root = '17000000-0000-4000-9000-0000000a3300';
const _budget = '17000000-0000-4000-9000-0000000a3301';

WebworkAppState _app() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [TomMemoryStorage(TomMemoryRemote())],
    ),
    keys: keys,
  );
  app.kitApi = webworkKitApi(app, stateStore: ForgeMemoryStateStore());
  return app;
}

/// A KDBX document holding the protected file section `budget.ods`.
void _openKdbx(WebworkAppState app, String locator) {
  final document = WebworkDocument(rootId: _root)
    ..attachSection(
      WebworkSection(
        id: _root,
        headline: 'Plans',
        type: WebworkBodyKind.container,
      ),
    );
  webworkAddFileSection(
    document,
    id: _budget,
    fileName: 'budget.ods',
    bytes: Uint8List.fromList([0x50, 0x4b, 3, 4]),
    parentId: _root,
  );
  document.markClean();
  app.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: document),
  );
}

/// A stand-in `tsm` with an `office-credential-tsm` beside it that answers
/// nothing and writes each action it was run with to [calls].
({String tsm, Map<String, String> environment}) _helper(
  Directory folder,
  File calls,
) {
  final tsm = '${folder.path}/tsm';
  File(tsm).writeAsStringSync('');
  final helper = File('${folder.path}/office-credential-tsm')
    ..writeAsStringSync(
      '#!/bin/sh\necho "\$1" >> "\$WWTSM3_CALLS"\ncat > /dev/null\n',
    );
  Process.runSync('chmod', ['755', helper.path]);
  return (
    tsm: tsm,
    environment: {...Platform.environment, 'WWTSM3_CALLS': calls.path},
  );
}

void main() {
  late Directory folder;
  late File calls;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('wwtsm3');
    calls = File('${folder.path}/calls.txt');
  });
  tearDown(() => folder.deleteSync(recursive: true));

  List<String> called() => calls.existsSync()
      ? const LineSplitter().convert(calls.readAsStringSync())
      : [];

  test('WWTSM3-1: the office module asks Webwork\'s host, then the secrets '
      'manager [1229]', () {
    final app = _app();
    addTearDown(app.dispose);
    final office = webworkDesktopKitModules(app).first as ForgeOfficeLokModule;
    final hosts = (office.passwords! as ForgeOfficePasswordHosts).hosts;
    expect(hosts, hasLength(2));
    expect(hosts[0], isA<WebworkOfficePasswordHost>());
    expect((hosts[0] as WebworkOfficePasswordHost).app(), same(app));
    expect(hosts[1], isA<TomSecretsOfficePasswords>());
    expect(
      (hosts[1] as TomSecretsOfficePasswords).neverStore,
      isA<WebworkKitOfficeNeverStore>(),
    );
  });

  test('WWTSM3-2: a KDBX document\'s file is kept by Webwork\'s host; the '
      'secrets helper is not run for its remembered password [1229]', () async {
    final app = _app();
    addTearDown(app.dispose);
    const locator = 'mem:/w/plans.webwork.kdbx';
    _openKdbx(app, locator);
    final uri = app.sectionFiles.uriOfSection(locator, _budget).toString();
    final helper = _helper(folder, calls);
    final hosts = webworkDesktopOfficePasswords(
      app,
      tsmExecutable: helper.tsm,
      environment: helper.environment,
    );

    final place = hosts.placeOf(uri)!;
    expect(place.container, 'plans.webwork.kdbx');
    expect(hosts.offersAfterOpen, isFalse, reason: 'offered in the prompt');
    await hosts.remember(uri, password: 'secret', toModify: false);
    expect(await hosts.passwordFor(uri, toModify: false), 'secret');
    expect(called(), isEmpty, reason: 'the first host had it');
  });

  test(
    'WWTSM3-3: a Workspace root\'s file is the secrets manager\'s: asked, '
    'offered after the open, Never kept in the kit\'s state store [1229]',
    () async {
      final app = _app();
      addTearDown(app.dispose);
      final root = TomMemoryFileSystem(root: Uri.parse('memory:/root/'));
      final file = root.uriOf('report.docx');
      await root.write(file, Uint8List.fromList(utf8.encode('protected docx')));
      app.mountFiles(root);
      final helper = _helper(folder, calls);
      final hosts = webworkDesktopOfficePasswords(
        app,
        tsmExecutable: helper.tsm,
        environment: helper.environment,
      );
      final document = file.toString();

      expect(await hosts.passwordFor(document, toModify: false), isNull);
      expect(called(), ['get']);
      final place = hosts.placeOf(document)!;
      expect(place.container, 'Tom Secrets Manager');
      expect(place.headline, 'report.docx');
      expect(hosts.offersAfterOpen, isTrue);

      await hosts.remember(document, password: 'typed', toModify: false);
      expect(called(), ['get', 'store']);
      await hosts.neverFor(document);
      expect(hosts.placeOf(document), isNull);
      final never = await app.kitApi.stateStore.read(
        WebworkKitOfficeNeverStore.key,
      );
      expect(never, [matches(RegExp(r'^tom-file:sha256:[0-9a-f]{64}$'))]);
      // A second host on the same kit (the next start) offers nothing for it.
      final again = webworkDesktopOfficePasswords(
        app,
        tsmExecutable: helper.tsm,
        environment: helper.environment,
      );
      await again.passwordFor(document, toModify: false);
      expect(again.placeOf(document), isNull);
    },
  );
}
