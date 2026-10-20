/// woneprpd89 — the panel asks for a section's thread when it opens, and
/// tells "still loading" and "could not load" apart from "no comments".
///
/// D11 §6 fetches a native comment thread on demand, and the demand used to
/// arrive only with the user's own first write, so a colleague's thread was
/// invisible until the user had replied to it (woneprpd74 made the panel
/// ask). What was still missing: while the answer is on its way, and when
/// it never comes, the bucket looks exactly like a section with no
/// comments — and "no annotations" said while the answer is unknown is the
/// kind of wrong that gets believed.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'd8900000-0000-4000-8000-000000000001';
const idText = 'd8900000-0000-4000-8000-000000000002';
const locator = 'github:al-the-bear/docs/handbook.webwork';

/// A store that learns a section's comments only when asked for that
/// section — the Issues backend's shape — and can be held open or made to
/// fail the way that backend fails: a transport failure swallowed into
/// `offlineFailures`.
final class _LazyStore extends WebworkAnnotationStoreBase {
  _LazyStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  final Map<String, List<WebworkComment>> threads = {};
  Completer<void>? gate;
  bool transportDown = false;
  int asks = 0;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> loadSection(String sectionId) async {
    await load();
    asks++;
    if (gate != null) await gate!.future;
    if (transportDown) {
      offlineFailures[sectionId] = StateError('socket closed');
      return;
    }
    offlineFailures.remove(sectionId);
    final thread = threads[sectionId];
    if (thread != null) {
      state.bucketFor(sectionId).comments
        ..clear()
        ..addAll(thread);
    }
  }

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: idText))],
    ),
    WebworkSection(
      id: idText,
      headline: 'Chapter 1',
      type: WebworkSectionType.text,
    ),
  ]);
  return d;
}

({WebworkAppState app, _LazyStore store}) _harness() {
  final store = _LazyStore(WebworkAnnotationScope.forDocument(locator));
  store.threads[idText] = [
    WebworkComment(
      id: 'c1',
      created: DateTime.utc(2026, 1, 1),
      author: 'colleague',
      body: 'written before you opened this',
    ),
  ];
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    annotations: WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      createStore: (scope, backend, form) => WebworkAnnotationStoreResult(store),
    ),
  );
  app.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: _doc()),
  );
  return (app: app, store: store);
}

Future<void> _open(WidgetTester tester, WebworkAppState app) async {
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(
          body: SafeArea(
            child: SizedBox(
              width: 360,
              child: WebworkSectionAnnotationPanel(
                documentLocator: locator,
                sectionId: idText,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

const loading = Key('webwork-annotations-loading');
const failed = Key('webwork-annotations-failed');
const none = Key('webwork-annotations-none');

void main() {
  testWidgets('D89-01: existing comments appear without the user writing '
      'one [0930]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await _open(tester, h.app);
    await tester.pumpAndSettle();

    expect(find.text('written before you opened this'), findsOneWidget);
    expect(h.store.asks, 1, reason: 'asked once, and never again by a build');
    await tester.pump();
    expect(h.store.asks, 1);
  });

  testWidgets('D89-02: while the thread is in flight the panel says so, '
      'not "no annotations" [0930]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    h.store.gate = Completer<void>();
    await _open(tester, h.app);

    expect(find.byKey(loading), findsOneWidget);
    expect(find.byKey(none), findsNothing);
    expect(find.text('written before you opened this'), findsNothing);

    h.store.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(loading), findsNothing);
    expect(find.text('written before you opened this'), findsOneWidget);
  });

  testWidgets('D89-03: a thread that could not be fetched is said to be '
      'missing, and Retry asks again [0930]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    h.store.transportDown = true;
    await _open(tester, h.app);
    await tester.pumpAndSettle();

    expect(find.byKey(failed), findsOneWidget);
    expect(find.byKey(none), findsNothing,
        reason: 'an empty thread is not a fact here');
    expect(h.store.asks, 1);

    h.store.transportDown = false;
    await tester.tap(find.byKey(const Key('webwork-annotations-retry')));
    await tester.pumpAndSettle();

    expect(h.store.asks, 2, reason: 'the retry is the only path that re-asks');
    expect(find.byKey(failed), findsNothing);
    expect(find.text('written before you opened this'), findsOneWidget);
  });

  testWidgets('D89-04: a section with no comments, once the thread has '
      'arrived, reads "no annotations" [0930]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    h.store.threads.clear();
    await _open(tester, h.app);
    await tester.pumpAndSettle();

    expect(find.byKey(none), findsOneWidget);
    expect(find.byKey(loading), findsNothing);
    expect(find.byKey(failed), findsNothing);
  });
}
