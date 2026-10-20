/// woneqr49 item 1 — D10 §3.4: a password section is a reference target.
///
/// A plaintext document MAY hold a `$ref` to a password section of a KDBX
/// document; the target's content stays where it is. The section picker
/// offers it, D5's insert-reference writes it, and the host's frame draws it
/// as the D10 projection — the headline alone, never a field. A KDBX host
/// referencing a password section is the other direction, and draws the same
/// projection. A reference across storage backends stays refused (D3 §2.2).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idNotes = 'a4900000-0000-4000-8000-0000000000a1';
const idChapter = 'a4900000-0000-4000-8000-0000000000a2';
const idVault = 'a4900000-0000-4000-8000-0000000000b1';
const idLogin = 'a4900000-0000-4000-8000-0000000000b2';
const idSecrets = 'a4900000-0000-4000-8000-0000000000b3';
const idOther = 'a4900000-0000-4000-8000-0000000000c1';
const idOtherLogin = 'a4900000-0000-4000-8000-0000000000c2';
const idRemote = 'a4900000-0000-4000-8000-0000000000d1';
const idRemoteLogin = 'a4900000-0000-4000-8000-0000000000d2';

const notesAt = 'mem:/docs/notes.webwork';
const vaultAt = 'mem:/docs/vault.webwork.kdbx';
const otherAt = 'mem:/docs/other.webwork.kdbx';
const remoteAt = 'github:acme/vaults/remote.webwork.kdbx';

const secretUser = 'alice@example.org';
const secretPassword = 'hunter2-correct-horse';
const secretUrl = 'https://bank.example.org/login';
const secretNotes = 'PIN is 4711';

WebworkSection text(String id, String headline,
        {List<WebworkChild> children = const []}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      children: children,
      content: {'format': webworkDocFormat, 'blocks': const []},
    );

WebworkSection container(String id, String headline, List<String> children) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.container,
      children: [
        for (final c in children) WebworkChild(ref: WebworkRef.section(c)),
      ],
    );

WebworkSection login(String id, String headline) => WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.password,
      content: {
        'username': secretUser,
        'password': TomProtectedValue.of(secretPassword),
        'url': secretUrl,
        'notes': secretNotes,
      },
    );

WebworkDocument document(String rootId, List<WebworkSection> sections) {
  final d = WebworkDocument(rootId: rootId);
  for (final s in sections) {
    d.attachSection(s);
  }
  return d;
}

/// The plaintext document: a root and one text chapter.
WebworkDocument notesDocument() => document(idNotes, [
      container(idNotes, 'Notes', [idChapter]),
      text(idChapter, 'Chapter'),
    ]);

/// The KDBX document: a login and a text section that may reference it.
WebworkDocument vaultDocument() => document(idVault, [
      container(idVault, 'Vault', [idLogin, idSecrets]),
      login(idLogin, 'Bank login'),
      text(idSecrets, 'Secrets overview'),
    ]);

WebworkDocument otherVaultDocument() => document(idOther, [
      container(idOther, 'Other vault', [idOtherLogin]),
      login(idOtherLogin, 'Mail login'),
    ]);

WebworkDocument remoteVaultDocument() => document(idRemote, [
      container(idRemote, 'Remote vault', [idRemoteLogin]),
      login(idRemoteLogin, 'Remote login'),
    ]);

WebworkContentViewRegistry registry() => WebworkContentViewRegistry()
  ..register(
    WebworkSectionType.text,
    (context, data) => const SizedBox.shrink(),
  )
  // Were a password body registered and drawn, the secrets would show: the
  // projection must not depend on what the registry holds.
  ..register(
    WebworkSectionType.password,
    (context, data) => Text(
        '${data.section.content['username']} '
        '${WebworkPasswordFields.of(data.section).revealPassword()}'),
  );

WebworkAppState shell() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
    registry: registry(),
    prefetchReferences: false,
  );
  addTearDown(state.dispose);
  return state;
}

typedef Opened = ({
  WebworkAppState state,
  WebworkDocument notes,
  WebworkDocument vault,
});

Opened openAll() {
  final state = shell();
  final notes = notesDocument();
  final vault = vaultDocument();
  state.workspace
    ..openDocument(WebworkOpenDocument(locator: notesAt, document: notes))
    ..openDocument(WebworkOpenDocument(locator: vaultAt, document: vault))
    ..openDocument(WebworkOpenDocument(
        locator: otherAt, document: otherVaultDocument()))
    ..openDocument(WebworkOpenDocument(
        locator: remoteAt, document: remoteVaultDocument()));
  return (state: state, notes: notes, vault: vault);
}

Future<WebworkPickedReference? Function()> pickerHarness(
  WidgetTester tester,
  WebworkAppState state, {
  required String fromLocator,
  required WebworkSection host,
}) async {
  WebworkPickedReference? picked;
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: state,
      child: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await showWebworkSectionPicker(
              context,
              app: state,
              fromLocator: fromLocator,
              host: host,
            ),
            child: const Text('pick'),
          ),
        ),
      ),
    ),
  ));
  return () => picked;
}

Future<void> showTile(WidgetTester tester, String id) =>
    tester.scrollUntilVisible(
      find.byKey(Key('webwork-pick-$id')),
      80,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );

/// The host's embeds as its body draws them: each embedded child slot through
/// [WebworkEmbedView], in the host document's scope — what a text body does
/// for the `webwork-embed` block insert-reference wrote.
Widget frame(WebworkAppState state, WebworkDocument doc, String sectionId) {
  final host = doc.sections[sectionId]!;
  return MaterialApp(
    home: WebworkAppScope(
      state: state,
      child: Scaffold(
        body: SingleChildScrollView(
          child: Column(
            children: [
              for (final child in host.children)
                if (child.embedded)
                  WebworkEmbedView(
                    refString: child.ref.encode(),
                    scope: state.renderScopeFor(doc),
                    depth: 2,
                    ancestors: {host.id},
                  ),
            ],
          ),
        ),
      ),
    ),
  );
}

void expectNoSecret() {
  for (final secret in [secretUser, secretPassword, secretUrl, secretNotes]) {
    expect(find.textContaining(secret), findsNothing, reason: secret);
  }
}

void main() {
  group('WONEQR49-1 — D10 §3.4 password reference targets', () {
    testWidgets(
        'WONEQR49-1a: a plaintext document is offered a KDBX password section '
        'and picks it as a relative reference', (tester) async {
      final (:state, :notes, vault: _) = openAll();
      final result = await pickerHarness(tester, state,
          fromLocator: notesAt, host: notes.sections[idChapter]!);
      await tester.tap(find.text('pick'));
      await tester.pumpAndSettle();

      await showTile(tester, idLogin);
      final tile =
          tester.widget<ListTile>(find.byKey(const Key('webwork-pick-$idLogin')));
      expect(tile.enabled, isTrue);
      expect(find.text('Bank login'), findsOneWidget);
      expectNoSecret();

      await tester.tap(find.byKey(const Key('webwork-pick-$idLogin')));
      await tester.pumpAndSettle();
      final picked = result();
      expect(picked, isNotNull);
      expect(picked!.ref.documentLocator, 'vault.webwork.kdbx');
      expect(picked.ref.sectionId, idLogin);
    });

    testWidgets(
        'WONEQR49-1b: the plaintext host takes the reference and draws the '
        'password section as its projection — the headline, no field',
        (tester) async {
      final (:state, :notes, :vault) = openAll();
      final chapter = notes.sections[idChapter]!;
      var ids = 0;
      webworkInsertReference(
        host: chapter,
        ref: const WebworkRef(
            documentLocator: 'vault.webwork.kdbx', sectionId: idLogin),
        newId: () => 'a4900000-0000-4000-8000-00000000f0${ids++}0',
        resolver: state.resolver,
        holderLocator: notesAt,
      );
      expect(chapter.children.single.ref.sectionId, idLogin);
      expect(chapter.children.single.embedded, isTrue);
      // The target's content stays where it is.
      expect(notes.sections.containsKey(idLogin), isFalse);
      expect(vault.sections[idLogin]!.content['password'],
          TomProtectedValue.of(secretPassword));

      await tester.pumpWidget(frame(state, notes, idChapter));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-embed-password-$idLogin')),
          findsOneWidget);
      expect(find.text('Bank login'), findsOneWidget);
      expectNoSecret();
    });

    testWidgets(
        'WONEQR49-1c: the other direction — a KDBX host is offered password '
        'sections of its own and of another KDBX document, and draws them as '
        'the same projection', (tester) async {
      final (:state, notes: _, :vault) = openAll();
      final secrets = vault.sections[idSecrets]!;
      final result = await pickerHarness(tester, state,
          fromLocator: vaultAt, host: secrets);
      await tester.tap(find.text('pick'));
      await tester.pumpAndSettle();
      for (final id in [idLogin, idOtherLogin]) {
        await showTile(tester, id);
        expect(
            tester.widget<ListTile>(find.byKey(Key('webwork-pick-$id'))).enabled,
            isTrue,
            reason: id);
      }
      await tester.tap(find.byKey(const Key('webwork-pick-$idOtherLogin')));
      await tester.pumpAndSettle();
      final picked = result();
      expect(picked!.ref.documentLocator, 'other.webwork.kdbx');

      var ids = 0;
      String next() => 'a4900000-0000-4000-8000-00000000e0${ids++}0';
      for (final ref in [
        const WebworkRef.section(idLogin),
        picked.ref,
      ]) {
        webworkInsertReference(
          host: secrets,
          ref: ref,
          newId: next,
          resolver: state.resolver,
          holderLocator: vaultAt,
        );
      }
      await tester.pumpWidget(frame(state, vault, idSecrets));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-embed-password-$idLogin')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-embed-password-$idOtherLogin')),
          findsOneWidget);
      expect(find.text('Bank login'), findsOneWidget);
      expect(find.text('Mail login'), findsOneWidget);
      expectNoSecret();
    });

    testWidgets(
        'WONEQR49-1d: a password section on another storage backend is listed '
        'and refused, and insert-reference refuses it too', (tester) async {
      final (:state, :notes, vault: _) = openAll();
      final chapter = notes.sections[idChapter]!;
      final result = await pickerHarness(tester, state,
          fromLocator: notesAt, host: chapter);
      await tester.tap(find.text('pick'));
      await tester.pumpAndSettle();
      await showTile(tester, idRemoteLogin);
      expect(find.byKey(const Key('webwork-pick-cross-backend-$remoteAt')),
          findsOneWidget);
      expect(
          tester
              .widget<ListTile>(
                  find.byKey(const Key('webwork-pick-$idRemoteLogin')))
              .enabled,
          isFalse);
      await tester.tap(find.byKey(const Key('webwork-pick-$idRemoteLogin')));
      await tester.pumpAndSettle();
      expect(result(), isNull);

      expect(
        () => webworkInsertReference(
          host: chapter,
          ref: const WebworkRef(
              documentLocator: remoteAt, sectionId: idRemoteLogin),
          newId: () => 'a4900000-0000-4000-8000-00000000d0f0',
          resolver: state.resolver,
          holderLocator: notesAt,
        ),
        throwsA(isA<WebworkReferenceRefused>().having((r) => r.kind, 'kind',
            WebworkReferenceRefusal.crossBackend)),
      );
      expect(chapter.children, isEmpty);
    });
  });
}
