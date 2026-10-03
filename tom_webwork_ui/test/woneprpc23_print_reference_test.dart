/// woneprpc23 — printing a section whose content lives in another document,
/// end to end through the shell.
///
/// The core suite proves the walk reports what it reached for. This proves the
/// other half: that something acts on the report. Two cases, and the second is
/// the one the old `externalDocs` map could never have satisfied — a document
/// the user has **not opened**, named only by a reference inside a document the
/// user has not opened either.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRootA = '00000000-0000-4000-8000-0000000000a1';
const idHostA = '00000000-0000-4000-8000-0000000000a2';
const idRootB = '00000000-0000-4000-8000-0000000000b1';
const idRootC = '00000000-0000-4000-8000-0000000000c1';

WebworkSection text(String id, String headline, String body,
        {List<WebworkChild>? children}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      children: children,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': body},
              ],
            },
          },
        ],
      },
    );

WebworkChild embed(String locator, String id) => WebworkChild(
      ref: WebworkRef(documentLocator: locator, sectionId: id),
      embedded: true,
    );

/// Records the artifact so the assertions are about what was produced.
class _PrintActions implements WebworkShellActions {
  String? printedHtml;

  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) =>
      runWebworkPrint(
        context,
        sectionId: sectionId,
        printHtml: (title, html) async {
          printedHtml = html;
          return 'the printer';
        },
      );

  @override
  Future<void> copyWithFormatting(BuildContext context, {String? sectionId}) async {}

  @override
  Future<void> newDocument(BuildContext context) async {}

  @override
  Future<void> openDocument(BuildContext context) async {}

  @override
  Future<void> switchDocument(BuildContext context) async {}

  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async {}

  @override
  Future<void> importICalendar(BuildContext context) async {}

  @override
  Future<void> exportICalendar(BuildContext context) async {}
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('webwork-refprint'));
  tearDown(() => dir.deleteSync(recursive: true));

  String at(String name) => '${dir.path}/$name';

  /// A embeds B's root; B embeds C's root. Locators are absolute paths, which
  /// is what the local-filesystem backend uses.
  ({WebworkDocument a, WebworkDocument b, WebworkDocument c}) documents() {
    final a = WebworkDocument.of(rootId: idRootA, sections: [
      WebworkSection(
        id: idRootA,
        headline: 'Handbook',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: idHostA))],
      ),
      text(idHostA, 'Chapter', 'chapter body',
      children: [embed(at('library.webwork'), idRootB)]),
    ]);

    final b = WebworkDocument.of(rootId: idRootB, sections: [
      text(idRootB, 'Shared chapter', 'shared body',
      children: [embed(at('appendix.webwork'), idRootC)]),
    ]);

    final c = WebworkDocument.of(rootId: idRootC, sections: [
      text(idRootC, 'Appendix', 'appendix body'),
    ]);

    return (a: a, b: b, c: c);
  }

  Future<({WebworkAppState app, _PrintActions actions})> openShell(
    WidgetTester tester, {
    required List<String> alsoOpen,
    void Function()? beforeShell,
  }) async {
    final keys = WebworkKeyController(
      provider: WebworkKeyProvider(),
      store: WebworkInMemoryKeyStore(),
    );
    final actions = _PrintActions();
    final app = WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: WebworkLifecycleController(
        keys: keys,
        backends: const [WebworkLocalFileSystemStorage()],
      ),
      keys: keys,
      actions: actions,
    );
    addTearDown(app.dispose);

    final docs = documents();
    // B and C are written to disk and then *not* opened, unless the case says
    // otherwise. That is the point: the shell has to find them.
    await app.lifecycle.create(at('library.webwork'), docs.b);
    await app.lifecycle.create(at('appendix.webwork'), docs.c);
    beforeShell?.call();

    await tester.pumpWidget(MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    ));
    app.workspace.openDocument(
        WebworkOpenDocument(locator: at('a.webwork'), document: docs.a));
    for (final locator in alsoOpen) {
      app.workspace.openDocument(await app.lifecycle.open(locator));
    }
    app.workspace
        .openSection(locator: at('a.webwork'), sectionId: idHostA);
    await tester.pumpAndSettle();
    return (app: app, actions: actions);
  }

  Future<void> print(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('webwork-action-print')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-print-confirm')));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'WONEPRPC23-9: an embed from an already-open document is included, with '
      'nobody naming it [0918]', (tester) async {
    // The regression woneprpc20 shipped: the print flow passed no external
    // documents at all, so even a document sitting in another tab rendered as
    // a marker.
    final built =
        await openShell(tester, alsoOpen: [at('library.webwork'), at('appendix.webwork')]);
    await print(tester);

    expect(built.actions.printedHtml, contains('shared body'));
    expect(built.actions.printedHtml, isNot(contains('unopened document')));
  });

  testWidgets(
      'WONEPRPC23-10: a transitive embed is loaded from disk without the user '
      'opening either document [0918]', (tester) async {
    // A names B; only B names C. No caller could have enumerated this: the
    // closure is discovered by walking, which is why the walk reports and the
    // flow re-runs it.
    final built = await openShell(tester, alsoOpen: const []);
    await print(tester);

    final html = built.actions.printedHtml!;
    expect(html, contains('shared body'));
    expect(html, contains('appendix body'));
    expect(html, isNot(contains('unopened document')));
  });

  testWidgets(
      'WONEPRPC23-11: documents loaded for the render are not adopted into the '
      'workspace [0918]', (tester) async {
    final built = await openShell(tester, alsoOpen: const []);
    await print(tester);

    // Printing a document that transcludes a chapter from another one must not
    // leave that other one in the user's tab bar afterwards.
    expect(built.app.workspace.documents.keys, [at('a.webwork')]);
  });

  testWidgets(
      'WONEPRPC23-12: a referenced document that cannot be opened is reported, '
      'and the rest still prints [0918]', (tester) async {
    // Remove C before the shell draws anything: A still resolves through B,
    // and B's reference to C names a document that is gone rather than
    // unloaded. Before, not after — the editor loads what it renders (D3
    // §2.4), so a C that existed when the tab was drawn is already held.
    final built = await openShell(
      tester,
      alsoOpen: const [],
      beforeShell: () =>
          Directory(at('appendix.webwork')).deleteSync(recursive: true),
    );
    await print(tester);

    final html = built.actions.printedHtml!;
    expect(html, contains('shared body'),
        reason: 'one unreachable document does not sink the whole render');
    // Reported once, by locator, in the confirmation.
    expect(find.textContaining('Could not open'), findsOneWidget);
    // In the confirmation — the editor's frame and the Explorer name the
    // missing document too, each in its own place.
    expect(
        tester.widget<Text>(find.byKey(const Key('webwork-print-done'))).data,
        contains('appendix.webwork'));
  });
}
