/// 07_woneb17 — the desktop root's office password host (WF-5 / FQ-2 (a)):
/// Webwork's office password store as the LibreOfficeKit editor's
/// `TomOfficePasswords` and `TomOfficePasswordKeeper`.
///
/// - P1: a KDBX document's file section: the place the prompt names, a
///   remembered password handed to the editor, a typed one remembered;
/// - P2: a YAML bundle's: no place (nothing is offered), no password, and
///   nothing remembered.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/testing.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart'
    show WebworkOfficePasswordHost;
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _root = '17000000-0000-4000-9000-0000000a1700';
const _budget = '17000000-0000-4000-9000-0000000a1701';

WebworkAppState _app() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [TomMemoryStorage(TomMemoryRemote())],
    ),
    keys: keys,
  );
}

WebworkDocument _open(WebworkAppState app, String locator) {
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
  return document;
}

void main() {
  test('P1: a KDBX document\'s file section is named, opens with its '
      'remembered password and remembers a typed one [1228]', () async {
    final app = _app();
    addTearDown(app.dispose);
    const locator = 'mem:/w/plans.webwork.kdbx';
    final document = _open(app, locator);
    final host = WebworkOfficePasswordHost(() => app);
    final uri = app.sectionFiles.uriOfSection(locator, _budget).toString();

    final place = host.placeOf(uri)!;
    expect(place.headline, 'budget.ods');
    expect(place.container, 'plans.webwork.kdbx');
    expect(
      host.offersAfterOpen,
      isFalse,
      reason: 'the prompt offers to remember it in the document (wwtsm1)',
    );
    expect(await host.passwordFor(uri, toModify: false), isNull);

    await host.remember(uri, password: 'secret', toModify: false);
    expect(
      document.officePasswords[_budget]!.open,
      TomProtectedValue.of('secret'),
    );
    expect(await host.passwordFor(uri, toModify: false), 'secret');
    host.passwordFitted(uri, toModify: false, fitted: false);
    expect(
      await host.passwordFor(uri, toModify: false),
      'secret',
      reason: 'a password that did not fit stays until a new one replaces it',
    );
    await host.saved(uri);
    expect(
      await host.passwordFor(uri, toModify: false),
      'secret',
      reason: 'a save keeps the section\'s password',
    );
  });

  test('P2: a YAML bundle\'s file section gets nothing [1228]', () async {
    final app = _app();
    addTearDown(app.dispose);
    const locator = 'mem:/w/plans.webwork';
    final document = _open(app, locator);
    final host = WebworkOfficePasswordHost(() => app);
    final uri = app.sectionFiles.uriOfSection(locator, _budget).toString();
    expect(host.placeOf(uri), isNull);
    await host.remember(uri, password: 'secret', toModify: false);
    expect(document.officePasswords.isEmpty, isTrue);
    expect(await host.passwordFor(uri, toModify: false), isNull);
  });
}
