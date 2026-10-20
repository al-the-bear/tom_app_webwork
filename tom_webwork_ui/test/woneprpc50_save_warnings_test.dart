/// woneprpc50 — the serializer's own warnings reach the user.
///
/// `WebworkSaveResult.warnings` is "what the serializer actually did"; the
/// W13 pre-save dialog is `webworkStripPasswordSections` run on the in-memory document,
/// which is "what the shell could predict". Nothing read the first. The two
/// agree today only because one implementation feeds both, so the discard was
/// invisible: any warning a writer raises that a pre-flight cannot foresee — a
/// format-specific drop, a field a container will not take — was produced,
/// returned and thrown away.
///
/// The fix subtracts rather than adds: the post-save report shows only what the
/// pre-flight did NOT say. That is what these pin, and the subtraction is the
/// part worth testing hardest — a report that repeated the list the user just
/// agreed to would be a dialog they learn to dismiss, costing exactly the
/// unforeseeable warning it exists to deliver.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-9000-000000000001';
const idIntro = '00000000-0000-4000-9000-000000000002';
const idSecret = '00000000-0000-4000-9000-000000000003';

/// The warning no pre-flight can foresee: it is the *writer's*, raised for a
/// reason the shell's in-memory strip does not model.
const unforeseeable = 'container refused a field: notes on “Intro”';

/// A codec that writes exactly like the bundle codec and reports one more
/// thing than the shell could have predicted.
///
/// A wrapper rather than a fake: the point is a real save that really warns, so
/// everything except the extra warning has to be the production path — if the
/// write were simulated, the case would pass over a save that never happened.
class _WarningCodec extends WebworkDocumentCodec {
  final WebworkBundleDocumentCodec inner;

  const _WarningCodec(this.inner);

  @override
  bool handles(WebworkDocumentFormat format) => inner.handles(format);

  @override
  Future<WebworkDocument> read(TomStorage storage, String locator) =>
      inner.read(storage, locator);

  @override
  Future<WebworkSerializedChange> serialize(
    TomStorage storage,
    String locator,
    WebworkDocument document, {
    Map<String, WebworkSection> extraHistory = const {},
    DateTime? now,
  }) async {
    final change = await inner.serialize(
      storage,
      locator,
      document,
      extraHistory: extraHistory,
      now: now,
    );
    return WebworkSerializedChange(
      changeset: change.changeset,
      version: change.version,
      warnings: [...change.warnings, unforeseeable],
    );
  }
}

WebworkSection text(String id, String headline, String body) => WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      content: {'text': body},
    );

WebworkDocument seed({bool withPassword = false}) {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [
        WebworkChild(ref: WebworkRef(sectionId: idIntro)),
        if (withPassword) WebworkChild(ref: WebworkRef(sectionId: idSecret)),
      ],
    ),
    text(idIntro, 'Intro', 'base'),
  ]);
  if (withPassword) {
    d.attachSection(WebworkSection(
      id: idSecret,
      headline: 'Mail login',
      type: WebworkSectionType.password,
      content: const {'username': 'me'},
    ));
  }
  return d;
}

WebworkAppState buildState({bool warningCodec = true}) {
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
          if (warningCodec)
            const _WarningCodec(WebworkBundleDocumentCodec())
          else
            const WebworkBundleDocumentCodec(),
          WebworkKdbxDocumentCodec(keys: provider),
        ],
      ),
    ),
    keys: keys,
    sync: WebworkSyncController.unsynced(),
  );
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

void main() {
  late Directory dir;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = Directory.systemTemp.createTempSync('webwork-save-warnings');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<String> openDirty(
    WidgetTester tester,
    WebworkAppState state, {
    bool withPassword = false,
    String name = 'a',
  }) async {
    final locator = '${dir.path}/$name.webwork';
    final open = await state.lifecycle.create(
      locator,
      seed(withPassword: withPassword),
    );
    state.workspace.openDocument(open);
    open.document.updateContent(idIntro, const {'text': 'edited'});
    await tester.pump();
    return locator;
  }

  group('woneprpc50 the subtraction', () {
    test('C50-01: with nothing reported, everything produced is shown', () {
      expect(
        webworkUnreportedSaveWarnings(
          reported: const [],
          produced: const ['a', 'b'],
        ),
        ['a', 'b'],
      );
    });

    test('C50-02: what the pre-flight already said is not said twice', () {
      // The common case, and the reason this is a subtraction. An ordinary
      // plaintext save of a document with passwords produces the SAME list the
      // user just agreed to.
      expect(
        webworkUnreportedSaveWarnings(
          reported: const ['stripped: Mail login'],
          produced: const ['stripped: Mail login'],
        ),
        isEmpty,
      );
    });

    test('C50-03: the unforeseeable one survives the subtraction', () {
      // The case the whole todo is about: the overlap is removed and what the
      // pre-flight could not know is kept.
      expect(
        webworkUnreportedSaveWarnings(
          reported: const ['stripped: Mail login'],
          produced: const ['stripped: Mail login', unforeseeable],
        ),
        [unforeseeable],
      );
    });

    test("C50-04: the serializer's order is kept", () {
      expect(
        webworkUnreportedSaveWarnings(
          reported: const ['b'],
          produced: const ['c', 'b', 'a'],
        ),
        ['c', 'a'],
      );
    });
  });

  group('woneprpc50 the report', () {
    testWidgets('C50-05: a serializer warning the pre-flight cannot predict '
        'reaches the user', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      // No password sections, so the pre-save dialog has nothing to say and
      // does not appear — everything shown afterwards is the serializer's.
      await openDirty(tester, state);

      await tester.tap(find.byKey(const Key('webwork-action-save')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-save-warnings')), findsOneWidget);
      expect(find.textContaining('container refused a field'), findsOneWidget);
    });

    testWidgets('C50-06: a save with nothing to warn about says nothing',
        (tester) async {
      // Without this the report is a dialog after every save, which is the one
      // way to make it worse than the silence it replaced.
      final state = buildState(warningCodec: false);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      await openDirty(tester, state);

      await tester.tap(find.byKey(const Key('webwork-action-save')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-save-warnings')), findsNothing);
    });

    testWidgets('C50-07: the pre-save dialog and the post-save report are '
        'demonstrably not the same list', (tester) async {
      // The todo's DONE WHEN. A document WITH a password section, saved to a
      // bundle: the pre-flight names the section and asks; the serializer
      // reports the same strip PLUS its own. The report must show the second
      // and not repeat the first.
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      await openDirty(tester, state, withPassword: true, name: 'b');

      await tester.tap(find.byKey(const Key('webwork-action-save')));
      await tester.pumpAndSettle();

      // Pre-flight: names the password section, and asks.
      //
      // Matched on the dialog's key rather than on the headline: the shell
      // behind the dialog renders 'Mail login' too, as the section's name in
      // the tree, so a headline match finds the document as well as the
      // warning and cannot tell which dialog is up.
      expect(find.byKey(const Key('webwork-strip-warning')), findsOneWidget);
      await tester.tap(find.byKey(const Key('webwork-strip-confirm')));
      await tester.pumpAndSettle();

      // Post-save: the serializer's own, and NOT the strip it already agreed
      // to.
      expect(find.byKey(const Key('webwork-save-warnings')), findsOneWidget);
      expect(find.textContaining('container refused a field'), findsOneWidget);
      expect(find.textContaining('was stripped'), findsNothing,
          reason: 'repeating the list the user just agreed to is how this '
              'dialog becomes one they dismiss unread');
    });

    testWidgets('C50-08: declining the pre-save warning saves nothing and '
        'reports nothing', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      final locator =
          await openDirty(tester, state, withPassword: true, name: 'c');

      await tester.tap(find.byKey(const Key('webwork-action-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-save-warnings')), findsNothing,
          reason: 'there was no save, so there is nothing to report about one');
      expect(state.workspace.isDirty(locator), isTrue);
    });
  });
}
