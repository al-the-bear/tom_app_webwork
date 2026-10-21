/// woneqrc3 — password sections through the real document store and the
/// real registry (D10, wave-1 read-only scope).
///
/// Two container shapes the decision names: a `.webwork.kdbx` that mixes a
/// password section with other content, and one whose sections are **all**
/// passwords (under the one container root the format requires — a password
/// entry carries no fragment, so it carries no `children`). Both are written
/// to disk by the KDBX codec, opened through this root's lifecycle with the
/// P8 key the user supplied, and drawn by the body `tom_webwork_views`
/// registered. And the third shape: a plain KeePass database, which is not a
/// Webwork document and is refused by name (D1 §6.1, D10 §9).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_passwords/tom_webwork_passwords.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = 'c3a00000-0000-4000-8000-000000000001';
const _idNote = 'c3a00000-0000-4000-8000-000000000002';
const _idBank = 'c3a00000-0000-4000-8000-000000000003';
const _idMail = 'c3a00000-0000-4000-8000-000000000004';
const _secretBank = 'hunter2-bank-c3a';
const _secretMail = 'hunter2-mail-c3a';
const _passphrase = 'c3a-key';

final _t0 = DateTime.utc(2026, 10, 6, 9);
final _creds = Credentials(ProtectedValue.fromString(_passphrase));

WebworkSection _password(String id, String headline, String secret) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.password,
      created: _t0,
      modified: _t0,
      content: {
        'username': 'ada@$headline',
        'password': TomProtectedValue.of(secret),
        'url': 'https://$headline.example',
      },
    );

/// A password section beside a text section.
WebworkDocument _mixed() => WebworkDocument.of(
  rootId: _idRoot,
  sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      created: _t0,
      modified: _t0,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: _idNote)),
        WebworkChild(ref: WebworkRef(sectionId: _idBank)),
      ],
    ),
    WebworkSection(
      id: _idNote,
      headline: 'Introduction',
      type: WebworkSectionType.text,
      created: _t0,
      modified: _t0,
      content: const {'text': 'plain content beside a password'},
    ),
    _password(_idBank, 'bank', _secretBank),
  ],
);

/// Every section a password, under the container root.
WebworkDocument _vault() => WebworkDocument.of(
  rootId: _idRoot,
  sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Vault',
      type: WebworkSectionType.container,
      created: _t0,
      modified: _t0,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: _idBank)),
        WebworkChild(ref: WebworkRef(sectionId: _idMail)),
      ],
    ),
    _password(_idBank, 'bank', _secretBank),
    _password(_idMail, 'mail', _secretMail),
  ],
);

Future<void> _seed(String locator, WebworkDocument document) async {
  final store = WebworkDocumentStore(
    backends: const [TomLocalFileSystemStorage()],
    codecs: [
      WebworkKdbxDocumentCodec(keys: TomKdbxKeyProvider(defaultKey: _creds)),
    ],
  );
  await store.save(
    WebworkOpenDocument(locator: locator, document: document),
    now: _t0,
  );
}

Future<WebworkAppState> _boot(WidgetTester tester, Directory dir) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    WebworkApp(
      auditLog: AgentMemoryAuditLog(),
      aiTransports: (_) => const [],
      secrets: TomInMemorySecretStore(),
      dataDirectory: dir.path,
    ),
  );
  await tester.pumpAndSettle();
  return WebworkAppState.of(tester.element(find.byType(WebworkShell)));
}

/// Registers the P8 key the user supplied for [locator] — for the session
/// only: remembering it writes the settings container, which is the key
/// prompt's business and not this test's — then opens the document through
/// the root's lifecycle and puts it in the workspace.
Future<WebworkOpenDocument> _open(
  WidgetTester tester,
  WebworkAppState app,
  String locator,
) async {
  await app.keys.registerOverride(
    locator,
    const TomKeyMaterial(passphrase: _passphrase),
    remember: false,
  );
  final opened = (await tester.runAsync(() => app.lifecycle.open(locator)))!;
  app.workspace.openDocument(opened);
  await tester.pump();
  return opened;
}

String _allText(WidgetTester tester) => [
  for (final w in tester.widgetList<Text>(find.byType(Text)))
    w.data ?? w.textSpan?.toPlainText() ?? '',
  for (final w in tester.widgetList<SelectableText>(
    find.byType(SelectableText),
  ))
    w.data ?? w.textSpan?.toPlainText() ?? '',
].join('\n');

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('webwork-woneqrc3-'));
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets('WONEQRC3-A1: a password section beside other content in one '
      '.webwork.kdbx opens through the store and shows its entry, masked, '
      'through the registered body [1006]', (tester) async {
    final locator = '${dir.path}/handbook.webwork.kdbx';
    await tester.runAsync(() => _seed(locator, _mixed()));
    final app = await _boot(tester, dir);
    final opened = await _open(tester, app, locator);

    // What the store handed the model: the secret is protected on arrival.
    final bank = opened.document.sections[_idBank]!;
    expect(bank.content['password'], isA<TomProtectedValue>());
    expect(bank.content['password'], TomProtectedValue.of(_secretBank));
    expect(
      opened.document.sections[_idNote]!.content['text'],
      'plain content beside a password',
    );

    app.workspace.openSection(locator: locator, sectionId: _idBank);
    await tester.pumpAndSettle();
    expect(find.byType(WebworkPasswordSectionBody), findsOneWidget);
    expect(find.byType(WebworkFallbackSectionBody), findsNothing);
    expect(find.text('ada@bank'), findsOneWidget);
    expect(find.text('https://bank.example'), findsOneWidget);
    expect(find.text(TomProtectedValue.mask), findsOneWidget);
    expect(_allText(tester), isNot(contains(_secretBank)));

    // The reveal proves the body is over the store's value, not a stub.
    await tester.tap(find.byKey(const Key('webwork-password-reveal')));
    await tester.pump();
    expect(find.text(_secretBank), findsOneWidget);

    // And the text section beside it is an ordinary tab.
    app.workspace.openSection(locator: locator, sectionId: _idNote);
    await tester.pumpAndSettle();
    expect(find.byType(WebworkPasswordSectionBody), findsNothing);
    expect(
      _allText(tester),
      isNot(contains(_secretBank)),
      reason: 'leaving the tab masks: the body was disposed',
    );
  });

  testWidgets('WONEQRC3-A2: a .webwork.kdbx whose sections are all passwords '
      'opens and shows each entry [1006]', (tester) async {
    final locator = '${dir.path}/vault.webwork.kdbx';
    await tester.runAsync(() => _seed(locator, _vault()));
    final app = await _boot(tester, dir);
    final opened = await _open(tester, app, locator);

    expect(
      opened.document.sections.values
          .where((s) => s.id != _idRoot)
          .map((s) => s.type)
          .toSet(),
      {WebworkSectionType.password},
    );
    expect(
      opened.document.sections[_idRoot]!.children.map((c) => c.ref.sectionId),
      [_idBank, _idMail],
    );

    for (final (id, user, secret) in [
      (_idBank, 'ada@bank', _secretBank),
      (_idMail, 'ada@mail', _secretMail),
    ]) {
      app.workspace.openSection(locator: locator, sectionId: id);
      await tester.pumpAndSettle();
      expect(find.byKey(Key('webwork-password-body-$id')), findsOneWidget);
      expect(find.text(user), findsOneWidget);
      expect(_allText(tester), isNot(contains(secret)));
      expect(_allText(tester), isNot(contains(_secretBank)));
      expect(_allText(tester), isNot(contains(_secretMail)));
    }
  });

  testWidgets('WONEQRC3-A3: a plain KeePass database is not a Webwork '
      'document and is refused as foreign, not opened empty [1006]', (
    tester,
  ) async {
    final locator = '${dir.path}/plain.webwork.kdbx';
    await tester.runAsync(() async {
      final store = WebworkKdbxStore();
      final file = store.format.create(_creds, 'plain');
      final entry = KdbxEntry.create(file, file.body.rootGroup)
        ..setString(KdbxKeyCommon.TITLE, PlainValue('Bank'))
        ..setString(KdbxKeyCommon.USER_NAME, PlainValue('ada'))
        ..setString(
          KdbxKeyCommon.PASSWORD,
          ProtectedValue.fromString(_secretBank),
        );
      file.body.rootGroup.addEntry(entry);
      File(locator).writeAsBytesSync(await store.saveBytes(file));
    });
    final app = await _boot(tester, dir);
    await app.keys.registerOverride(
      locator,
      const TomKeyMaterial(passphrase: _passphrase),
      remember: false,
    );

    final error = await tester.runAsync<Object?>(() async {
      try {
        await app.lifecycle.open(locator);
        return null;
      } catch (e) {
        return e;
      }
    });
    expect(error, isA<WebworkForeignContainerException>());
    expect('$error', isNot(contains(_secretBank)));
    expect(app.workspace.openDocuments, isEmpty);
  });
}
