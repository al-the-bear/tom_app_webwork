/// woneqr41 items 1–3 and 5 — the D4 §4.1/§4.2 dialogs and the W13 strip
/// warning, through their real entry points.
///
/// What these pin:
///
/// - A1 (W10, D4 §4.1): the create dialog collects name → format → location →
///   key. Each format states its consequence; the Location field opens the
///   host's picker with the name and format chosen so far, and Create waits
///   for a place; changing the format clears it. For KDBX the key step offers
///   the default document key or a key of the file's own — passphrase and/or
///   key file from the host's picker — remembered as a per-file override only
///   once the document has landed.
/// - A2 (W11, D4 §4.2): on the open path the key prompt names the file and
///   where it is, says why, and takes a passphrase or a key file chosen
///   through the host's picker; "remember" stores the per-file override.
/// - A3 (W13): the strip warning lists each section by headline and short id,
///   says the manifest records the warning and — from a KDBX original — that
///   the original keeps the sections.
/// - A5 (D10 §4): the primary action reads "Export without passwords", Cancel
///   is the default action, and the dialog says converting back does not
///   recover the sections.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '41000000-0000-4000-9000-000000000001';
const idPwA = '41a00000-0000-4000-9000-0000000000a1';
const idPwB = '41b00000-0000-4000-9000-0000000000b2';

const dirLoc = 'mem:/w/a/handbook.webwork';
const kdbxLoc = 'mem:/w/a/handbook.webwork.kdbx';
const keyFileLoc = '/keys/handbook.key';
final keyFileBytes = Uint8List.fromList(List.generate(64, (i) => i * 3 % 256));

WebworkDocument handbook({bool withPasswords = false}) => WebworkDocument.of(
  rootId: idRoot,
  sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: [
        if (withPasswords) ...const [
          WebworkChild(ref: WebworkRef(sectionId: idPwA)),
          WebworkChild(ref: WebworkRef(sectionId: idPwB)),
        ],
      ],
    ),
    if (withPasswords) ...[
      WebworkSection(
        id: idPwA,
        headline: 'GitHub token',
        type: WebworkSectionType.password,
        content: {'password': TomProtectedValue.of('ghp')},
      ),
      WebworkSection(
        id: idPwB,
        headline: 'Server root',
        type: WebworkSectionType.password,
        content: {'password': TomProtectedValue.of('hunter2')},
      ),
    ],
  ],
);

/// A host: its location picker answers [target], its key-file picker answers
/// [keyFile]. Implements the key-file seam only when [offersKeyFiles].
class _Actions implements WebworkShellActions, WebworkKeyFilePicker {
  String? Function(WebworkCreateRequest request) target;
  final asked = <WebworkCreateRequest>[];
  WebworkKeyFile? keyFile;
  int keyFilePicks = 0;
  final created = <String>[];

  _Actions(this.target);

  Future<String?> pick(
    BuildContext context,
    WebworkCreateRequest request,
  ) async {
    asked.add(request);
    return target(request);
  }

  @override
  Future<WebworkKeyFile?> pickKeyFile(BuildContext context) async {
    keyFilePicks++;
    return keyFile;
  }

  @override
  Future<void> newDocument(BuildContext context) => runWebworkCreate(
    context,
    pickLocator: pick,
    newId: () => idRoot,
    onCreated: (locator) async => created.add(locator),
  );

  @override
  Future<void> openDocument(BuildContext context) async {}

  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) =>
      runWebworkSaveAs(context, locator: locator, pickLocator: pick);

  @override
  Future<void> importICalendar(BuildContext context) async {}

  @override
  Future<void> exportICalendar(BuildContext context) async {}

  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) async {}

  @override
  Future<void> copyWithFormatting(
    BuildContext context, {
    String? sectionId,
  }) async {}
}

class _Device {
  final MemoryRemote remote;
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

  _Device({MemoryRemote? remote, this.kdbx = true})
    : remote = remote ?? MemoryRemote();

  /// A reader holding only [material] for [locator] — whether what was
  /// written opens with exactly that key.
  Future<WebworkOpenDocument> openWith(
    String locator,
    TomKeyMaterial material,
  ) => WebworkDocumentStore(
    backends: [MemoryStorage(remote)],
    codecs: [
      WebworkKdbxDocumentCodec(
        keys: TomKdbxKeyProvider()..registerKeyFor(locator, material),
      ),
    ],
  ).open(locator);
}

/// The shell, plus a button that runs the open flow on [openLocator].
Widget host(WebworkAppState app, {String openLocator = kdbxLoc}) => MaterialApp(
  home: WebworkAppScope(
    state: app,
    child: Scaffold(
      body: Column(
        children: [
          Builder(
            builder: (context) => TextButton(
              key: const Key('q41-open'),
              onPressed: () => runWebworkOpen(
                context,
                pickLocator: (_) async => openLocator,
              ),
              child: const Text('Open'),
            ),
          ),
          const Expanded(child: WebworkShell()),
        ],
      ),
    ),
  ),
);

void wide(WidgetTester tester) {
  tester.view.physicalSize = const Size(1600, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Lets real KDBX work (key derivation, encryption) finish, then settles.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 16; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

BuildContext shellContext(WidgetTester tester) =>
    tester.element(find.byType(WebworkShell));

Finder byKey(String key) => find.byKey(Key(key));

VoidCallback? onPressed(WidgetTester tester, String key) =>
    tester.widget<ButtonStyleButton>(byKey(key)).onPressed;

void main() {
  group('WONEQR41-A1 the W10 create dialog', () {
    testWidgets(
      'WONEQR41-A1-1: each format states its consequence; Location opens '
      'the host picker with the name and format, Create waits for it, and a '
      'format change clears it',
      (tester) async {
        wide(tester);
        final d = _Device();
        final actions = _Actions((r) => 'mem:/w/a/notes${r.format.extension}');
        d.app.actions = actions;
        await tester.pumpWidget(host(d.app));
        unawaited(d.app.actions!.newDocument(shellContext(tester)));
        await tester.pumpAndSettle();

        expect(byKey('webwork-create-dialog'), findsOneWidget);
        for (final f in WebworkDocumentFormat.values) {
          expect(byKey('webwork-create-format-${f.name}'), findsOneWidget);
        }
        expect(
          tester
              .widget<Text>(byKey('webwork-create-consequence-folderBundle'))
              .data,
          'Readable files; no password sections',
        );
        expect(
          tester.widget<Text>(byKey('webwork-create-consequence-kdbx')).data,
          'Encrypted with a key; can hold password sections',
        );
        expect(
          onPressed(tester, 'webwork-create-confirm'),
          isNull,
          reason: 'no place chosen yet',
        );

        await tester.enterText(byKey('webwork-create-title'), 'Notes');
        await tester.tap(byKey('webwork-create-location'));
        await tester.pumpAndSettle();
        expect(actions.asked.single.title, 'Notes');
        expect(actions.asked.single.format, WebworkDocumentFormat.folderBundle);
        expect(
          tester.widget<Text>(byKey('webwork-create-location-value')).data,
          'mem:/w/a/notes.webwork',
        );
        expect(onPressed(tester, 'webwork-create-confirm'), isNotNull);

        await tester.tap(byKey('webwork-create-format-zipBundle'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(byKey('webwork-create-location-value')).data,
          'Not chosen yet',
          reason: 'a place carries its format\'s extension',
        );
        expect(onPressed(tester, 'webwork-create-confirm'), isNull);

        await tester.tap(byKey('webwork-create-location'));
        await tester.pumpAndSettle();
        await tester.tap(byKey('webwork-create-confirm'));
        await settle(tester);
        expect(actions.created, ['mem:/w/a/notes.webwork.zip']);
        expect(d.app.workspace.documents.keys, ['mem:/w/a/notes.webwork.zip']);
      },
    );

    testWidgets(
      'WONEQR41-A1-2: a KDBX document with a key of its own is written under '
      'it, and "remember" keeps it as a per-file override',
      (tester) async {
        wide(tester);
        final d = _Device();
        final actions = _Actions((_) => kdbxLoc);
        d.app.actions = actions;
        await tester.pumpWidget(host(d.app));
        unawaited(d.app.actions!.newDocument(shellContext(tester)));
        await tester.pumpAndSettle();

        expect(
          byKey('webwork-create-key-own'),
          findsNothing,
          reason: 'no key step for a plaintext format',
        );
        await tester.tap(byKey('webwork-create-format-kdbx'));
        await tester.pumpAndSettle();
        // No default document key: the file's own is the only choice, and
        // Create waits for it.
        expect(
          tester
              .widget<RadioListTile<bool>>(byKey('webwork-create-key-default'))
              .enabled,
          isFalse,
        );
        await tester.tap(byKey('webwork-create-location'));
        await tester.pumpAndSettle();
        expect(onPressed(tester, 'webwork-create-confirm'), isNull);
        await tester.enterText(byKey('webwork-create-passphrase'), 'its own');
        await tester.pump();
        expect(onPressed(tester, 'webwork-create-confirm'), isNotNull);
        expect(
          tester
              .widget<CheckboxListTile>(byKey('webwork-create-remember'))
              .value,
          isTrue,
        );
        await tester.tap(byKey('webwork-create-confirm'));
        await settle(tester);

        expect(d.app.workspace.documents.keys, [kdbxLoc]);
        expect(
          find.byKey(const Key('webwork-key-passphrase')),
          findsNothing,
          reason: 'the key step answered; no W11 prompt follows',
        );
        final stored = await d.keyStore.loadOverrides();
        expect(stored[kdbxLoc]?.passphrase, 'its own');
        final reopened = await tester.runAsync(
          () => d.openWith(
            kdbxLoc,
            const TomKeyMaterial(passphrase: 'its own'),
          ),
        );
        expect(reopened!.document.rootId, idRoot);
      },
    );

    testWidgets(
      'WONEQR41-A1-3: the default document key is preselected when one is '
      'set, and choosing it stores no override',
      (tester) async {
        wide(tester);
        final d = _Device();
        await d.keys.setDefaultKey(
          const TomKeyMaterial(passphrase: 'dflt'),
        );
        d.app.actions = _Actions((_) => kdbxLoc);
        await tester.pumpWidget(host(d.app));
        unawaited(d.app.actions!.newDocument(shellContext(tester)));
        await tester.pumpAndSettle();
        await tester.tap(byKey('webwork-create-format-kdbx'));
        await tester.pumpAndSettle();
        expect(
          byKey('webwork-create-passphrase'),
          findsNothing,
          reason: 'the default key is chosen',
        );
        await tester.tap(byKey('webwork-create-location'));
        await tester.pumpAndSettle();
        await tester.tap(byKey('webwork-create-confirm'));
        await settle(tester);

        expect(d.app.workspace.documents.keys, [kdbxLoc]);
        expect(await d.keyStore.loadOverrides(), isEmpty);
        final reopened = await tester.runAsync(
          () =>
              d.openWith(kdbxLoc, const TomKeyMaterial(passphrase: 'dflt')),
        );
        expect(reopened, isNotNull);
      },
    );

    testWidgets(
      'WONEQR41-A1-4: a key file from the host\'s picker keys the new '
      'document, and the override remembers where the file is',
      (tester) async {
        wide(tester);
        final d = _Device();
        final actions = _Actions((_) => kdbxLoc)
          ..keyFile = WebworkKeyFile(locator: keyFileLoc, bytes: keyFileBytes);
        d.app.actions = actions;
        await tester.pumpWidget(host(d.app));
        unawaited(d.app.actions!.newDocument(shellContext(tester)));
        await tester.pumpAndSettle();
        await tester.tap(byKey('webwork-create-format-kdbx'));
        await tester.pumpAndSettle();
        await tester.tap(byKey('webwork-create-location'));
        await tester.pumpAndSettle();

        expect(
          tester.widget<Text>(byKey('webwork-create-keyfile-name')).data,
          'none',
        );
        await tester.tap(byKey('webwork-create-keyfile'));
        await tester.pumpAndSettle();
        expect(actions.keyFilePicks, 1);
        expect(
          tester.widget<Text>(byKey('webwork-create-keyfile-name')).data,
          'handbook.key',
        );
        await tester.tap(byKey('webwork-create-confirm'));
        await settle(tester);

        expect(d.app.workspace.documents.keys, [kdbxLoc]);
        final stored = (await d.keyStore.loadOverrides())[kdbxLoc]!;
        expect(stored.keyFileLocator, keyFileLoc);
        expect(stored.passphrase, isNull);
        final reopened = await tester.runAsync(
          () => d.openWith(
            kdbxLoc,
            TomKeyMaterial(keyFileBytes: keyFileBytes),
          ),
        );
        expect(reopened, isNotNull);
      },
    );

    testWidgets(
      'WONEQR41-A1-5: a root with no KDBX codec offers no KDBX format, and '
      'a cancelled picker leaves the field empty',
      (tester) async {
        wide(tester);
        final d = _Device(kdbx: false);
        final actions = _Actions((_) => null);
        d.app.actions = actions;
        await tester.pumpWidget(host(d.app));
        unawaited(d.app.actions!.newDocument(shellContext(tester)));
        await tester.pumpAndSettle();
        expect(byKey('webwork-create-format-kdbx'), findsNothing);
        expect(byKey('webwork-create-format-zipBundle'), findsOneWidget);
        await tester.tap(byKey('webwork-create-location'));
        await tester.pumpAndSettle();
        expect(actions.asked, hasLength(1));
        expect(
          tester.widget<Text>(byKey('webwork-create-location-value')).data,
          'Not chosen yet',
        );
        expect(onPressed(tester, 'webwork-create-confirm'), isNull);
        await tester.tap(byKey('webwork-create-cancel'));
        await tester.pumpAndSettle();
        expect(d.app.workspace.documents, isEmpty);
      },
    );
  });

  group('WONEQR41-A2 the W11 key prompt on the open path', () {
    /// A vault at [kdbxLoc] written under [material] by another device.
    Future<MemoryRemote> vault(TomKeyMaterial material) async {
      final writer = _Device();
      await writer.keys.registerOverride(kdbxLoc, material, remember: false);
      await writer.app.lifecycle.create(kdbxLoc, handbook());
      return writer.remote;
    }

    testWidgets(
      'WONEQR41-A2-1: the prompt names the file, where it is and why; a '
      'passphrase opens it and "remember" stores the override',
      (tester) async {
        wide(tester);
        final remote = await tester.runAsync(
          () => vault(const TomKeyMaterial(passphrase: 'right')),
        );
        final d = _Device(remote: remote);
        await tester.pumpWidget(host(d.app));
        await tester.tap(byKey('q41-open'));
        await settle(tester);

        expect(byKey('webwork-key-dialog'), findsOneWidget);
        expect(find.text('Key required'), findsOneWidget);
        expect(
          tester.widget<Text>(byKey('webwork-key-document')).data,
          'handbook.webwork.kdbx',
        );
        expect(tester.widget<Text>(byKey('webwork-key-locator')).data, kdbxLoc);
        expect(
          tester.widget<Text>(byKey('webwork-key-reason')).data,
          isNotEmpty,
        );
        expect(
          byKey('webwork-key-keyfile'),
          findsNothing,
          reason: 'this host offers no key-file picker',
        );

        // Nothing entered: Unlock submits nothing.
        await tester.tap(byKey('webwork-key-confirm'));
        await tester.pumpAndSettle();
        expect(byKey('webwork-key-dialog'), findsOneWidget);

        await tester.enterText(byKey('webwork-key-passphrase'), 'right');
        await tester.tap(byKey('webwork-key-confirm'));
        await settle(tester);
        expect(byKey('webwork-key-dialog'), findsNothing);
        expect(d.app.workspace.documents.keys, [kdbxLoc]);
        expect(
          (await d.keyStore.loadOverrides())[kdbxLoc]?.passphrase,
          'right',
        );
      },
    );

    testWidgets(
      'WONEQR41-A2-2: a key file chosen through the host\'s picker opens a '
      'file keyed by one',
      (tester) async {
        wide(tester);
        final remote = await tester.runAsync(
          () => vault(TomKeyMaterial(keyFileBytes: keyFileBytes)),
        );
        final d = _Device(remote: remote);
        final actions = _Actions((_) => null)
          ..keyFile = WebworkKeyFile(locator: keyFileLoc, bytes: keyFileBytes);
        d.app.actions = actions;
        await tester.pumpWidget(host(d.app));
        await tester.tap(byKey('q41-open'));
        await settle(tester);

        expect(
          tester.widget<Text>(byKey('webwork-key-keyfile-name')).data,
          'none',
        );
        await tester.tap(byKey('webwork-key-keyfile'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(byKey('webwork-key-keyfile-name')).data,
          'handbook.key',
        );
        await tester.tap(byKey('webwork-key-remember'));
        await tester.pump();
        await tester.tap(byKey('webwork-key-confirm'));
        await settle(tester);

        expect(d.app.workspace.documents.keys, [kdbxLoc]);
        expect(
          await d.keyStore.loadOverrides(),
          isEmpty,
          reason: '"remember" was cleared',
        );
        expect(
          d.provider.hasOverrideFor(kdbxLoc),
          isTrue,
          reason: 'held for the session',
        );
      },
    );

    testWidgets('WONEQR41-A2-3: a cleared key file is not submitted', (
      tester,
    ) async {
      wide(tester);
      final remote = await tester.runAsync(
        () => vault(const TomKeyMaterial(passphrase: 'right')),
      );
      final d = _Device(remote: remote);
      d.app.actions = _Actions((_) => null)
        ..keyFile = WebworkKeyFile(locator: keyFileLoc, bytes: keyFileBytes);
      await tester.pumpWidget(host(d.app));
      await tester.tap(byKey('q41-open'));
      await settle(tester);
      await tester.tap(byKey('webwork-key-keyfile'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('webwork-key-keyfile-clear'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(byKey('webwork-key-keyfile-name')).data,
        'none',
      );
      await tester.enterText(byKey('webwork-key-passphrase'), 'right');
      await tester.tap(byKey('webwork-key-confirm'));
      await settle(tester);
      expect(d.app.workspace.documents.keys, [kdbxLoc]);
      final stored = (await d.keyStore.loadOverrides())[kdbxLoc]!;
      expect(stored.keyFileLocator, isNull);
    });
  });

  group('WONEQR41-A3 the W13 strip warning\'s content', () {
    testWidgets(
      'WONEQR41-A3-1: a Save as from KDBX lists every section by headline '
      'and short id, and says the manifest records it and the KDBX original '
      'keeps them',
      (tester) async {
        wide(tester);
        final d = _Device();
        await d.keys.registerOverride(
          kdbxLoc,
          const TomKeyMaterial(passphrase: 'v'),
        );
        await tester.runAsync(() async {
          await d.app.lifecycle.create(kdbxLoc, handbook(withPasswords: true));
          d.app.workspace.openDocument(await d.app.lifecycle.open(kdbxLoc));
        });
        d.app.actions = _Actions((_) => dirLoc);
        await tester.pumpWidget(host(d.app));
        await settle(tester);

        unawaited(
          d.app.actions!.saveDocumentAs(shellContext(tester), locator: kdbxLoc),
        );
        await tester.pumpAndSettle();
        await tester.tap(byKey('webwork-save-as-confirm'));
        await settle(tester);

        final dialog = byKey('webwork-strip-warning');
        expect(dialog, findsOneWidget);
        for (final (id, headline) in [
          (idPwA, 'GitHub token'),
          (idPwB, 'Server root'),
        ]) {
          final row = byKey('webwork-strip-section-$id');
          expect(row, findsOneWidget);
          expect(
            find.descendant(of: row, matching: find.textContaining(headline)),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: row,
              matching: find.text('…--${tomShortId(id)}'),
            ),
            findsOneWidget,
          );
        }
        expect(
          find.descendant(of: dialog, matching: find.textContaining(dirLoc)),
          findsOneWidget,
        );
        expect(
          tester.widget<Text>(byKey('webwork-strip-warning-manifest')).data,
          contains('recorded in the manifest'),
        );
        expect(
          tester.widget<Text>(byKey('webwork-strip-warning-original')).data,
          'The KDBX original keeps them.',
        );
        await tester.tap(byKey('webwork-strip-cancel'));
        await settle(tester);
      },
    );

    testWidgets(
      'WONEQR41-A3-2: a plaintext save claims no KDBX original, and still '
      'says the manifest records it',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showWebworkStripWarning(
                    context,
                    webworkStrippedSections(handbook(withPasswords: true)),
                    target: dirLoc,
                  ),
                  child: const Text('go'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('go'));
        await tester.pumpAndSettle();
        expect(byKey('webwork-strip-section-$idPwA'), findsOneWidget);
        expect(byKey('webwork-strip-section-$idPwB'), findsOneWidget);
        expect(byKey('webwork-strip-warning-original'), findsNothing);
        expect(byKey('webwork-strip-warning-manifest'), findsOneWidget);
      },
    );
  });

  group('WONEQR41-A5 the D10 §4 strip actions', () {
    Future<List<bool>> launch(WidgetTester tester) async {
      final answers = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => answers.add(
                  await showWebworkStripWarning(
                    context,
                    const [
                      WebworkStrippedSection(
                        id: idPwA,
                        headline: 'GitHub token',
                      ),
                    ],
                    target: dirLoc,
                    originalKeepsThem: true,
                  ),
                ),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      return answers;
    }

    testWidgets(
      'WONEQR41-A5-1: the primary action reads "Export without passwords", '
      'the dialog says converting back does not recover them, and lists '
      'the short id',
      (tester) async {
        final answers = await launch(tester);
        expect(
          find.descendant(
            of: byKey('webwork-strip-confirm'),
            matching: find.text('Export without passwords'),
          ),
          findsOneWidget,
        );
        expect(
          tester.widget<Text>(byKey('webwork-strip-warning-irreversible')).data,
          contains('cannot be undone by converting back'),
        );
        expect(find.text('…--${tomShortId(idPwA)}'), findsOneWidget);
        await tester.tap(byKey('webwork-strip-confirm'));
        await tester.pumpAndSettle();
        expect(answers, [true]);
      },
    );

    testWidgets(
      'WONEQR41-A5-2: Cancel is the default action — it has the focus, '
      'Enter cancels, and so does Escape',
      (tester) async {
        final answers = await launch(tester);
        final cancel = tester.widget<TextButton>(byKey('webwork-strip-cancel'));
        expect(cancel.autofocus, isTrue);
        expect(
          Focus.of(
            tester.element(
              find.descendant(
                of: byKey('webwork-strip-cancel'),
                matching: find.text('Cancel'),
              ),
            ),
          ).hasFocus,
          isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(byKey('webwork-strip-warning'), findsNothing);
        expect(answers, [false]);

        await tester.tap(find.text('go'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(answers, [false, false]);
      },
    );
  });
}
