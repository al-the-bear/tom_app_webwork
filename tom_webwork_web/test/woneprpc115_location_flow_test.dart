/// woneprpc115 — the open/create flow actually uses the `locations` group.
///
/// The group suite in `tom_webwork_app` pins the store, and the picker suite in
/// `tom_webwork_ui` pins the widget. Neither can see the join, which is the
/// part the item is about: **opening a document at a new location registers
/// it, and the next open offers it.**
///
/// This root is where that is testable end to end. Its whole flow is in
/// process — a picker, a typed locator, a lifecycle call — so the only thing a
/// test has to stand in for is the storage, and a `github:` backend over a map
/// is seven small methods. The desktop flow is the same code shape over a
/// native file dialog, which cannot run headless.
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_web/src/repository_actions.dart';

/// A `github:` backend over a map. Enough for a zip bundle, which is what the
/// create dialog's default format is.
class GitHubMapStorage extends TomStorage {
  final Map<String, Uint8List> objects = {};
  final Map<String, String> heads = {};
  var commits = 0;

  /// A locator substring whose commits are refused, so a test can drive the
  /// "the write did not land" path without an unparseable address — the web
  /// locator dialog validates its input and never hands one on.
  String? refuse;

  @override
  bool handles(String locator) => locator.startsWith('github:');

  @override
  Future<List<TomStorageEntry>> list(String locator) async => [
    for (final path in objects.keys)
      if (path == locator)
        TomStorageEntry(
          name: path.split('/').last,
          path: path,
          kind: TomEntryKind.file,
        ),
  ];

  @override
  Future<Uint8List> readBytes(String locator) async {
    final bytes = objects[locator];
    if (bytes == null) {
      throw TomContainerNotFoundException(locator);
    }
    return bytes;
  }

  @override
  Future<TomBundleMedium> readBundle(String locator) =>
      throw UnimplementedError('single-file only');

  @override
  Future<String> commit(
    String locator,
    TomChangeset changeset, {
    String? expectedHead,
    String? message,
    TomCommitProgressSink? onProgress,
  }) async {
    final refused = refuse;
    if (refused != null && locator.contains(refused)) {
      throw TomStorageException(locator, 'refused by the test backend');
    }
    for (final bytes in changeset.writes.values) {
      objects[locator] = bytes;
    }
    commits++;
    return heads[locator] = 'head-$commits';
  }

  @override
  Future<void> delete(String locator) async {
    objects.remove(locator);
    heads.remove(locator);
  }

  @override
  Future<String?> headOf(String locator) async => heads[locator];
}

WebworkAppState buildState(GitHubMapStorage storage) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: [storage]),
    keys: keys,
  );
}

Widget host(WebworkAppState state) => MaterialApp(
  home: WebworkAppScope(
    state: state,
    child: const Scaffold(body: SafeArea(child: WebworkShell())),
  ),
);

/// Drives the New-document command to completion at [locator].
Future<void> create(
  WidgetTester tester,
  WebworkRepositoryActions actions,
  BuildContext context, {
  required String locator,
  required String title,
}) async {
  final done = actions.newDocument(context);
  await tester.pumpAndSettle();

  // The create dialog: a title, then the Location field (D4 §4.1).
  await tester.enterText(find.byKey(const Key('webwork-create-title')), title);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-create-location')));
  await tester.pumpAndSettle();

  // Then the location picker, when anything is registered…
  if (find
      .byKey(const Key('tom-storage-location-picker'))
      .evaluate()
      .isNotEmpty) {
    await tester.tap(find.byKey(const Key('tom-storage-elsewhere-gitHub')));
    await tester.pumpAndSettle();
  }
  // …and the locator prompt.
  await tester.enterText(
    find.byKey(const Key('tom-storage-github-locator')),
    locator,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('tom-storage-github-locator-confirm')));
  await tester.pumpAndSettle();
  // Back in the create dialog, with the place in its Location field.
  await tester.tap(find.byKey(const Key('webwork-create-confirm')));
  await tester.pumpAndSettle();
  // A create that could not land reports itself, and the command does not
  // finish until the report is dismissed.
  if (find.byKey(const Key('tom-storage-failure')).evaluate().isNotEmpty) {
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  }
  await done;
}

void main() {
  testWidgets('WONEPRPC115-F1: creating a document registers its repository, '
      'and the next command offers it [0923]', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final storage = GitHubMapStorage();
    final state = buildState(storage);
    addTearDown(state.dispose);
    final registry = TomInMemoryLocationRegistry();
    final actions = WebworkRepositoryActions(
      state,
      newId: () => '00000000-0000-4000-8000-00000000c115',
      locations: registry,
    );
    state.actions = actions;
    await tester.pumpWidget(host(state));
    final context = tester.element(find.byType(WebworkShell));

    expect(registry.locations, isEmpty);

    await create(
      tester,
      actions,
      context,
      locator: 'github:acme/handbook/notes.webwork.zip',
      title: 'Notes',
    );

    expect(storage.commits, 1, reason: 'the document really landed');
    // The **repository**, not the document: the group is a list of places to
    // look, and a list of every document ever opened is the recent-files list
    // the platform already keeps.
    expect(registry.locations.single.locator, 'github:acme/handbook');
    expect(registry.locations.single.displayName, 'acme/handbook');

    // And the next command offers it — which is the whole point, since
    // `github:owner/repo` is the least memorable address in wave 1.
    final second = actions.openDocument(context);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('tom-storage-location-picker')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('tom-storage-location-github:acme/handbook')),
      findsOneWidget,
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await second;
  });

  testWidgets('WONEPRPC115-F2: a document deeper in the repository registers '
      'its folder [0923]', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final storage = GitHubMapStorage();
    final state = buildState(storage);
    addTearDown(state.dispose);
    final registry = TomInMemoryLocationRegistry();
    final actions = WebworkRepositoryActions(
      state,
      newId: () => '00000000-0000-4000-8000-00000000c116',
      locations: registry,
    );
    state.actions = actions;
    await tester.pumpWidget(host(state));

    await create(
      tester,
      actions,
      tester.element(find.byType(WebworkShell)),
      locator: 'github:acme/handbook/team/docs/notes.webwork.zip',
      title: 'Notes',
    );

    expect(registry.locations.single.locator, 'github:acme/handbook/team/docs');
    expect(registry.locations.single.displayName, 'acme/handbook/team/docs');
  });

  testWidgets('WONEPRPC115-F3: a failed create registers nothing [0923]', (
    tester,
  ) async {
    // A locator the user typed and the write then refused is not a place they
    // keep documents. Registering on intent rather than on arrival would fill
    // the list with addresses that do not work.
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final storage = GitHubMapStorage()..refuse = 'acme/readonly';
    final state = buildState(storage);
    addTearDown(state.dispose);
    final registry = TomInMemoryLocationRegistry();
    final actions = WebworkRepositoryActions(
      state,
      newId: () => '00000000-0000-4000-8000-00000000c117',
      locations: registry,
    );
    state.actions = actions;
    await tester.pumpWidget(host(state));

    await create(
      tester,
      actions,
      tester.element(find.byType(WebworkShell)),
      // A perfectly well-formed address the backend then refuses. It has to
      // be well-formed: the locator dialog validates its input and never hands
      // on one that does not parse.
      locator: 'github:acme/readonly/notes.webwork.zip',
      title: 'Notes',
    );

    expect(registry.locations, isEmpty);
  });
}
