/// woneprp12 — the D28 §8 sync surface and the D5 §5 merge view, widget half.
///
/// The controller tests (`woneprp12_sync_controller_test.dart`) prove what the
/// numbers say; these prove what the *user* is told and what happens when they
/// act on it. The two are worth separating because the failures differ in kind:
/// a wrong rollup is a lie, whereas a wrong widget is a lie the user cannot
/// even reach.
///
/// The merge tests deliberately drive the real dialog rather than call
/// `_confirm` — the whole claim of D28 §8 ("adds no new conflict UI") is that a
/// conflict travels *through* the shell into one view, and a test that skips the
/// route cannot see the route break.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idIntro = '00000000-0000-4000-8000-000000000002';
const idSecret = '00000000-0000-4000-8000-000000000003';
const locA = 'mem:/library/a.webwork';
const locB = 'mem:/library/b.webwork';

/// Two **encrypted** containers, because the key flow is only about those:
/// constraint 7 gives every `.webwork.kdbx` file its own key, and two of them
/// is the smallest workspace in which "one prompt per container" differs
/// observably from "one prompt".
const locVault = 'mem:/library/vault.webwork.kdbx';
const locNotes = 'mem:/library/notes.webwork.kdbx';

/// The sentence the W11 prompt shows above the passphrase field.
const keyReason = 'the default key was rejected';

// ── Fixtures ───────────────────────────────────────────────────────────────

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
    id: idRoot, headline: 'Root', type: WebworkSectionType.container),
    WebworkSection(
      id: idIntro,
      headline: 'Intro',
      type: WebworkSectionType.text,
      content: {'text': 'live'},
    ),
  ]);
  return d;
}

/// A handle for a document that already exists on the remote — see the same
/// helper in `woneprp12_sync_controller_test.dart` for why the `head` matters.
WebworkOpenDocument opened(String locator, [WebworkDocument? document]) =>
    WebworkOpenDocument(
        locator: locator, document: document ?? doc(), head: 'h0');

/// Dirties an open document through the D2 §2.3 mutation API, which is the one
/// route from an edit to the sync indicator.
void edit(WebworkOpenDocument open, String headline) =>
    open.document.updateHeadline(idRoot, headline);

WebworkSection text(String id, String headline, String body) => WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      content: {'text': body},
    );

TomMergeConflict<WebworkSection> conflict({
  String sectionId = idIntro,
  WebworkSection? base,
  WebworkSection? ours,
  WebworkSection? theirs,
}) =>
    TomMergeConflict<WebworkSection>(
      key: sectionId,
      base: base,
      ours: ours ?? text(sectionId, 'Intro', 'ours'),
      theirs: theirs ?? text(sectionId, 'Intro', 'theirs'),
      chosen: theirs ?? text(sectionId, 'Intro', 'theirs'),
    );

/// A backend that is reachable for nothing — enough to prove a cycle ran.
class _DeadStorage extends TomStorage {
  @override
  bool handles(String locator) => locator.startsWith('mem:');

  @override
  Future<List<TomStorageEntry>> list(String locator) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<Uint8List> readBytes(String locator) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<TomBundleMedium> readBundle(String locator) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<String> commit(String locator, TomChangeset changeset,
          {String? expectedHead, String? message, TomCommitProgressSink? onProgress}) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<void> delete(String locator) async {}

  @override
  Future<String?> headOf(String locator) async =>
      throw TomStorageException(locator, 'unreachable');
}

/// A backend whose containers are encrypted and whose keys we do not have —
/// the D28 §9 constraint-7 state.
///
/// Injected where `WONEPRP13-6..10` inject it, at the storage read, so the
/// exception travels the route the shell actually sees: the real
/// [WebworkKdbxDocumentCodec] asking for the bytes, the engine catching
/// [TomKeyRequiredException] ahead of every other transport verdict, and
/// the flag reaching the indicator. (Whether the *real* codec raises it from a
/// *real* encrypted container is a different question, and woneprpb42's.)
///
/// Once the W11 prompt registers an override the container stops being
/// key-blocked and becomes merely unreachable. That is the point rather than a
/// shortcut: these tests are about the prompt walk, and "the key block was
/// released and an ordinary transport failure took its place" is the smallest
/// post-unlock state that still proves the release — nothing else in the
/// system clears `keyRequiredReason`.
class _KeyBlockedStorage extends TomStorage {
  /// Consulted rather than a private flag: the W11 dialog registers the key
  /// with *this* provider, so asking it is what ties the test's notion of
  /// "unlocked" to the thing the user actually did.
  final TomKdbxKeyProvider keys;

  _KeyBlockedStorage(this.keys);

  @override
  bool handles(String locator) => locator.startsWith('mem:');

  /// A remote that exists and has moved on, so every cycle reaches the pull.
  /// Without that the container would never be opened and no key ever asked
  /// for — the cycle would report `clean` over a file it never touched.
  @override
  Future<String?> headOf(String locator) async => 'h1';

  Object _refusal(String locator) => keys.hasOverrideFor(locator)
      ? TomStorageException(locator, 'unreachable')
      : TomKeyRequiredException(locator, keyReason);

  @override
  Future<Uint8List> readBytes(String locator) async => throw _refusal(locator);

  @override
  Future<TomBundleMedium> readBundle(String locator) async =>
      throw _refusal(locator);

  @override
  Future<List<TomStorageEntry>> list(String locator) async =>
      throw _refusal(locator);

  @override
  Future<String> commit(String locator, TomChangeset changeset,
          {String? expectedHead, String? message, TomCommitProgressSink? onProgress}) async =>
      throw _refusal(locator);

  @override
  Future<void> delete(String locator) async {}
}

/// Builds an app state, with a sync loop unless [syncing] is false.
///
/// `persistSettings` is injectable because "the write was refused" is a state
/// the panel renders and the only way to reach it in a test is to refuse.
///
/// `keyBlocked` swaps the unreachable backend for an encrypted one we hold no
/// key to, and registers the KDBX codec so the format resolves — the same
/// composition-root decision a real build makes, made here for one test group.
WebworkAppState buildState({
  bool syncing = true,
  bool keyBlocked = false,
  Future<bool> Function(WebworkSyncSettings)? persistSettings,
}) {
  // Held by name: the controller is typed on the kdbx-free port, and the
  // storage double and the codec below need the KDBX binding itself.
  final provider = TomKdbxKeyProvider();
  final keys = WebworkKeyController(
    provider: provider,
    store: TomInMemoryKeyStore(),
  );
  final documentStore = WebworkDocumentStore(
    backends: [keyBlocked ? _KeyBlockedStorage(provider) : _DeadStorage()],
    codecs: keyBlocked
        ? [
            const WebworkBundleDocumentCodec(),
            WebworkKdbxDocumentCodec(keys: provider),
          ]
        : const [],
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    sync: syncing
        ? WebworkSyncController(
            scheduler: TomSyncScheduler(),
            journal: TomMemoryCommitJournal(),
            // The store belongs to the controller, not the scheduler: the
            // scheduler drives collaboration sidecars too (D28 §9) and those
            // have no document store to be built from, so it asks each unit for
            // its own backend.
            documentStore: documentStore,
            persistSettings: persistSettings,
          )
        : WebworkSyncController.unsynced(
            documentStore: documentStore,
            persistSettings: persistSettings,
          ),
  );
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

/// Hosts one widget under an app scope, for the surfaces the shell only shows
/// in a layout this test does not need to reproduce.
Widget hostWidget(WebworkAppState state, Widget child) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: Scaffold(body: SafeArea(child: child)),
      ),
    );

/// Opens [locator] and flags [conflicts] on it, the way a lost CAS race does.
void flagConflicts(
  WebworkAppState state,
  String locator,
  List<TomMergeConflict<WebworkSection>> conflicts, {
  WebworkDocument? document,
}) {
  state.workspace.openDocument(opened(locator, document));
  state.sync.recordConflicts(locator, conflicts);
}

void main() {
  // The status line lives at the bottom of the desktop shell; give every
  // widget test a window wide enough to be the desktop layout.
  setUp(() => TestWidgetsFlutterBinding.ensureInitialized());

  // ─────────────────────────────────────────────────────────────────────────
  group('D the status indicator', () {
    testWidgets('W12-45: a local-only workspace shows no indicator at all',
        (tester) async {
      final state = buildState(syncing: false);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      state.workspace.openDocument(opened(locA));
      await tester.pump();

      expect(find.byType(WebworkSyncIndicator), findsWidgets);
      // Present in the tree, rendering nothing: there is no remote to converge
      // with, so a permanently-still indicator would only invite waiting.
      expect(find.byKey(const Key('webwork-sync-indicator')), findsNothing);
      expect(find.byKey(const Key('webwork-action-sync')), findsNothing);
    });

    testWidgets('W12-46: a tracked clean document reads "Synced"',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      state.workspace.openDocument(opened(locA));
      await tester.pump();

      expect(find.text('Synced'), findsWidgets);
      expect(find.byKey(const Key('webwork-sync-indicator-$locA')),
          findsOneWidget);
      // With one document open the workspace rollup would repeat the
      // document's own words, so the status line leaves it out (wonetesta7).
      expect(find.byKey(const Key('webwork-sync-indicator')), findsNothing);
    });

    testWidgets('W12-46b: with two documents open the workspace rollup '
        'appears beside the active document [1011]', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      state.workspace.openDocument(opened(locA));
      state.workspace.openDocument(opened(locB));
      state.workspace.openSection(locator: locB, sectionId: idIntro);
      await tester.pump();

      expect(find.byKey(const Key('webwork-sync-indicator-$locB')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-sync-indicator')), findsOneWidget);
    });

    testWidgets('W12-47: a local edit reads as unsynced, with no count',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      final open = opened(locA);
      state.workspace.openDocument(open);
      await tester.pump();

      edit(open, 'edited');
      await tester.pump();

      // Deliberately *not* "1 pending change". The D28 §8 count is the D3 §4
      // offline-journal length — work that was committed locally and still owes
      // the remote a push — and an unsaved edit has not entered the journal at
      // all. Reporting it as pending would promise the user that closing the app
      // now would replay the edit later, which is exactly what will not happen.
      expect(find.text('Unsynced changes'), findsWidgets);
      expect(find.textContaining('pending change'), findsNothing);
    });

    testWidgets('W12-48: an unreachable remote reads offline', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      final open = opened(locA);
      state.workspace.openDocument(open);
      await tester.pump();

      edit(open, 'edited');
      await state.sync.syncNow(locator: locA);
      await tester.pump();

      // Plain "Offline": the remote is unreachable and the journal is empty, so
      // there is nothing queued to report a size for.
      expect(find.text('Offline'), findsWidgets);
    });

    testWidgets('W12-48b: a journaled commit is reported as a pending change',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      // The controller's own journal, not one handed to this engine: every unit
      // in a workspace shares it, which is what makes the workspace-wide
      // `pending()` the aggregate the indicator reports.
      await state.sync.journal!.append(
        locator: locA,
        changeset: TomChangeset(),
        baseHead: null,
        version: 1,
      );

      await tester.pumpWidget(host(state));
      state.workspace.openDocument(opened(locA));
      await state.sync.syncNow(locator: locA);
      await tester.pump();

      // Singular, and joined to the offline state: the D28 §8 wording for "the
      // remote is out of reach and this much is waiting for it".
      expect(find.text('Offline — 1 pending change'), findsWidgets);
    });

    testWidgets('W12-49: a conflict is clickable and lands in the merge view',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      flagConflicts(state, locA, [conflict()]);
      await tester.pump();

      expect(find.text('1 conflict'), findsWidgets);

      await tester.tap(find.byKey(const Key('webwork-sync-indicator-$locA')));
      await tester.pumpAndSettle();

      expect(find.byType(WebworkMergeView), findsOneWidget);
      expect(find.byKey(const Key('webwork-merge-empty')), findsNothing);
    });

    testWidgets('W12-50: iconOnly drops the label and keeps the icon',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        hostWidget(state, const WebworkSyncIndicator(iconOnly: true)),
      );
      state.workspace.openDocument(opened(locA));
      await tester.pump();

      expect(find.byIcon(Icons.cloud_done_outlined), findsOneWidget);
      expect(find.text('Synced'), findsNothing);
    });

    // ── woneprpb41: the key-required arm and its prompt walk ───────────────
    //
    // woneprp13 proves the key-before-merge loop on the core side and wires
    // the UI side end to end, but nothing pumped a frame over it. These five
    // cover the half a widget test can see: what the indicator *says* about a
    // key-blocked container, and what the walk behind it does when the user
    // answers, declines, or has more than one locked file.

    /// Opens [locators] and cycles each one, leaving every container blocked
    /// on its key.
    Future<void> blockOn(
      WidgetTester tester,
      WebworkAppState state,
      List<String> locators,
    ) async {
      for (final locator in locators) {
        state.workspace.openDocument(opened(locator));
        await state.sync.syncNow(locator: locator);
      }
      await tester.pump();
      for (final locator in locators) {
        expect(state.sync.keyRequiredFor(locator), keyReason,
            reason: 'the fixture must actually reach the key-required state');
      }
    }

    /// Answers the open W11 dialog, or dismisses it.
    Future<void> answerKeyPrompt(WidgetTester tester, {bool grant = true}) async {
      if (grant) {
        await tester.enterText(
            find.byKey(const Key('webwork-key-passphrase')), 'hunter2');
        await tester.tap(find.byKey(const Key('webwork-key-confirm')));
      } else {
        await tester.tap(find.text('Cancel'));
      }
      await tester.pumpAndSettle();
    }

    /// The open W11 dialog, identified by the one field it always has.
    final keyPrompt = find.byKey(const Key('webwork-key-passphrase'));

    /// [text] *inside the dialog* — scoped because the shell also shows a
    /// locator on its tab, and "the prompt names this file" is a claim about
    /// the prompt.
    Finder inPrompt(String text) => find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(text),
        );

    testWidgets('WONEPRPB41-1: a key-blocked container reads as needing a key, '
        'and keeps doing so when it is also conflicted [0906]',
        (tester) async {
      final state = buildState(keyBlocked: true);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      await blockOn(tester, state, [locVault]);

      expect(find.text('Key required'), findsWidgets);
      expect(find.byIcon(Icons.key_off_outlined), findsWidgets);
      // Not the two verdicts it would otherwise be mistaken for. The bytes
      // arrived, so this is not an outage; the merge never ran, so there is
      // nothing to resolve.
      expect(find.text('Offline'), findsNothing);
      expect(find.textContaining('conflict'), findsNothing);

      // And the branch order is load-bearing, not incidental: a container can
      // be both key-blocked and holding conflicts from an earlier cycle, and
      // D28 §9 stops the loop before merge — so offering the merge view here
      // would offer the step that cannot run.
      state.sync.recordConflicts(locVault, [conflict()]);
      await tester.pump();
      expect(find.text('Key required'), findsWidgets);
      expect(find.text('1 conflict'), findsNothing);
    });

    testWidgets('WONEPRPB41-2: tapping it opens the W11 prompt for that '
        'container, not the merge view [0906]', (tester) async {
      final state = buildState(keyBlocked: true);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      await blockOn(tester, state, [locVault]);
      state.sync.recordConflicts(locVault, [conflict()]);
      await tester.pump();

      await tester.tap(find.byKey(const Key('webwork-sync-indicator-$locVault')));
      await tester.pumpAndSettle();

      expect(keyPrompt, findsOneWidget);
      expect(find.byType(WebworkMergeView), findsNothing);
      // The dialog names the file and says why, because with a key per file
      // neither question is answerable from the other's answer.
      expect(inPrompt(locVault), findsOneWidget);
      expect(inPrompt(keyReason), findsOneWidget);
    });

    testWidgets('WONEPRPB41-3: supplying a key releases that container and '
        'only that one [0906]', (tester) async {
      final state = buildState(keyBlocked: true);
      addTearDown(state.dispose);
      // Hosted bare rather than through the shell: the status line reports the
      // *active* document, and this case is specifically about the indicator
      // of one document among several.
      await tester.pumpWidget(
        hostWidget(state, const WebworkSyncIndicator(locator: locVault)),
      );
      await blockOn(tester, state, [locVault, locNotes]);

      await tester.tap(find.byKey(const Key('webwork-sync-indicator-$locVault')));
      await tester.pumpAndSettle();
      expect(inPrompt(locVault), findsOneWidget);
      await answerKeyPrompt(tester);

      expect(state.keys.provider.hasOverrideFor(locVault), isTrue);
      expect(state.keys.provider.hasOverrideFor(locNotes), isFalse);
      // `keySupplied` ran for this locator: nothing else clears the reason,
      // and the cycle it triggered has already reported the next verdict.
      expect(state.sync.keyRequiredFor(locVault), isNull);
      expect(state.sync.statusFor(locVault)!.offline, isTrue);
      // The other container was never in scope, so it is untouched — and no
      // second prompt appeared for it.
      expect(state.sync.keyRequiredFor(locNotes), keyReason);
      expect(keyPrompt, findsNothing);
    });

    testWidgets('WONEPRPB41-4: cancelling the first prompt stops the walk and '
        'leaves every flag raised [0906]', (tester) async {
      final state = buildState(keyBlocked: true);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      await blockOn(tester, state, [locVault, locNotes]);

      expect(find.text('2 files need a key'), findsWidgets);

      await tester.tap(find.byKey(const Key('webwork-sync-indicator')));
      await tester.pumpAndSettle();
      expect(inPrompt(locVault), findsOneWidget);

      await answerKeyPrompt(tester, grant: false);

      // Declining to unlock the first file is not evidence the user wants to
      // be asked about the next one.
      expect(keyPrompt, findsNothing);
      expect(state.keys.provider.hasOverrideFor(locVault), isFalse);
      // Both flags stay raised, so the indicator still offers the action —
      // a cancelled prompt is a decision to do it later, not a refusal.
      expect(state.sync.keyRequiredFor(locVault), keyReason);
      expect(state.sync.keyRequiredFor(locNotes), keyReason);
      expect(find.text('2 files need a key'), findsWidgets);
    });

    testWidgets('WONEPRPB41-5: the workspace walk prompts once per blocked '
        'container, in turn [0906]', (tester) async {
      final state = buildState(keyBlocked: true);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      await blockOn(tester, state, [locVault, locNotes]);

      await tester.tap(find.byKey(const Key('webwork-sync-indicator')));
      await tester.pumpAndSettle();

      // One prompt, naming the first container — never a single "the
      // workspace needs a key", which constraint 7 makes unanswerable.
      expect(keyPrompt, findsOneWidget);
      expect(inPrompt(locVault), findsOneWidget);
      expect(inPrompt(locNotes), findsNothing);
      await answerKeyPrompt(tester);

      // The walk carried on by itself, and moved on to the next one.
      expect(keyPrompt, findsOneWidget);
      expect(inPrompt(locNotes), findsOneWidget);
      await answerKeyPrompt(tester);

      expect(keyPrompt, findsNothing);
      expect(state.sync.keyRequiredFor(locVault), isNull);
      expect(state.sync.keyRequiredFor(locNotes), isNull);
      expect(state.sync.needsKey, isFalse);
      // Both released, so the indicator has moved on to what is actually
      // wrong now — which is the backend, not the keys.
      expect(find.text('Offline'), findsWidgets);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  group('E "Sync now"', () {
    testWidgets('W12-51: absent without a loop to run', (tester) async {
      final state = buildState(syncing: false);
      addTearDown(state.dispose);
      await tester.pumpWidget(hostWidget(state, const WebworkSyncNowButton()));
      expect(find.byKey(const Key('webwork-action-sync')), findsNothing);
    });

    testWidgets('W12-52: pressing it runs a cycle for the whole workspace',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(hostWidget(state, const WebworkSyncNowButton()));
      state.workspace.openDocument(opened(locA));
      state.workspace.openDocument(opened(locB));
      await tester.pump();

      await tester.tap(find.byKey(const Key('webwork-action-sync')));
      await tester.pumpAndSettle();

      // The dead backend is the observable: both documents cycled and both
      // recorded the failure.
      expect(state.sync.statusFor(locA)?.offline, isTrue);
      expect(state.sync.statusFor(locB)?.offline, isTrue);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  group('F the D5 §5 merge view', () {
    testWidgets('W12-53: an empty queue says so rather than showing nothing',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        hostWidget(state, const WebworkMergeView()),
      );
      expect(find.byKey(const Key('webwork-merge-empty')), findsOneWidget);
    });

    testWidgets('W12-54: the result pane is seeded with OURS', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      final document = doc();
      await tester.pumpWidget(hostWidget(state, const WebworkMergeView()));
      flagConflicts(state, locA, [conflict()], document: document);
      await tester.pump();

      // Ours is what this device believes and what the automatic merge
      // overruled — the version most at risk of being lost unexamined.
      expect(find.text('Result: ours'), findsOneWidget);
    });

    testWidgets('W12-55: taking THEIRS and confirming writes it and clears the '
        'flag', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      final document = doc();
      await tester.pumpWidget(hostWidget(state, const WebworkMergeView()));
      flagConflicts(state, locA, [conflict()], document: document);
      await tester.pump();

      await tester.tap(find.byKey(const Key('webwork-merge-take-theirs')));
      await tester.pump();
      expect(find.text('Result: theirs'), findsOneWidget);

      await tester.tap(find.byKey(const Key('webwork-merge-confirm')));
      await tester.pump();

      expect(document.sections[idIntro]!.content['text'], 'theirs');
      expect(state.workspace.isDirty(locA), isTrue,
          reason: 'the resolution is an unsaved edit like any other');
      expect(state.sync.conflicts, isEmpty);
      expect(find.byKey(const Key('webwork-merge-empty')), findsOneWidget);
    });

    testWidgets('W12-56: a side that deleted the section resolves to a deletion',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      final document = doc();
      await tester.pumpWidget(hostWidget(state, const WebworkMergeView()));
      flagConflicts(
        state,
        locA,
        [
          TomMergeConflict<WebworkSection>(
            key: idIntro,
            base: text(idIntro, 'Intro', 'base'),
            ours: text(idIntro, 'Intro', 'ours'),
            theirs: null,
            chosen: text(idIntro, 'Intro', 'ours'),
          ),
        ],
        document: document,
      );
      await tester.pump();

      // A null side is offered as an explicit "Delete", never as an absent
      // button — the deletion has to be choosable to be reviewable.
      await tester.tap(find.byKey(const Key('webwork-merge-take-theirs')));
      await tester.pump();
      expect(find.byKey(const Key('webwork-merge-result-delete')),
          findsOneWidget);

      await tester.tap(find.byKey(const Key('webwork-merge-confirm')));
      await tester.pump();
      expect(document.sections.containsKey(idIntro), isFalse);
    });

    testWidgets('W12-57: a missing base degrades to two panes, not a second '
        'layout', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(hostWidget(state, const WebworkMergeView()));
      flagConflicts(state, locA, [conflict()]);
      await tester.pump();

      expect(find.byKey(const Key('webwork-merge-take-base')), findsNothing);
      expect(find.byKey(const Key('webwork-merge-take-ours')), findsOneWidget);
      expect(find.byKey(const Key('webwork-merge-take-theirs')), findsOneWidget);
    });

    testWidgets('W12-58: a base that exists gets its own pane', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(hostWidget(state, const WebworkMergeView()));
      flagConflicts(state, locA, [
        conflict(base: text(idIntro, 'Intro', 'base')),
      ]);
      await tester.pump();

      expect(find.byKey(const Key('webwork-merge-take-base')), findsOneWidget);
    });

    testWidgets('W12-59: a password conflict is a masked field table, never a '
        'content view', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      final document = doc();
      final ours = WebworkSection(
        id: idSecret,
        headline: 'Bank',
        type: WebworkSectionType.password,
        content: {'username': 'ada', 'url': 'https://b', 'password': TomProtectedValue.of('red')},
      );
      final theirs = WebworkSection(
        id: idSecret,
        headline: 'Bank',
        type: WebworkSectionType.password,
        content: {'username': 'ada', 'url': 'https://b', 'password': TomProtectedValue.of('blue')},
      );
      await tester.pumpWidget(hostWidget(state, const WebworkMergeView()));
      flagConflicts(
        state,
        locA,
        [
          TomMergeConflict<WebworkSection>(
            key: idSecret,
            base: null,
            ours: ours,
            theirs: theirs,
            chosen: theirs,
          ),
        ],
        document: document,
      );
      await tester.pump();

      expect(find.byKey(const Key('webwork-merge-password-table')),
          findsWidgets);
      // D10 forbids a plaintext surface, so the panes compare the passwords
      // without ever printing one.
      expect(find.text('red'), findsNothing);
      expect(find.text('blue'), findsNothing);
      expect(find.text('•••••••• (differs)'), findsWidgets);
      expect(find.text('ada'), findsWidgets);
    });

    testWidgets('W12-60: two conflicted documents are one queue', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(hostWidget(state, const WebworkMergeView()));
      flagConflicts(state, locA, [conflict()]);
      flagConflicts(state, locB, [conflict()]);
      await tester.pump();

      expect(find.text('Resolve conflicts (2)'), findsOneWidget);
      expect(find.byKey(const Key('webwork-merge-conflict-list')),
          findsOneWidget);
    });

    testWidgets('W12-61: scoping to one document hides the other\'s conflicts',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        hostWidget(state, const WebworkMergeView(locator: locA)),
      );
      flagConflicts(state, locA, [conflict()]);
      flagConflicts(state, locB, [conflict()]);
      await tester.pump();

      expect(find.text('Resolve conflicts (1)'), findsOneWidget);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  group('G the D3 §1.2 sync settings panel', () {
    testWidgets('W12-62: a workspace with no target says so instead of '
        'offering dead controls', (tester) async {
      final state = buildState(syncing: false);
      addTearDown(state.dispose);
      await tester.pumpWidget(
        hostWidget(state, const WebworkSettingsPanel()),
      );

      expect(find.byKey(const Key('webwork-settings-sync-unavailable')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-settings-sync')), findsNothing);
    });

    testWidgets('W12-63: toggling the switch applies and persists',
        (tester) async {
      final written = <WebworkSyncSettings>[];
      final state = buildState(persistSettings: (settings) async {
        written.add(settings);
        return true;
      });
      addTearDown(state.dispose);
      await tester.pumpWidget(hostWidget(state, const WebworkSettingsPanel()));

      await tester.tap(find.byKey(const Key('webwork-settings-sync-enabled')));
      await tester.pumpAndSettle();

      expect(state.sync.settings.enabled, isFalse);
      expect(written.single.enabled, isFalse);
      expect(find.byKey(const Key('webwork-settings-sync-unsaved')),
          findsNothing);
    });

    testWidgets('W12-64: a refused write is reported, not swallowed',
        (tester) async {
      // Before any P8 key exists there is nowhere to put the settings (D3
      // §1.2/§1.3), so the edit is live but will not survive a restart. That
      // is a different promise from a saved one and the user gets to know.
      final state = buildState(persistSettings: (_) async => false);
      addTearDown(state.dispose);
      await tester.pumpWidget(hostWidget(state, const WebworkSettingsPanel()));

      await tester.tap(find.byKey(const Key('webwork-settings-sync-enabled')));
      await tester.pumpAndSettle();

      expect(state.sync.settings.enabled, isFalse,
          reason: 'the change is in effect even though it was not stored');
      expect(find.byKey(const Key('webwork-settings-sync-unsaved')),
          findsOneWidget);
    });

    testWidgets('W12-65: a poll interval under the floor is clamped, and the '
        'clamp is visible', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(hostWidget(state, const WebworkSettingsPanel()));

      await tester.enterText(
          find.byKey(const Key('webwork-settings-sync-poll')), '5');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(state.sync.settings.pollInterval,
          WebworkSyncSettings.minPollInterval);
      expect(state.sync.settings.requestedPollInterval,
          const Duration(seconds: 5));
      expect(find.textContaining('floor'), findsOneWidget);
    });

    testWidgets('W12-66: targets round-trip as a comma-separated list',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(hostWidget(state, const WebworkSettingsPanel()));

      await tester.enterText(
        find.byKey(const Key('webwork-settings-sync-targets')),
        'github:/work , github:/personal',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(state.sync.settings.targets,
          {'github:/work', 'github:/personal'});
    });

    testWidgets('W12-67: direction is offered per open document only',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(hostWidget(state, const WebworkSettingsPanel()));
      state.workspace.openDocument(opened(locA));
      await tester.pump();

      expect(find.byKey(const Key('webwork-settings-sync-direction-$locA')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-settings-sync-direction-$locB')),
          findsNothing);

      final dropdown = find.descendant(
        of: find.byKey(const Key('webwork-settings-sync-direction-$locA')),
        matching: find.byType(DropdownButton<TomSyncDirection>),
      );
      // Below the Keys section on a build that opens encrypted documents.
      await tester.ensureVisible(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Receive only').last);
      await tester.pumpAndSettle();

      expect(state.sync.settings.directionFor(locA),
          TomSyncDirection.pullOnly);
      expect(state.sync.scheduler!.engineFor(locA)!.direction,
          TomSyncDirection.pullOnly);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  group('H save-time conflicts without a sync loop', () {
    test('W12-68: a local-only workspace still records what a save could not '
        'settle', () {
      // A bundle on disk has no remote, but a save that had to merge still
      // produces D1 §8.4 records — and that is exactly the state that will not
      // clear itself. Dropping it because no engine exists would lose the only
      // notice the user gets.
      final state = buildState(syncing: false);
      addTearDown(state.dispose);
      state.workspace.openDocument(opened(locA));
      state.sync.recordConflicts(locA, [conflict()]);

      expect(state.sync.hasConflicts, isTrue);
      expect(state.sync.statusFor(locA)?.state, TomSyncState.conflicted);
      expect(state.sync.conflicts.single.conflicts, hasLength(1));
    });

    test('W12-69: resolving the last one retires the synthesized row entirely',
        () {
      final state = buildState(syncing: false);
      addTearDown(state.dispose);
      state.workspace.openDocument(opened(locA));
      state.sync.recordConflicts(
          locA, [conflict(sectionId: 's-1'), conflict(sectionId: 's-2')]);

      state.sync.resolved(locA, sectionId: 's-1');
      expect(state.sync.statusFor(locA)?.conflicts, hasLength(1));

      state.sync.resolved(locA, sectionId: 's-2');
      // Removed rather than left `clean`: a permanent "Synced" on a document
      // with no remote claims a convergence that never happened.
      expect(state.sync.statusFor(locA), isNull);
      expect(state.sync.hasConflicts, isFalse);
    });

    testWidgets('W12-70: and the indicator appears for it even with no loop',
        (tester) async {
      final state = buildState(syncing: false);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      flagConflicts(state, locA, [conflict()]);
      await tester.pump();

      expect(find.text('1 conflict'), findsWidgets);
      await tester.tap(find.byKey(const Key('webwork-sync-indicator-$locA')));
      await tester.pumpAndSettle();
      expect(find.byType(WebworkMergeView), findsOneWidget);
    });
  });
}
