/// WONEPRPD58 — opening a bundle that had to leave sections out says so, once.
///
/// A real bundle is written from a document holding a password section, which
/// a plaintext save strips, and is then opened through the shell.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'd5810000-0000-4000-8000-000000000001';
const idNotes = 'd5810000-0000-4000-8000-000000000002';
const idBank = 'd5810000-0000-4000-8000-000000000003';
const idMail = 'd5810000-0000-4000-8000-000000000004';

WebworkDocument document({List<String> passwords = const []}) {
  final ids = {'Bank': idBank, 'Mail': idMail};
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [
        WebworkChild(ref: WebworkRef(sectionId: idNotes)),
        for (final name in passwords)
          WebworkChild(ref: WebworkRef(sectionId: ids[name]!)),
      ],
    ),
    WebworkSection(
      id: idNotes,
      headline: 'Notes',
      type: WebworkSectionType.text,
      content: {'text': 'plain'},
    ),
  ]);
  for (final name in passwords) {
    d.attachSection(WebworkSection(
      id: ids[name]!,
      headline: name,
      type: WebworkSectionType.password,
    ));
  }
  return d;
}

WebworkAppState buildState() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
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
    dir = Directory.systemTemp.createTempSync('webwork-incomplete-bundle');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// Writes a bundle to disk and opens it into the workspace, as the open
  /// dialog does once it has a locator.
  Future<void> open(
    WidgetTester tester,
    WebworkAppState state,
    String locator,
  ) async {
    await tester.runAsync(() async {
      state.workspace.openDocument(await state.lifecycle.open(locator));
    });
    await tester.pump();
    await tester.pump();
  }

  Future<String> written(
    WidgetTester tester,
    WebworkAppState state,
    String name,
    WebworkDocument doc,
  ) async {
    final locator = '${dir.path}/$name.webwork';
    await tester.runAsync(() => state.lifecycle.create(locator, doc));
    return locator;
  }

  Finder notice() => find.byKey(const Key('webwork-app-notice'));

  testWidgets(
      'WONEPRPD58-W1: a bundle saved without a password section says so when '
      'it is opened [0929]', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    final locator =
        await written(tester, state, 'a', document(passwords: ['Bank']));

    await open(tester, state, locator);

    expect(notice(), findsOneWidget);
    expect(find.textContaining('was saved without a password section: "Bank"'),
        findsOneWidget);
    expect(find.textContaining('they are not in it'), findsOneWidget);
    expect(state.notices, isEmpty, reason: 'shown, so consumed');
  });

  testWidgets(
      'WONEPRPD58-W2: a bundle that left nothing out opens and says nothing '
      '[0929]', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    final locator = await written(tester, state, 'b', document());

    await open(tester, state, locator);

    expect(notice(), findsNothing);
    expect(state.notices, isEmpty);
  });

  testWidgets(
      'WONEPRPD58-W3: once per document per session — reopened, and edited '
      'and saved, it does not say it again [0929]', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    final locator =
        await written(tester, state, 'c', document(passwords: ['Bank']));

    await open(tester, state, locator);
    expect(notice(), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.byType(WebworkShell)))
        .clearSnackBars();
    await tester.pumpAndSettle();
    expect(notice(), findsNothing);

    // Closed and opened again, in the same session.
    state.workspace.closeDocument(locator);
    await tester.pump();
    await open(tester, state, locator);
    expect(notice(), findsNothing);
    expect(state.notices, isEmpty);

    // Opened over itself, which replaces the handle.
    await open(tester, state, locator);
    expect(state.notices, isEmpty);

    // A different document in the same session is a different matter.
    final other = await written(
        tester, state, 'd', document(passwords: ['Bank', 'Mail']));
    await open(tester, state, other);
    expect(notice(), findsOneWidget);
    expect(find.textContaining('without 2 password sections'), findsOneWidget);
  });

  testWidgets(
      'WONEPRPD58-W4: a new session says it again, also after the bundle was '
      'saved in between [0929]', (tester) async {
    final first = buildState();
    addTearDown(first.dispose);
    await tester.pumpWidget(host(first));
    final locator =
        await written(tester, first, 'e', document(passwords: ['Bank']));
    await open(tester, first, locator);
    expect(notice(), findsOneWidget);

    // Edited and saved: this save strips nothing, and the record must
    // survive it.
    first.workspace.documents[locator]!
        .updateHeadline(idNotes, 'Notes, edited');
    final saved = await tester.runAsync(
        () => first.lifecycle.save(first.workspace.handleFor(locator)!));
    expect(saved!.version, 2, reason: 'the save happened');
    expect(saved.warnings, isEmpty, reason: 'and it stripped nothing');
    expect(
      File('$locator/webwork.yaml').readAsStringSync(),
      contains('warnings:'),
      reason: 'the record survived a save that had nothing to strip',
    );

    final second = buildState();
    addTearDown(second.dispose);
    // A different widget first, so nothing of the first session's shell —
    // its notice included — is still on screen.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(host(second));
    await tester.pumpAndSettle();
    expect(notice(), findsNothing);
    await open(tester, second, locator);
    expect(notice(), findsOneWidget);
  });
}
