/// woneqr38 — D4 §4.4 Save as, the shell half: the W14 dialog, the two
/// command entries, and what a conversion does to the open workspace.
///
/// What these pin:
///
/// - the command is in the desktop icon bar's File group and in the Explorer
///   row menu, needs a host, and is not in the reduced phone row (the row
///   menu is its anchored phone affordance, D4 §3.1);
/// - W14 offers the formats a codec is registered for, defaults to another
///   format than the source's, warns about stripping for a plaintext target,
///   and asks for a key for a KDBX one;
/// - Save as writes the in-memory state, leaves the source as last saved, and
///   moves the tabs and the undo history to the converted document;
/// - KDBX → bundle runs W13 and drops the password sections only when it is
///   confirmed;
/// - another open document's references follow, and Undo there reverts it;
/// - a refused target or a refused write leaves everything as it was.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '38000000-0000-4000-9000-000000000001';
const idIntro = '38000000-0000-4000-9000-000000000002';
const idPw = '38000000-0000-4000-9000-000000000003';
const idOther = '38000000-0000-4000-9000-0000000000a1';

const dirLoc = 'mem:/w/a/handbook.webwork';
const zipLoc = 'mem:/w/a/handbook.webwork.zip';
const kdbxLoc = 'mem:/w/a/handbook.webwork.kdbx';
const otherLoc = 'mem:/w/a/other.webwork';

WebworkDocument handbook({bool withPassword = false, String? external}) =>
    WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Handbook',
        type: WebworkSectionType.container,
        children: [
          const WebworkChild(ref: WebworkRef(sectionId: idIntro)),
          if (withPassword) const WebworkChild(ref: WebworkRef(sectionId: idPw)),
          if (external != null) WebworkChild(ref: WebworkRef.parse(external)),
        ],
      ),
      WebworkSection(
        id: idIntro,
        headline: 'Intro',
        type: WebworkSectionType.container,
      ),
      if (withPassword)
        WebworkSection(
          id: idPw,
          headline: 'Server root',
          type: WebworkSectionType.password,
          content: {'username': 'root', 'password': TomProtectedValue.of('hunter2')},
        ),
    ]);

WebworkDocument other() => WebworkDocument.of(rootId: idOther, sections: [
      WebworkSection(
        id: idOther,
        headline: 'Other',
        type: WebworkSectionType.container,
        children: [WebworkChild(ref: WebworkRef.parse('handbook.webwork#$idIntro'))],
      ),
    ]);

/// A host whose picker answers [target] and remembers what it was asked.
class _Actions implements WebworkShellActions {
  String? Function(WebworkCreateRequest request) target;
  WebworkCreateRequest? asked;
  final saved = <String>[];
  WebworkConversionResult? result;
  bool finished = false;

  _Actions(this.target);

  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async {
    result = await runWebworkSaveAs(
      context,
      locator: locator,
      pickLocator: (context, request) async {
        asked = request;
        return target(request);
      },
      onSaved: (locator) async => saved.add(locator),
    );
    finished = true;
  }

  @override
  Future<void> newDocument(BuildContext context) async {}

  @override
  Future<void> openDocument(BuildContext context) async {}

  @override
  Future<void> importICalendar(BuildContext context) async {}

  @override
  Future<void> exportICalendar(BuildContext context) async {}

  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) async {}

  @override
  Future<void> copyWithFormatting(BuildContext context,
      {String? sectionId}) async {}
}

class _Device {
  final remote = MemoryRemote();
  final provider = TomKdbxKeyProvider();
  final keyStore = TomInMemoryKeyStore();
  late final keys = WebworkKeyController(provider: provider, store: keyStore);
  late final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [MemoryStorage(remote)],
      codecs: [
        const WebworkBundleDocumentCodec(),
        if (kdbx) WebworkKdbxDocumentCodec(keys: provider),
      ],
    ),
    keys: keys,
  );
  final bool kdbx;

  _Device({this.kdbx = true});

  Future<WebworkOpenDocument> open(String locator, WebworkDocument doc) async {
    await app.lifecycle.create(locator, doc);
    final open = await app.lifecycle.open(locator);
    app.workspace.openDocument(open);
    return open;
  }

  /// The stored bundle at [locator], member by member, as text.
  Map<String, String> files(String locator) {
    final snapshot = remote.snapshot(locator);
    final single = snapshot[TomChangeset.containerPath];
    final members =
        single == null ? snapshot : TomMemoryBundleMedium.fromZip(single).files;
    return {for (final e in members.entries) e.key: utf8.decode(e.value)};
  }
}

Widget host(WebworkAppState app) => MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

void wide(WidgetTester tester) {
  tester.view.physicalSize = const Size(1600, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Lets real KDBX work finish, then settles.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Finder get saveAsButton => find.byKey(const Key('webwork-action-save-as'));
Finder get dialog => find.byKey(const Key('webwork-save-as-dialog'));
Finder get confirm => find.byKey(const Key('webwork-save-as-confirm'));
Finder format(WebworkDocumentFormat f) =>
    find.byKey(Key('webwork-save-as-format-${f.name}'));

bool selected(WidgetTester tester, WebworkDocumentFormat f) =>
    tester
        .widget<RadioListTile<WebworkDocumentFormat>>(format(f))
        .value ==
    tester
        .widget<RadioGroup<WebworkDocumentFormat>>(
            find.byType(RadioGroup<WebworkDocumentFormat>))
        .groupValue;

void main() {
  group('WONEQR38 commands', () {
    testWidgets('WONEQR38-W1: Save as is in the File group, needs a host, and '
        'is not in the reduced phone row', (tester) async {
      wide(tester);
      final d = _Device();
      await d.open(dirLoc, handbook());
      await tester.pumpWidget(host(d.app));
      expect(saveAsButton, findsOneWidget);
      expect(tester.widget<IconButton>(saveAsButton).onPressed, isNull,
          reason: 'no host to say where the copy goes');

      d.app.actions = _Actions((_) => null);
      d.app.workspace.setActiveTab(0, 0);
      await tester.pump();
      expect(tester.widget<IconButton>(saveAsButton).onPressed, isNotNull);

      await tester.pumpWidget(MaterialApp(
        home: WebworkAppScope(
          state: d.app,
          child: const Scaffold(
              body: WebworkIconBar(compact: true)),
        ),
      ));
      expect(find.byKey(const Key('webwork-action-save')), findsOneWidget);
      expect(saveAsButton, findsNothing);
    });

    testWidgets('WONEQR38-W2: the Explorer row menu converts the document of '
        'the row pressed', (tester) async {
      wide(tester);
      final d = _Device();
      await d.open(dirLoc, handbook());
      await d.open(otherLoc, other());
      // The active tab is on the other document.
      expect(d.app.workspace.activeTab!.documentLocator, otherLoc);
      final actions = _Actions((_) => zipLoc);
      d.app.actions = actions;
      await tester.pumpWidget(host(d.app));

      final row = find.descendant(
        of: find.byKey(const Key('webwork-explorer')),
        matching: find.text('Handbook'),
      );
      await tester.longPress(row);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-tree-document-properties')),
          findsOneWidget);
      await tester.tap(find.byKey(const Key('webwork-tree-save-as')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-save-as-source')), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('webwork-save-as-source')))
            .data,
        contains(dirLoc),
      );
      await tester.tap(confirm);
      await settle(tester);
      expect(actions.result?.source, dirLoc);
      expect(d.app.workspace.handleFor(zipLoc), isNotNull);

      // Without a host the item is not offered.
      d.app.actions = null;
      await tester.pump();
      await tester.longPress(find.descendant(
        of: find.byKey(const Key('webwork-explorer')),
        matching: find.text('Other'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-tree-document-properties')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-tree-save-as')), findsNothing);
    });
  });

  group('WONEQR38 W14', () {
    Future<void> openDialog(WidgetTester tester, _Device d) async {
      await tester.tap(saveAsButton);
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);
    }

    testWidgets('WONEQR38-W3: offered formats, default target, strip line and '
        'the key step', (tester) async {
      wide(tester);
      final d = _Device();
      // A plaintext container cannot hold one, so it is added in memory — a
      // password section typed into a plaintext document, not yet saved.
      final open = await d.open(dirLoc, handbook());
      open.document.attachSection(WebworkSection(
        id: idPw,
        headline: 'Server root',
        type: WebworkSectionType.password,
      ));
      d.app.actions = _Actions((_) => null);
      await tester.pumpWidget(host(d.app));
      await openDialog(tester, d);

      for (final f in WebworkDocumentFormat.values) {
        expect(format(f), findsOneWidget, reason: f.name);
      }
      expect(selected(tester, WebworkDocumentFormat.zipBundle), isTrue,
          reason: 'another format than the source\'s');
      expect(
        tester.widget<TextField>(find.byKey(const Key('webwork-save-as-name')))
            .controller!
            .text,
        'handbook',
      );
      expect(find.byKey(const Key('webwork-save-as-strip')), findsOneWidget);
      expect(find.byKey(const Key('webwork-save-as-key-own')), findsNothing);

      await tester.tap(format(WebworkDocumentFormat.kdbx));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-save-as-strip')), findsNothing);
      expect(find.byKey(const Key('webwork-save-as-key-own')), findsOneWidget);
      // No default document key: only a key of its own can be chosen, and
      // Convert waits for it.
      expect(
        tester
            .widget<RadioListTile<bool>>(
                find.byKey(const Key('webwork-save-as-key-default')))
            .enabled,
        isFalse,
      );
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.enterText(
          find.byKey(const Key('webwork-save-as-passphrase')), 'own');
      await tester.pump();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);

      await tester.tap(find.byKey(const Key('webwork-save-as-cancel')));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
    });

    testWidgets('WONEQR38-W4: a root with no KDBX codec offers no KDBX target',
        (tester) async {
      wide(tester);
      final d = _Device(kdbx: false);
      await d.open(zipLoc, handbook());
      d.app.actions = _Actions((_) => null);
      await tester.pumpWidget(host(d.app));
      await openDialog(tester, d);
      expect(format(WebworkDocumentFormat.folderBundle), findsOneWidget);
      expect(format(WebworkDocumentFormat.kdbx), findsNothing);
      expect(selected(tester, WebworkDocumentFormat.folderBundle), isTrue);
    });
  });

  group('WONEQR38 the workspace after a Save as', () {
    testWidgets('WONEQR38-W5: the in-memory state is written, the source stays '
        'as last saved, and the tabs and history move', (tester) async {
      wide(tester);
      final d = _Device();
      await d.open(dirLoc, handbook());
      final actions = _Actions((_) => zipLoc);
      d.app.actions = actions;
      await tester.pumpWidget(host(d.app));
      final tab = d.app.workspace.activeTab!;
      final document = d.app.workspace.handleFor(dirLoc)!.document;
      document.updateHeadline(idIntro, 'Intro, unsaved');
      await tester.pump();
      final stored = d.files(dirLoc);

      await tester.tap(saveAsButton);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await settle(tester);

      expect(actions.asked!.format, WebworkDocumentFormat.zipBundle);
      expect(actions.asked!.title, 'handbook');
      expect(actions.saved, [zipLoc]);
      // The source is untouched on disk, at its last saved state.
      expect(d.files(dirLoc), stored);
      expect(d.files(zipLoc).values.join(), contains('Intro, unsaved'));
      // The converted document is open in its place: same model, same tab.
      expect(d.app.workspace.handleFor(dirLoc), isNull);
      expect(identical(d.app.workspace.handleFor(zipLoc)!.document, document),
          isTrue);
      expect(identical(d.app.workspace.activeTab, tab), isTrue);
      expect(tab.documentLocator, zipLoc);
      expect(document.dirty, isFalse);
      // The history came with it: Undo reaches the edit made before.
      final undo = d.app.undoFor(zipLoc)!;
      expect(undo.canUndo, isTrue);
      await d.app.undo(zipLoc);
      expect(document.sections[idIntro]!.headline, 'Intro');
      expect(document.dirty, isTrue);
    });

    testWidgets('WONEQR38-W6: KDBX → bundle asks W13; Cancel writes nothing, '
        'confirming strips the password section', (tester) async {
      wide(tester);
      final d = _Device();
      await d.keys
          .registerOverride(kdbxLoc, const TomKeyMaterial(passphrase: 'v'));
      await d.open(kdbxLoc, handbook(withPassword: true));
      final actions = _Actions((_) => dirLoc);
      d.app.actions = actions;
      await tester.pumpWidget(host(d.app));
      await settle(tester);
      final document = d.app.workspace.handleFor(kdbxLoc)!.document;
      final commits = d.remote.commits.length;

      await tester.tap(saveAsButton);
      await tester.pumpAndSettle();
      expect(selected(tester, WebworkDocumentFormat.folderBundle), isTrue);
      expect(find.byKey(const Key('webwork-save-as-strip')), findsOneWidget);
      await tester.tap(confirm);
      await settle(tester);
      expect(find.byKey(const Key('webwork-strip-warning')), findsOneWidget);
      expect(find.textContaining(dirLoc), findsWidgets);
      expect(find.byKey(const Key('webwork-strip-warning-original')),
          findsOneWidget);
      await tester.tap(find.byKey(const Key('webwork-strip-cancel')));
      await settle(tester);
      expect(actions.result, isNull);
      expect(d.remote.commits.length, commits);
      expect(document.sections.containsKey(idPw), isTrue);
      expect(d.app.workspace.handleFor(kdbxLoc), isNotNull);

      await tester.tap(saveAsButton);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await settle(tester);
      await tester.tap(find.byKey(const Key('webwork-strip-confirm')));
      await settle(tester);
      expect(actions.result, isNotNull);
      // Nothing more to report: W13 already said it.
      expect(find.byKey(const Key('webwork-save-warnings')), findsNothing);
      expect(d.files(dirLoc)['webwork.yaml'], contains(idPw));
      expect(document.sections.containsKey(idPw), isFalse);
      expect(d.app.workspace.handleFor(dirLoc), isNotNull);
      // The KDBX original keeps it.
      final original = await tester.runAsync(() => d.app.lifecycle.open(kdbxLoc));
      expect(original!.document.sections.containsKey(idPw), isTrue);
    });

    testWidgets('WONEQR38-W7: a KDBX target takes the key chosen in W14, and '
        'remembers it only when asked', (tester) async {
      wide(tester);
      final d = _Device();
      await d.open(dirLoc, handbook());
      final actions = _Actions((_) => kdbxLoc);
      d.app.actions = actions;
      await tester.pumpWidget(host(d.app));

      await tester.tap(saveAsButton);
      await tester.pumpAndSettle();
      await tester.tap(format(WebworkDocumentFormat.kdbx));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('webwork-save-as-passphrase')), 'its own');
      await tester.pump();
      await tester.tap(confirm);
      await settle(tester);

      expect(actions.result, isNotNull);
      expect(d.app.workspace.handleFor(kdbxLoc), isNotNull);
      expect((await d.keyStore.loadOverrides()).keys, contains(kdbxLoc));
      final reader = TomKdbxKeyProvider()
        ..registerKeyFor(
            kdbxLoc, const TomKeyMaterial(passphrase: 'its own'));
      final reopened = await tester.runAsync(() => WebworkDocumentStore(
            backends: [MemoryStorage(d.remote)],
            codecs: [WebworkKdbxDocumentCodec(keys: reader)],
          ).open(kdbxLoc));
      expect(reopened!.document.sections.keys, contains(idIntro));
    });

    testWidgets('WONEQR38-W8: an unremembered key is not stored', (tester) async {
      wide(tester);
      final d = _Device();
      await d.open(dirLoc, handbook());
      d.app.actions = _Actions((_) => kdbxLoc);
      await tester.pumpWidget(host(d.app));

      await tester.tap(saveAsButton);
      await tester.pumpAndSettle();
      await tester.tap(format(WebworkDocumentFormat.kdbx));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('webwork-save-as-passphrase')), 'session');
      await tester.tap(find.byKey(const Key('webwork-save-as-remember')));
      await tester.pump();
      await tester.tap(confirm);
      await settle(tester);

      expect(d.app.workspace.handleFor(kdbxLoc), isNotNull);
      expect((await d.keyStore.loadOverrides()).keys, isNot(contains(kdbxLoc)));
      expect(d.provider.hasOverrideFor(kdbxLoc), isTrue,
          reason: 'held for the session');
    });

    testWidgets('WONEQR38-W9: another open document follows, and Undo there '
        'reverts it', (tester) async {
      wide(tester);
      final d = _Device();
      await d.open(dirLoc, handbook());
      await d.open(otherLoc, other());
      final actions = _Actions((_) => zipLoc);
      d.app.actions = actions;
      await tester.pumpWidget(host(d.app));
      final holder = d.app.workspace.handleFor(otherLoc)!.document;

      await tester.longPress(find.descendant(
        of: find.byKey(const Key('webwork-explorer')),
        matching: find.text('Handbook'),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-tree-save-as')));
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await settle(tester);

      expect(holder.root.children.single.ref.encode(),
          'handbook.webwork.zip#$idIntro');
      expect(holder.dirty, isTrue);
      expect(find.byKey(const Key('webwork-save-as-followed')), findsOneWidget);

      await d.app.undo(otherLoc);
      expect(holder.root.children.single.ref.encode(),
          'handbook.webwork#$idIntro');
    });
  });

  group('WONEQR38 refusals', () {
    testWidgets('WONEQR38-W10: the source\'s own locator is refused before '
        'anything is written', (tester) async {
      wide(tester);
      final d = _Device();
      await d.open(dirLoc, handbook());
      d.app.actions = _Actions((_) => dirLoc);
      await tester.pumpWidget(host(d.app));
      final commits = d.remote.commits.length;

      await tester.tap(saveAsButton);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await settle(tester);
      expect(find.byKey(const Key('webwork-save-as-refused')), findsOneWidget);
      expect(d.remote.commits.length, commits);
    });

    testWidgets('WONEQR38-W11: a refused write leaves the document where and '
        'as it was, its relative locators included', (tester) async {
      wide(tester);
      final d = _Device();
      const moved = 'mem:/w/b/sub/handbook.webwork.zip';
      await d.open(
          dirLoc, handbook(external: '../lib/x.webwork#$idOther'));
      // Something is already stored there.
      await d.app.lifecycle.create(moved, handbook());
      d.app.actions = _Actions((_) => moved);
      await tester.pumpWidget(host(d.app));
      final document = d.app.workspace.handleFor(dirLoc)!.document;
      expect(document.dirty, isFalse);

      await tester.tap(saveAsButton);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await settle(tester);
      expect(find.byKey(const Key('webwork-storage-failure')), findsOneWidget);
      expect(find.byKey(const Key('webwork-storage-failure-retry')),
          findsNothing);
      await tester.tap(find.byKey(const Key('webwork-storage-failure-close')));
      await settle(tester);

      expect(d.app.workspace.handleFor(dirLoc), isNotNull);
      expect(document.root.children.last.ref.encode(),
          '../lib/x.webwork#$idOther');
      expect(document.dirty, isFalse);
      expect(d.app.undoFor(dirLoc)!.canUndo, isFalse);
    });

    testWidgets('WONEQR38-W12: a successful move re-relativizes the document\'s '
        'own locators as part of its Save-as entry', (tester) async {
      wide(tester);
      final d = _Device();
      const moved = 'mem:/w/b/sub/handbook.webwork.zip';
      await d.open(
          dirLoc, handbook(external: '../lib/x.webwork#$idOther'));
      d.app.actions = _Actions((_) => moved);
      await tester.pumpWidget(host(d.app));
      final document = d.app.workspace.handleFor(dirLoc)!.document;

      await tester.tap(saveAsButton);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await settle(tester);

      expect(document.root.children.last.ref.encode(),
          '../../lib/x.webwork#$idOther');
      expect(d.files(moved).values.join(), contains('../../lib/x.webwork'));
      expect(document.dirty, isFalse);
      expect(d.app.undoFor(moved)!.manager.nextUndoLabel, webworkSaveAsLabel);
    });
  });

  test('WONEQR38-13: webworkDocumentNameOf strips the Webwork extension', () {
    expect(webworkDocumentNameOf('/w/handbook.webwork'), 'handbook');
    expect(webworkDocumentNameOf('/w/handbook.webwork/'), 'handbook');
    expect(webworkDocumentNameOf('github:o/r/notes.webwork.zip'), 'notes');
    expect(webworkDocumentNameOf('C:\\docs\\v.webwork.kdbx'), 'v');
  });
}
