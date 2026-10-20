/// woneqr36 items 1–3 — the shell half of three D3 rules.
///
/// * §2.2: the section picker refuses a section on another storage backend,
///   and the Explorer names a crossing reference it meets on load.
/// * §2.4: the section frame and the Explorer load a referenced document
///   lazily, through the lifecycle's open path and the P8 key flow, into a
///   hidden set that adds no tab; after an open the shell prefetches the
///   documents one hop away.
/// * §4: the sync surface reports "offline — N pending" per storage location.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idMain = 'a3600000-0000-4000-8000-0000000000a1';
const idChapter = 'a3600000-0000-4000-8000-0000000000a2';
const idGuide = 'a3600000-0000-4000-8000-0000000000b1';
const idGuidePart = 'a3600000-0000-4000-8000-0000000000b2';
const idFar = 'a3600000-0000-4000-8000-0000000000c1';
const idRemote = 'a3600000-0000-4000-8000-0000000000d1';

const mainAt = 'mem:/docs/main.webwork';
const guideAt = 'mem:/docs/guide.webwork';
const farAt = 'mem:/docs/far.webwork';
const remoteAt = 'github:acme/handbook/x.webwork';

WebworkSection text(String id, String headline,
        {List<WebworkChild> children = const []}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      children: children,
      content: {'format': webworkDocFormat, 'blocks': const []},
    );

WebworkChild embed(String? locator, String id) => WebworkChild(
      ref: WebworkRef(documentLocator: locator, sectionId: id),
      embedded: true,
    );

WebworkDocument document(String rootId, List<WebworkSection> sections) {
  final d = WebworkDocument(rootId: rootId);
  for (final s in sections) {
    d.attachSection(s);
  }
  return d;
}

/// main → guide (one hop, written relative) → far (two hops).
WebworkDocument mainDocument({List<WebworkChild>? chapterChildren}) =>
    document(idMain, [
      WebworkSection(
        id: idMain,
        headline: 'Main',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef.section(idChapter))],
      ),
      text(idChapter, 'Chapter',
          children: chapterChildren ?? [embed('guide.webwork', idGuidePart)]),
    ]);

WebworkDocument guideDocument() => document(idGuide, [
      WebworkSection(
        id: idGuide,
        headline: 'Guide',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef.section(idGuidePart))],
      ),
      text(idGuidePart, 'Guide part', children: [embed('far.webwork', idFar)]),
    ]);

WebworkDocument farDocument() => document(idFar, [text(idFar, 'Far part')]);

/// A store that answers opens from a map, and counts them.
class MapStore extends WebworkDocumentStore {
  final Map<String, WebworkDocument Function()> documents;
  final List<String> opened = [];

  /// Locators whose open fails with a key requirement until a key is given.
  final Set<String> locked;

  MapStore(this.documents, {this.locked = const {}}) : super(backends: []);

  @override
  Future<WebworkOpenDocument> open(String locator) async {
    opened.add(locator);
    if (locked.contains(locator)) {
      throw TomKeyRequiredException(locator, 'no key opens it');
    }
    final make = documents[locator];
    if (make == null) {
      throw TomContainerNotFoundException(locator);
    }
    return WebworkOpenDocument(locator: locator, document: make());
  }
}

WebworkContentViewRegistry registry() => WebworkContentViewRegistry()
  ..register(
    WebworkSectionType.text,
    (context, data) => const SizedBox.shrink(),
  );

WebworkAppState shell(MapStore store, {bool prefetch = true}) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [],
      store: store,
    ),
    keys: keys,
    registry: registry(),
    prefetchReferences: prefetch,
  );
  addTearDown(state.dispose);
  return state;
}

Widget frame(WebworkAppState state, WebworkDocument doc, String sectionId) =>
    MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: Scaffold(
          body: SingleChildScrollView(
            child: WebworkSectionView(
              section: doc.sections[sectionId]!,
              depth: 1,
              scope: state.renderScopeFor(doc),
            ),
          ),
        ),
      ),
    );

// ── Sync fixtures ──────────────────────────────────────────────────────────

/// A backend that reaches nothing — every cycle ends offline.
class _DeadStorage extends TomStorage {
  @override
  bool handles(String locator) => locator.startsWith('mem:');

  @override
  Future<List<TomStorageEntry>> list(String locator) async =>
      throw TomUnreachableException(locator, 'unreachable');

  @override
  Future<Uint8List> readBytes(String locator) async =>
      throw TomUnreachableException(locator, 'unreachable');

  @override
  Future<TomBundleMedium> readBundle(String locator) async =>
      throw TomUnreachableException(locator, 'unreachable');

  @override
  Future<String> commit(String locator, TomChangeset changeset,
          {String? expectedHead,
          String? message,
          TomCommitProgressSink? onProgress}) async =>
      throw TomUnreachableException(locator, 'unreachable');

  @override
  Future<void> delete(String locator) async {}

  @override
  Future<String?> headOf(String locator) async =>
      throw TomUnreachableException(locator, 'unreachable');
}

const repoA1 = 'mem:/repoA/one.webwork';
const repoA2 = 'mem:/repoA/two.webwork';
const repoB1 = 'mem:/repoB/three.webwork';

WebworkAppState syncingShell() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    sync: WebworkSyncController(
      scheduler: TomSyncScheduler(),
      journal: TomMemoryCommitJournal(),
      documentStore: WebworkDocumentStore(backends: [_DeadStorage()]),
    ),
  );
  addTearDown(state.dispose);
  return state;
}

WebworkOpenDocument tracked(String locator) => WebworkOpenDocument(
      locator: locator,
      document: document(idMain, [
        WebworkSection(
            id: idMain, headline: 'Root', type: WebworkSectionType.container),
      ]),
      head: 'h0',
    );

/// Queues [count] journal entries for [locator] and opens it: the D3 §4
/// "pending changes" a cycle against a dead remote then reports.
Future<void> pendingAndOffline(
    WebworkAppState state, String locator, int count) async {
  for (var i = 0; i < count; i++) {
    await state.sync.journal!.append(
      locator: locator,
      changeset: TomChangeset(),
      baseHead: null,
      version: i + 1,
    );
  }
  state.workspace.openDocument(tracked(locator));
  await state.sync.syncNow(locator: locator);
}

TomSyncStatus status(String locator,
        {bool offline = false, int pending = 0}) =>
    TomSyncStatus(
      locator: locator,
      state: pending > 0 ? TomSyncState.dirty : TomSyncState.clean,
      pendingCount: pending,
      conflicts: const [],
      offline: offline,
      lastSyncedAt: null,
      lastError: null,
    );

void main() {
  group('WONEQR36-A — D3 §2.2 in the shell', () {
    testWidgets(
        'WONEQR36-A10: the picker lists a document on another backend and '
        'refuses every section of it, naming the backend', (tester) async {
      final state = shell(MapStore({}));
      final main = mainDocument(chapterChildren: const []);
      final remote = document(idRemote, [text(idRemote, 'Remote part')]);
      state.workspace
        ..openDocument(WebworkOpenDocument(locator: mainAt, document: main))
        ..openDocument(WebworkOpenDocument(locator: remoteAt, document: remote));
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
                  fromLocator: mainAt,
                  host: main.sections[idChapter]!,
                ),
                child: const Text('pick'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('pick'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-pick-cross-backend-$remoteAt')),
          findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('webwork-pick-$idRemote')),
        80,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final tile = tester.widget<ListTile>(
          find.byKey(const Key('webwork-pick-$idRemote')));
      expect(tile.enabled, isFalse);
      expect(find.text('On the github storage backend'), findsOneWidget);
      await tester.tap(find.byKey(const Key('webwork-pick-$idRemote')));
      await tester.pumpAndSettle();
      expect(picked, isNull);
      // The same-backend document's section is refused for its own reason —
      // the root holds the host, so it would embed itself — not this one.
      expect(find.textContaining('Would embed itself'), findsOneWidget);
    });

    testWidgets(
        'WONEQR36-A11: a crossing met on load renders unresolved with the '
        'reason, and is never loaded', (tester) async {
      final store = MapStore({remoteAt: () => document(idRemote, [])});
      final state = shell(store);
      final main =
          mainDocument(chapterChildren: [embed(remoteAt, idRemote)]);
      state.workspace
          .openDocument(WebworkOpenDocument(locator: mainAt, document: main));
      await tester.pumpWidget(frame(state, main, idChapter));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-embed-unresolved-crossBackend')),
          findsOneWidget);
      expect(find.textContaining('another storage backend'), findsOneWidget);
      expect(store.opened, isEmpty,
          reason: 'neither the prefetch nor the frame reads across backends');

      final node = state.treeBuilder
          .build(main, resolver: state.resolver)!
          .children
          .single
          .children
          .single;
      expect(node.unresolved, isTrue);
      expect(node.unresolvedReason, WebworkUnresolvedReason.crossBackend);
      expect(node.unloadedLocator, isNull);
      expect(node.unresolvedMessage, contains('github'));
    });
  });

  group('WONEQR36-A — D3 §2.4 lazy loading', () {
    testWidgets(
        'WONEQR36-A12: the frame loads an unloaded document when it renders '
        'the reference, hidden — no tab', (tester) async {
      final store = MapStore({guideAt: guideDocument, farAt: farDocument});
      final state = shell(store, prefetch: false);
      final main = mainDocument();
      state.workspace
          .openDocument(WebworkOpenDocument(locator: mainAt, document: main));
      await tester.pumpWidget(frame(state, main, idChapter));

      expect(find.byKey(const Key('webwork-embed-loading')), findsOneWidget);
      await tester.pumpAndSettle();

      expect(find.text('Guide part'), findsOneWidget);
      // Its own reference, two hops from main, loaded the same way when the
      // frame reached it.
      expect(find.text('Far part'), findsOneWidget);
      expect(store.opened, [guideAt, farAt]);
      expect(state.referenced.documents.keys, {guideAt, farAt});
      expect(state.workspace.documents.keys, [mainAt],
          reason: 'a referenced document joins the resolver, not the tabs');
      expect(state.workspace.panes.single.tabs, hasLength(1));
    });

    testWidgets(
        'WONEQR36-A13: a load the key flow declines is unavailable, and a tap '
        'asks again', (tester) async {
      final store = MapStore({guideAt: guideDocument}, locked: {guideAt});
      final state = shell(store, prefetch: false);
      final main = mainDocument();
      state.workspace
          .openDocument(WebworkOpenDocument(locator: mainAt, document: main));
      await tester.pumpWidget(frame(state, main, idChapter));
      await tester.pumpAndSettle();

      // The P8 prompt, raised by the lazy load itself.
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-embed-unavailable')), findsOneWidget);
      expect(find.textContaining('no key was supplied'), findsOneWidget);
      expect(store.opened, [guideAt], reason: 'not asked again per build');

      store.locked.clear();
      await tester.tap(find.byKey(const Key('webwork-embed-open')));
      await tester.pumpAndSettle();
      expect(find.text('Guide part'), findsOneWidget);
    });

    testWidgets(
        'WONEQR36-A14: the Explorer loads a referenced document when its node '
        'is expanded', (tester) async {
      final store = MapStore({guideAt: guideDocument, farAt: farDocument});
      final state = shell(store, prefetch: false);
      final main = mainDocument();
      state.workspace
          .openDocument(WebworkOpenDocument(locator: mainAt, document: main));
      await tester.pumpWidget(MaterialApp(
        home: WebworkAppScope(
          state: state,
          child: const Scaffold(body: WebworkExplorerPanel()),
        ),
      ));
      expect(find.textContaining('reference to an unopened document'),
          findsOneWidget);
      expect(store.opened, isEmpty, reason: 'drawing the tree loads nothing');

      await tester.tap(find.byKey(const Key('webwork-tree-expand-$idGuidePart')));
      await tester.pumpAndSettle();

      expect(store.opened, [guideAt]);
      // In the tree: the Explorer also carries the TOC sub-panel (D4 §6.3),
      // which resolves the loaded reference too.
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-explorer')),
          matching: find.text('Guide part'),
        ),
        findsOneWidget,
      );
      // The next hop is itself an expandable node, not loaded behind the
      // user's back.
      expect(find.byKey(const Key('webwork-tree-expand-$idFar')),
          findsOneWidget);
    });

    testWidgets(
        'WONEQR36-A15: after an open the shell prefetches one hop, hidden, '
        'and an explicit open replaces the hidden copy', (tester) async {
      final store = MapStore({guideAt: guideDocument, farAt: farDocument});
      final state = shell(store);
      state.workspace.openDocument(
          WebworkOpenDocument(locator: mainAt, document: mainDocument()));
      await tester.pump();
      await tester.pump();

      expect(store.opened, [guideAt], reason: 'one hop, not transitively');
      expect(state.referenced.documentAt(guideAt), isNotNull);
      expect(state.workspace.documents.keys, [mainAt]);
      expect(
          mainDocument().resolveRef(
              const WebworkRef(
                  documentLocator: 'guide.webwork', sectionId: idGuidePart),
              resolver: state.resolver),
          isNull,
          reason: 'only a document the resolver can place resolves relatively');
      final main = state.workspace.documents[mainAt]!;
      expect(
          main.resolveRef(
              const WebworkRef(
                  documentLocator: 'guide.webwork', sectionId: idGuidePart),
              resolver: state.resolver)!
              .headline,
          'Guide part');

      // Opened explicitly: the workspace's copy is the one, and the hidden
      // one goes.
      state.workspace.openDocument(
          WebworkOpenDocument(locator: guideAt, document: guideDocument()));
      await tester.pump();
      expect(state.referenced.documentAt(guideAt), isNull);
      // Guide's own one hop is prefetched in turn.
      await tester.pump();
      expect(state.referenced.documentAt(farAt), isNotNull);
    });

    test(
        'WONEQR36-A16: a prefetch skips a crossing, an open document and its '
        'own holder, and a failure records nothing', () async {
      final opened = <String>[];
      final referenced = WebworkReferencedDocuments(open: (locator) async {
        opened.add(locator);
        throw TomUnreachableException(locator, 'offline');
      });
      addTearDown(referenced.dispose);
      final main = mainDocument(chapterChildren: [
        embed('guide.webwork', idGuidePart),
        embed(remoteAt, idRemote),
        embed('open.webwork', idFar),
        embed(mainAt, idChapter),
      ]);
      await referenced.prefetch(mainAt, main,
          isOpen: (locator) => locator == 'mem:/docs/open.webwork');
      expect(opened, [guideAt]);
      expect(referenced.failureFor(guideAt), isNull,
          reason: 'a prefetch failure is silent; the frame tries lazily');
      expect(referenced.documentAt(guideAt), isNull);
    });
  });

  group('WONEQR36-A — D3 §4 offline per storage location', () {
    test('WONEQR36-A17: a location is the repository, or the folder', () {
      expect(webworkSyncLocationOf('github:acme/r@dev/docs/a.webwork'),
          'github:acme/r');
      expect(webworkSyncLocationOf('github:acme/r/a.webwork'), 'github:acme/r');
      expect(webworkSyncLocationOf(repoA1), 'mem:/repoA');
      expect(webworkSyncLocationOf('/Users/me/notes/a.webwork'),
          '/Users/me/notes');
      expect(webworkSyncLocationLabel('github:acme/r'), 'acme/r');
    });

    test(
        'WONEQR36-A18: the rollup names every offline location with its own '
        'pending count', () {
      final aggregate = WebworkAggregateSyncStatus.from([
        status(repoA1, offline: true, pending: 2),
        status(repoA2, offline: true, pending: 1),
        status(repoB1, offline: true, pending: 4),
        status('mem:/repoC/x.webwork', pending: 3),
      ]);
      expect(aggregate.offlineLocations, const [
        WebworkOfflineLocation('mem:/repoA', 3),
        WebworkOfflineLocation('mem:/repoB', 4),
      ]);
      final line = WebworkSyncPresentation.forWorkspace(aggregate);
      expect(line.label, 'Offline — 10 pending changes');
      expect(line.tooltip, contains('2 storage locations are unreachable'));
      expect(line.tooltip,
          contains('mem:/repoA: offline — 3 pending changes'));
      expect(
          line.tooltip, contains('mem:/repoB: offline — 4 pending changes'));
    });

    testWidgets(
        'WONEQR36-A19: the controller and the indicator report each location '
        'on its own', (tester) async {
      final state = syncingShell();
      await tester.pumpWidget(MaterialApp(
        home: WebworkAppScope(
          state: state,
          child: const Scaffold(
            body: Column(children: [
              WebworkSyncIndicator(location: 'mem:/repoA'),
              WebworkSyncIndicator(location: 'mem:/repoB'),
            ]),
          ),
        ),
      ));
      await pendingAndOffline(state, repoA1, 2);
      await pendingAndOffline(state, repoA2, 1);
      await pendingAndOffline(state, repoB1, 1);
      await tester.pump();

      final locations = state.sync.locations;
      expect([for (final l in locations) l.location],
          ['mem:/repoA', 'mem:/repoB']);
      expect(locations.first.locators, [repoA1, repoA2]);
      expect(locations.first.status.pendingCount, 3);

      expect(
          find.descendant(
              of: find.byKey(const Key('webwork-sync-location-mem:/repoA')),
              matching: find.text('Offline — 3 pending changes')),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const Key('webwork-sync-location-mem:/repoB')),
              matching: find.text('Offline — 1 pending change')),
          findsOneWidget);
      final tooltip = tester.widget<Tooltip>(find.ancestor(
          of: find.byKey(const Key('webwork-sync-location-mem:/repoA')),
          matching: find.byType(Tooltip)));
      expect(tooltip.message, startsWith('mem:/repoA (2 documents)'));
    });

    testWidgets(
        'WONEQR36-A20: the status line shows the active document\'s location '
        'when it adds to the document and the workspace', (tester) async {
      final state = syncingShell();
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: WebworkAppScope(
          state: state,
          child: const Scaffold(body: SafeArea(child: WebworkShell())),
        ),
      ));
      await pendingAndOffline(state, repoB1, 1);
      await pendingAndOffline(state, repoA2, 1);
      await pendingAndOffline(state, repoA1, 2);
      await tester.pump();

      // Active: repoA1. Its location holds two documents and the workspace
      // spans two locations, so the location says something new.
      expect(find.byKey(const Key('webwork-sync-location-mem:/repoA')),
          findsOneWidget);

      state.workspace.openSection(locator: repoB1, sectionId: idMain);
      await tester.pump();
      // repoB holds one document: its line would repeat the document's.
      expect(find.byKey(const Key('webwork-sync-location-mem:/repoB')),
          findsNothing);
    });
  });
}
