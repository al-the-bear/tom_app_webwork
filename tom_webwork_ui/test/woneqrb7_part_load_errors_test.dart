/// woneqrb7 — the shell shows the parts a document could not read, marks the
/// missing slot, and reports a broken root as a failed open (D33 §2.5, D1
/// §5.3, D4 §4.2 / §6.1).
///
/// A real bundle and a real KDBX container are written through the lifecycle,
/// hand-broken in the remote — a tab in a block scalar's indentation — and
/// opened again. What these pin:
///
/// - opening a container with a broken non-root part shows one notice naming
///   the part, its line and the cause, logged as `document.part.unreadable`,
///   and shows it again on the next open;
/// - the Explorer row for the slot carries the "could not be read" icon with
///   the line and cause in its tooltip, and the frame marker says the same;
/// - a broken root fails the open, and the dialog names the container and
///   the line;
/// - the W14 Save-as dialog says the part cannot be carried.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'b7000000-0000-4000-8000-000000000001';
const idScript = 'b7000000-0000-4000-8000-000000000002';
const idOther = 'b7000000-0000-4000-8000-000000000003';

const dirLoc = 'mem:/w/a/handbook.webwork';
const kdbxLoc = 'mem:/w/a/handbook.webwork.kdbx';
const cleanLoc = 'mem:/w/a/clean.webwork';
const passphrase = 'woneqrb7';

const broken = '  source: |\n    a();\n\tb();\n';
const sound = '  source: |\n    a();\n';

WebworkSection script(String id, String headline,
        {List<WebworkChild> children = const []}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.script,
      children: children,
      content: const {'language': 'dart', 'source': 'a();\n'},
    );

/// Root (a script, so its part has a block scalar) ▸ Script, Notes.
WebworkDocument fixture() => WebworkDocument.of(rootId: idRoot, sections: [
      script(idRoot, 'Root', children: const [
        WebworkChild(ref: WebworkRef(sectionId: idScript)),
        WebworkChild(ref: WebworkRef(sectionId: idOther)),
      ]),
      script(idScript, 'Script'),
      WebworkSection(
        id: idOther,
        headline: 'Notes',
        type: WebworkSectionType.text,
        content: const {'text': 'untouched'},
      ),
    ]);

int lineOfTab(String text) =>
    text.split('\n').indexWhere((l) => l.startsWith('\t')) + 1;

class _Device {
  final remote = MemoryRemote();
  final provider = TomKdbxKeyProvider()
    ..registerKeyFor(kdbxLoc, const TomKeyMaterial(passphrase: passphrase));
  final log = TomInMemoryDiagnostics();
  final kdbxStore = WebworkKdbxStore();
  late final keys =
      WebworkKeyController(provider: provider, store: TomInMemoryKeyStore());
  late final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [MemoryStorage(remote)],
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(keys: provider, store: kdbxStore),
      ],
    ),
    keys: keys,
    diagnostics: log,
  );

  /// Writes [doc] to [locator] and hand-breaks the part holding [sectionId]:
  /// returns the part's name as the container knows it and the tab's line.
  Future<({String part, int line})> writeBroken(
    String locator,
    WebworkDocument doc,
    String sectionId,
  ) async {
    await app.lifecycle.create(locator, doc);
    if (locator.endsWith('.kdbx')) {
      final bytes = remote.snapshot(locator)[TomChangeset.containerPath]!;
      final file = await kdbxStore.format.read(
        bytes,
        Credentials(ProtectedValue.fromString(passphrase)),
      );
      final entry = file.body.rootGroup.entries.singleWhere(
          (e) => tomCanonicalFromKdbxUuid(e.uuid) == sectionId);
      final handBroken = entry
          .getString(WebworkKdbxStore.keyContent)!
          .getText()!
          .replaceFirst(sound, broken);
      entry.setString(WebworkKdbxStore.keyContent, PlainValue(handBroken));
      remote.apply(
          locator, TomChangeset.singleFile(await file.save()), 'broken');
      return (part: sectionId, line: lineOfTab(handBroken));
    }
    final files = remote.snapshot(locator);
    final manifest = utf8.decode(files['webwork.yaml']!);
    final part = RegExp('$sectionId: (\\S+)').firstMatch(manifest)!.group(1)!;
    final handBroken = utf8.decode(files[part]!).replaceFirst(sound, broken);
    remote.apply(
      locator,
      TomChangeset(
          writes: {part: Uint8List.fromList(utf8.encode(handBroken))}),
      'broken',
    );
    return (part: part, line: lineOfTab(handBroken));
  }

  List<TomDiagnosticEvent> get unreadable =>
      log.events.where((e) => e.operation == 'document.part.unreadable').toList();
}

Widget shell(WebworkAppState app) => MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

Widget panel(WebworkAppState app, Widget child) => MaterialApp(
      home: WebworkAppScope(state: app, child: Scaffold(body: child)),
    );

void wide(WidgetTester tester) {
  tester.view.physicalSize = const Size(1600, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Lets real storage and KDBX work finish, then settles.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

/// Opens [locator] into the workspace, as the open command does once it has
/// a locator.
Future<void> _open(WidgetTester tester, _Device d, String locator) async {
  await tester.runAsync(() async {
    d.app.workspace.openDocument(await d.app.lifecycle.open(locator));
  });
  await settle(tester);
}

Finder notice() => find.byKey(const Key('webwork-app-notice'));

String tooltipOf(WidgetTester tester, Finder child) => tester
    .widget<Tooltip>(find.ancestor(of: child, matching: find.byType(Tooltip)))
    .message!;

void main() {
  for (final (name, locator) in [('bundle', dirLoc), ('KDBX', kdbxLoc)]) {
    testWidgets(
        'WONEQRB7-W1 $name: a broken non-root part is a notice naming part, '
        'line and cause, on every open [1005]', (tester) async {
      wide(tester);
      final d = _Device();
      addTearDown(d.app.dispose);
      final b = await tester.runAsync(
          () => d.writeBroken(locator, fixture(), idScript));
      final (:part, :line) = b!;
      await tester.pumpWidget(shell(d.app));

      await _open(tester, d, locator);

      expect(notice(), findsOneWidget);
      final shown = tester
          .widget<Text>(find.descendant(
              of: notice(), matching: find.byType(Text)))
          .data!;
      expect(shown, startsWith('A part of "$locator" could not be read'));
      expect(shown, contains('$part, line $line: '
          '${WebworkBlockScalarTabException.cause}'));
      expect(shown, contains('fix the part and reopen the document'));
      expect(d.app.notices, isEmpty, reason: 'shown, so consumed');
      final event = d.unreadable.single;
      expect(event.level, TomDiagnosticLevel.warn);
      expect(event.fields['locator'], locator);
      expect(event.fields['parts'], [
        {'section': idScript, 'line': line},
      ]);
      if (locator == dirLoc) {
        expect(event.fields.toString(), isNot(contains(part)),
            reason: 'the log names the section, not the file (D3 §7.1)');
      }
      expect(d.app.workspace.documents[locator]!.sections[idOther], isNotNull,
          reason: 'the rest of the document is open');

      // Every open: closed and opened again, it says it again.
      ScaffoldMessenger.of(tester.element(find.byType(WebworkShell)))
          .clearSnackBars();
      await tester.pumpAndSettle();
      d.app.workspace.closeDocument(locator);
      await tester.pump();
      await _open(tester, d, locator);
      expect(notice(), findsOneWidget);
      expect(d.unreadable, hasLength(2));
    });

    testWidgets(
        'WONEQRB7-W2 $name: the Explorer marks the slot "could not be read" '
        'with line and cause in its tooltip; the frame says the same [1005]',
        (tester) async {
      wide(tester);
      final d = _Device();
      addTearDown(d.app.dispose);
      final b = await tester.runAsync(
          () => d.writeBroken(locator, fixture(), idScript));
      final (:part, :line) = b!;
      await tester.runAsync(() async {
        d.app.workspace.openDocument(await d.app.lifecycle.open(locator));
      });

      await tester.pumpWidget(panel(d.app, const WebworkExplorerPanel()));
      await settle(tester);

      final marker = find.byKey(Key('webwork-tree-unreadable-$idScript'));
      expect(marker, findsOneWidget);
      expect(tester.widget<Icon>(marker).icon, Icons.error_outline);
      expect(find.text('(section could not be read: #$idScript)'),
          findsOneWidget);
      final why = tooltipOf(tester, marker);
      expect(why, contains('$part, line $line: '
          '${WebworkBlockScalarTabException.cause}'));
      expect(why, contains('reopen the document'));
      // The ordinary unresolved marker is not what this is.
      expect(
        find.descendant(
            of: find.byKey(Key('webwork-tree-row-$idScript')),
            matching: find.byIcon(Icons.link_off)),
        findsNothing,
      );
      final node = const WebworkTreeBuilder()
          .build(d.app.workspace.documents[locator]!)!
          .children
          .first;
      expect(node.unresolved, isTrue);
      expect(node.unresolvedReason, WebworkUnresolvedReason.unreadablePart);
      expect(node.unresolvedMessage, why);

      // The section frame.
      final scope =
          d.app.renderScopeFor(d.app.workspace.documents[locator]!);
      await tester.pumpWidget(panel(
        d.app,
        SingleChildScrollView(
          child: WebworkEmbedView(refString: '#$idScript', scope: scope, depth: 1),
        ),
      ));
      await tester.pumpAndSettle();
      final frame =
          find.byKey(const Key('webwork-embed-unresolved-unreadablePart'));
      expect(frame, findsOneWidget);
      expect(find.textContaining('section could not be read: #$idScript'),
          findsOneWidget);
      expect(tooltipOf(tester, frame), contains('line $line'));
      expect(find.byKey(const Key('webwork-embed-retry')), findsNothing,
          reason: 'mended on disk and reopened; nothing to retry');
    });

    testWidgets(
        'WONEQRB7-W3 $name: a broken root fails the open, and the dialog '
        'names the container and the line [1005]', (tester) async {
      wide(tester);
      final d = _Device();
      addTearDown(d.app.dispose);
      final b =
          await tester.runAsync(() => d.writeBroken(locator, fixture(), idRoot));
      final (:part, :line) = b!;
      await tester.pumpWidget(shell(d.app));

      final context = tester.element(find.byType(WebworkShell));
      // ignore: unawaited_futures
      runWebworkOpen(context, pickLocator: (_) async => locator);
      await settle(tester);

      final failure = find.byKey(const Key('webwork-storage-failure'));
      expect(failure, findsOneWidget);
      expect(find.text('The document could not be opened'), findsOneWidget);
      final why = tester
          .widget<Text>(find.byKey(const Key('webwork-storage-failure-why')))
          .data!;
      expect(why, contains('the root section $idRoot could not be read: '
          '$part, line $line: ${WebworkBlockScalarTabException.cause}'));
      expect(why, contains('in $locator'));
      expect(
        tester
            .widget<Text>(
                find.byKey(const Key('webwork-storage-failure-where')))
            .data,
        locator,
      );
      expect(find.byKey(const Key('webwork-storage-failure-retry')),
          findsNothing,
          reason: 'a fact about the file, not the moment');
      expect(d.app.workspace.documents, isEmpty);
      expect(
        d.log.events.singleWhere((e) => e.operation == 'document.open.failed')
            .fields['error'],
        'WebworkFormatException',
      );
      expect(d.unreadable, isEmpty, reason: 'nothing opened to report');

      await tester.tap(find.byKey(const Key('webwork-storage-failure-close')));
      await tester.pumpAndSettle();
      expect(failure, findsNothing);
    });
  }

  testWidgets(
      'WONEQRB7-W4: the W14 Save-as dialog says a part that could not be '
      'read is not carried, and nothing of it for a whole document [1005]',
      (tester) async {
    wide(tester);
    final d = _Device();
    addTearDown(d.app.dispose);
    await tester.runAsync(() async {
      await d.writeBroken(dirLoc, fixture(), idScript);
      await d.app.lifecycle.create(cleanLoc, fixture());
      d.app.workspace.openDocument(await d.app.lifecycle.open(dirLoc));
      d.app.workspace.openDocument(await d.app.lifecycle.open(cleanLoc));
    });
    await tester.pumpWidget(shell(d.app));
    await settle(tester);
    expect(d.app.workspace.documents[dirLoc]!.partLoadErrors, hasLength(1));

    final context = tester.element(find.byType(WebworkShell));
    // ignore: unawaited_futures
    runWebworkSaveAs(context,
        locator: dirLoc, pickLocator: (_, _) async => null);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-save-as-dialog')), findsOneWidget);
    final line = find.byKey(const Key('webwork-save-as-unreadable'));
    expect(line, findsOneWidget);
    expect(
      tester.widget<Text>(line).data,
      '⚠ One part of this document could not be read, and the copy cannot '
      'carry it: its section will not be in the copy. The original keeps the '
      'part as it is.',
    );
    await tester.tap(find.byKey(const Key('webwork-save-as-cancel')));
    await tester.pumpAndSettle();

    // ignore: unawaited_futures
    runWebworkSaveAs(context,
        locator: cleanLoc, pickLocator: (_, _) async => null);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-save-as-dialog')), findsOneWidget);
    expect(find.byKey(const Key('webwork-save-as-unreadable')), findsNothing);
    await tester.tap(find.byKey(const Key('webwork-save-as-cancel')));
    await tester.pumpAndSettle();
  });
}
