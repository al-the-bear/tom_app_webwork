/// woneqr37 — W12, the integrate-on-save dialog, as the first step of the
/// save flow (D4 §4.3).
///
/// The dialog appears only when the saving document holds external
/// references; nothing is selected by default; what is chosen is integrated
/// as one undo step before the strip warning and the write; a save that does
/// not complete after an integration keeps it and says so; a password section
/// is listed as kept external in a plaintext document (D10 §3.4).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '37000000-0000-4000-9000-000000000001';
const idNote = '37000000-0000-4000-9000-000000000002';
const idSecret = '37000000-0000-4000-9000-000000000003';
const idLibRoot = '37000000-0000-4000-9000-0000000000a0';
const idA = '37000000-0000-4000-9000-0000000000a1';
const idB = '37000000-0000-4000-9000-0000000000a2';
const idC = '37000000-0000-4000-9000-0000000000a3';
const idPw = '37000000-0000-4000-9000-0000000000a4';

WebworkSection container(String id, String headline,
        {List<WebworkChild> children = const []}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.container,
      children: children,
    );

WebworkChild slot(String ref) => WebworkChild(ref: WebworkRef.parse(ref));

/// The library: A → B; C stands alone.
WebworkDocument library() => WebworkDocument.of(rootId: idLibRoot, sections: [
      container(idLibRoot, 'Library',
          children: [slot('#$idA'), slot('#$idC')]),
      container(idA, 'Pricing', children: [slot('#$idB')]),
      container(idB, 'Pricing detail'),
      container(idC, 'Terms'),
    ]);

/// The saving document: references A and C in the library, and holds a
/// password section of its own when [withPassword].
WebworkDocument hostDoc({
  bool external = true,
  bool withPassword = false,
  String lib = 'lib.webwork',
}) {
  final doc = WebworkDocument.of(rootId: idRoot, sections: [
    container(idRoot, 'Notes', children: [
      slot('#$idNote'),
      if (external) slot('$lib#$idA'),
      if (external) slot('$lib#$idC'),
      if (withPassword) slot('#$idSecret'),
    ]),
    container(idNote, 'Note'),
  ]);
  if (withPassword) {
    doc.attachSection(WebworkSection(
      id: idSecret,
      headline: 'Mail login',
      type: WebworkSectionType.password,
      content: const {'username': 'me'},
    ));
  }
  return doc;
}

WebworkAppState buildState() {
  final provider = TomKdbxKeyProvider();
  final keys = WebworkKeyController(
    provider: provider,
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
      store: WebworkDocumentStore(
        backends: const [TomLocalFileSystemStorage()],
        codecs: [
          const WebworkBundleDocumentCodec(),
          WebworkKdbxDocumentCodec(keys: provider),
        ],
      ),
    ),
    keys: keys,
    sync: WebworkSyncController.unsynced(),
  );
}

Widget shell(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

List<String> rootRefs(WebworkDocument doc) =>
    [for (final c in doc.sections[idRoot]!.children) c.ref.encode()];

void main() {
  late Directory dir;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = Directory.systemTemp.createTempSync('webwork-woneqr37');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// Writes the library beside the host (unless [withLibrary] is false),
  /// opens a dirty host, and returns its locator.
  Future<String> openHost(
    WidgetTester tester,
    WebworkAppState state, {
    bool external = true,
    bool withPassword = false,
    bool withLibrary = true,
  }) async {
    await tester.runAsync(() async {
      if (withLibrary) {
        await state.lifecycle.create('${dir.path}/lib.webwork', library());
      }
    });
    final locator = '${dir.path}/host.webwork';
    late WebworkOpenDocument open;
    await tester.runAsync(() async {
      open = await state.lifecycle.create(
        locator,
        hostDoc(external: external, withPassword: withPassword),
      );
    });
    state.workspace.openDocument(open);
    open.document.updateHeadline(idNote, 'Note, edited');
    await tester.pump();
    return locator;
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('webwork-action-save')));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  /// Opens the section list of every source the dialog lists by locator
  /// only — the user's expand gesture, which reads it.
  Future<void> expandAll(WidgetTester tester) async {
    final expand = find.byWidgetPredicate((w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith(
            'webwork-integrate-expand-'));
    for (final element in expand.evaluate().toList()) {
      await tester.tap(find.byKey(element.widget.key!));
      await settle(tester);
    }
  }

  group('woneqr37 W12 in the save flow', () {
    testWidgets('WONEQR37-W1: the dialog lists the referenced documents and '
        'sections with nothing selected, and its default integrates nothing',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(shell(state));
      final locator = await openHost(tester, state);

      await save(tester);
      expect(find.byKey(const Key('webwork-integrate-dialog')), findsOneWidget);
      await expandAll(tester);
      expect(find.text('lib.webwork'), findsOneWidget);
      expect(find.textContaining('Pricing'), findsWidgets);
      expect(find.textContaining('Terms'), findsWidgets);
      for (final key in [
        'webwork-integrate-doc-0',
        'webwork-integrate-section-$idA',
        'webwork-integrate-section-$idC',
      ]) {
        final box = tester.widget<Checkbox>(find.byKey(Key(key)));
        expect(box.value, isFalse, reason: key);
      }
      // Nothing ticked: Integrate + Save has nothing to do.
      final apply = tester.widget<FilledButton>(
          find.byKey(const Key('webwork-integrate-apply')));
      expect(apply.onPressed, isNull);

      await tester.tap(find.byKey(const Key('webwork-integrate-keep')));
      await settle(tester);

      final doc = state.workspace.documents[locator]!;
      expect(rootRefs(doc), contains('lib.webwork#$idA'));
      expect(doc.sections.containsKey(idA), isFalse);
      expect(state.workspace.isDirty(locator), isFalse,
          reason: 'Keep references saves the document as it is');
    });

    testWidgets('WONEQR37-W2: a document with no external references is saved '
        'without the dialog', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(shell(state));
      final locator = await openHost(tester, state, external: false);

      await save(tester);
      expect(find.byKey(const Key('webwork-integrate-dialog')), findsNothing);
      expect(state.workspace.isDirty(locator), isFalse);
    });

    testWidgets('WONEQR37-W3: a ticked section is integrated deep, saved, and '
        'undone in one step', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(shell(state));
      final locator = await openHost(tester, state);
      final history = state.undoFor(locator)!;
      final entries = history.undoCount;

      await save(tester);
      await expandAll(tester);
      await tester.tap(find.byKey(Key('webwork-integrate-section-$idA')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('webwork-integrate-mode-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('deep').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-integrate-apply')));
      await settle(tester);

      final doc = state.workspace.documents[locator]!;
      expect(doc.sections.keys, containsAll([idA, idB]));
      expect(doc.sections.containsKey(idC), isFalse);
      expect(rootRefs(doc), ['#$idNote', '#$idA', 'lib.webwork#$idC']);
      expect(state.workspace.isDirty(locator), isFalse);
      expect(history.undoCount, entries + 1);

      await history.undo();
      await tester.pump();
      expect(doc.sections.containsKey(idA), isFalse);
      expect(doc.sections.containsKey(idB), isFalse);
      expect(rootRefs(doc), ['#$idNote', 'lib.webwork#$idA', 'lib.webwork#$idC']);
    });

    testWidgets('WONEQR37-W4: dismissing the dialog cancels the save and '
        'changes nothing', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(shell(state));
      final locator = await openHost(tester, state);

      await save(tester);
      await tester.tapAt(const Offset(4, 4));
      await settle(tester);

      expect(find.byKey(const Key('webwork-integrate-dialog')), findsNothing);
      expect(state.workspace.isDirty(locator), isTrue);
      expect(rootRefs(state.workspace.documents[locator]!),
          contains('lib.webwork#$idA'));
    });

    testWidgets('WONEQR37-W5: a save that stops after the integration keeps '
        'the integrated state and says so', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(shell(state));
      final locator = await openHost(tester, state, withPassword: true);

      await save(tester);
      await tester.tap(find.byKey(const Key('webwork-integrate-doc-0')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('webwork-integrate-apply')));
      await settle(tester);

      // The integration ran first; the strip warning comes second (D4 §4.3)
      // and is declined.
      expect(find.byKey(const Key('webwork-strip-warning')), findsOneWidget);
      await tester.tap(find.byKey(const Key('webwork-strip-cancel')));
      await settle(tester);

      expect(find.byKey(const Key('webwork-integrated-not-saved')),
          findsOneWidget);
      final doc = state.workspace.documents[locator]!;
      expect(doc.sections.keys, containsAll([idA, idC]));
      expect(state.workspace.isDirty(locator), isTrue);
    });

    testWidgets('WONEQR37-W6: a source that cannot be read is listed as '
        'unavailable, and its references are kept', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(shell(state));
      final locator = await openHost(tester, state, withLibrary: false);

      await save(tester);
      // Listed by locator until the user asks; ticking it reads it, and the
      // read fails.
      expect(find.byKey(const Key('webwork-integrate-unavailable-0')),
          findsNothing);
      await tester.tap(find.byKey(const Key('webwork-integrate-doc-0')));
      await settle(tester);
      expect(find.byKey(const Key('webwork-integrate-unavailable-0')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-integrate-doc-0')), findsNothing);
      await tester.tap(find.byKey(const Key('webwork-integrate-keep')));
      await settle(tester);
      expect(state.workspace.isDirty(locator), isFalse);
      expect(rootRefs(state.workspace.documents[locator]!),
          contains('lib.webwork#$idA'));
    });
  });

  group('woneqr37 W12 a locked source', () {
    const passphrase = 'woneqr37-vault';

    /// Writes the library as an encrypted container under a key this
    /// device's state does not have, then opens a dirty host that references
    /// it.
    Future<String> openHostOverVault(
      WidgetTester tester,
      WebworkAppState state,
    ) async {
      final vaultLocator = '${dir.path}/vault.webwork.kdbx';
      await tester.runAsync(() async {
        final provider = TomKdbxKeyProvider();
        final keys = WebworkKeyController(
          provider: provider,
          store: TomInMemoryKeyStore(),
        );
        await keys.registerOverride(
          vaultLocator,
          const TomKeyMaterial(passphrase: passphrase),
        );
        final writer = WebworkLifecycleController(
          keys: keys,
          backends: const [TomLocalFileSystemStorage()],
          codecs: [
            const WebworkBundleDocumentCodec(),
            WebworkKdbxDocumentCodec(keys: provider),
          ],
        );
        await writer.create(vaultLocator, library());
      });
      final locator = '${dir.path}/host.webwork';
      late WebworkOpenDocument open;
      await tester.runAsync(() async {
        open = await state.lifecycle
            .create(locator, hostDoc(lib: 'vault.webwork.kdbx'));
      });
      state.workspace.openDocument(open);
      open.document.updateHeadline(idNote, 'Note, edited');
      await settle(tester);
      return locator;
    }

    Finder prompt() => find.byKey(const Key('webwork-key-passphrase'));

    /// Lets the real KDBX work finish: waits until the row is no longer
    /// reading, or the key prompt is up.
    Future<void> settleRead(WidgetTester tester) async {
      for (var i = 0; i < 400; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
        final reading = find.byKey(const Key('webwork-integrate-reading-0'));
        if (reading.evaluate().isEmpty || prompt().evaluate().isNotEmpty) {
          break;
        }
      }
      await settle(tester);
    }

    testWidgets('WONEQR37-W9: a locked source that is never ticked causes no '
        'key prompt', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(shell(state));
      final locator = await openHostOverVault(tester, state);

      await save(tester);
      expect(find.byKey(const Key('webwork-integrate-dialog')), findsOneWidget);
      expect(prompt(), findsNothing);
      // Listed by its locator, sections not expanded.
      expect(find.text('vault.webwork.kdbx'), findsOneWidget);
      expect(find.byKey(const Key('webwork-integrate-expand-0')),
          findsOneWidget);
      expect(find.byKey(Key('webwork-integrate-section-$idA')), findsNothing);

      await tester.tap(find.byKey(const Key('webwork-integrate-keep')));
      await settle(tester);
      expect(prompt(), findsNothing);
      expect(state.workspace.isDirty(locator), isFalse);
    });

    testWidgets('WONEQR37-W10: ticking the locked source prompts for its key, '
        'and its sections then appear, ticked', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(shell(state));
      final locator = await openHostOverVault(tester, state);

      await save(tester);
      await tester.tap(find.byKey(const Key('webwork-integrate-doc-0')));
      await settleRead(tester);
      expect(prompt(), findsOneWidget);
      await tester.enterText(prompt(), passphrase);
      await tester.tap(find.byKey(const Key('webwork-key-confirm')));
      await settleRead(tester);

      expect(prompt(), findsNothing);
      for (final id in [idA, idC]) {
        final box = tester
            .widget<Checkbox>(find.byKey(Key('webwork-integrate-section-$id')));
        expect(box.value, isTrue, reason: id);
      }
      await tester.tap(find.byKey(const Key('webwork-integrate-apply')));
      await settle(tester);

      final doc = state.workspace.documents[locator]!;
      expect(doc.sections.keys, containsAll([idA, idC]));
      expect(state.workspace.isDirty(locator), isFalse);
    });
  });

  group('woneqr37 W12 the dialog', () {
    const hostLoc = '/w/host.webwork';
    const libLoc = '/w/lib.webwork';

    /// Pumps a host page and opens the dialog over [host] and [lib];
    /// [chosen] receives what the dialog pops.
    Future<void> openDialog(
      WidgetTester tester, {
      required WebworkDocument host,
      required WebworkDocument lib,
      void Function(List<WebworkIntegration>?)? chosen,
    }) async {
      final resolver = WebworkOpenDocuments({hostLoc: host, libLoc: lib});
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final result = await showWebworkIntegrateDialog(
                context,
                host: host,
                sources: webworkIntegrationSources(host, resolver: resolver),
                resolver: resolver,
                hostEncrypted: false,
              );
              chosen?.call(result);
            },
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('WONEQR37-W7: the document box ticks every selectable section '
        'and reads mixed when only some are ticked', (tester) async {
      List<WebworkIntegration>? chosen;
      await openDialog(tester,
          host: hostDoc(), lib: library(), chosen: (c) => chosen = c);

      Checkbox box(String key) => tester.widget<Checkbox>(find.byKey(Key(key)));
      await tester.tap(find.byKey(Key('webwork-integrate-section-$idC')));
      await tester.pump();
      expect(box('webwork-integrate-doc-0').value, isNull);
      await tester.tap(find.byKey(const Key('webwork-integrate-doc-0')));
      await tester.pump();
      expect(box('webwork-integrate-doc-0').value, isTrue);
      expect(box('webwork-integrate-section-$idA').value, isTrue);
      await tester.tap(find.byKey(const Key('webwork-integrate-apply')));
      await tester.pumpAndSettle();

      expect(chosen, hasLength(1));
      expect(chosen!.single.sourceLocator, libLoc);
      expect(chosen!.single.sectionIds, {idA, idC});
      expect(chosen!.single.mode, WebworkIntegrationMode.shallow);
    });

    testWidgets('WONEQR37-W8: a password section of the source is listed as '
        'kept external in a plaintext document, with no checkbox; one reached '
        'only through the selection is listed below', (tester) async {
      final lib = library()
        ..attachSection(WebworkSection(
          id: idPw,
          headline: 'Vault login',
          type: WebworkSectionType.password,
          content: const {'username': 'me'},
        ));
      lib.setChildren(idB, [slot('#$idPw')]);
      final host = hostDoc();
      host.setChildren(idRoot, [
        ...host.sections[idRoot]!.children,
        slot('lib.webwork#$idPw'),
      ]);
      await openDialog(tester, host: host, lib: lib);

      expect(find.byKey(Key('webwork-integrate-kept-$idPw')), findsOneWidget);
      expect(
          find.textContaining('kept external: passwords cannot be integrated '
              'into a plaintext document'),
          findsOneWidget);
      expect(find.byKey(Key('webwork-integrate-section-$idPw')), findsNothing);

      // A deep integration of A reaches the password through B: the host
      // references it directly too, so it is listed once, not twice.
      await tester.tap(find.byKey(Key('webwork-integrate-section-$idA')));
      await tester.tap(find.byKey(const Key('webwork-integrate-mode-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('deep').last);
      await tester.pumpAndSettle();
      expect(find.byKey(Key('webwork-integrate-reached-$idPw')), findsNothing);

      await tester.tap(find.byKey(const Key('webwork-integrate-keep')));
      await tester.pumpAndSettle();

      // Without the direct reference it is reached only through B.
      host.setChildren(idRoot, [
        for (final c in host.sections[idRoot]!.children)
          if (c.ref.sectionId != idPw) c,
      ]);
      await openDialog(tester, host: host, lib: lib);
      await tester.tap(find.byKey(Key('webwork-integrate-section-$idA')));
      await tester.tap(find.byKey(const Key('webwork-integrate-mode-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('deep').last);
      await tester.pumpAndSettle();
      expect(find.byKey(Key('webwork-integrate-reached-$idPw')), findsOneWidget);
    });
  });
}
