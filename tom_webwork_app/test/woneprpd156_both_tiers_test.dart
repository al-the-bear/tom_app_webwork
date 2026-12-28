/// woneprpd156 — the desktop root reaches both wave-1 storage tiers.
///
/// It registered the GitHub backend and could never produce a `github:`
/// locator: every locator came from a native file dialog. The open and create
/// commands now start from one location picker that lists registered places of
/// both tiers and offers "a folder on this computer" or "a GitHub repository";
/// this drives both tiers through the same two commands, and checks that what
/// one command registered is offered by the next.
///
/// The native dialogs are the one thing a widget test cannot answer, so they
/// are stood in for through `WebworkNativeFilePickers`; the GitHub side is a
/// `github:` backend over a map.
///
/// **Waiting on a command.** `newDocument` / `openDocument` return once the
/// document has landed, and their dialogs are modal: the future is pending
/// while the test drives the dialog, and is awaited through [_finish] once
/// the dialog is confirmed — on the command's own future, pumping frames and
/// letting real file IO run meanwhile. `pumpAndSettle` alone returns on frame
/// quiescence, which a bundle write in flight does not disturb; a test that
/// read the workspace at that moment read it too early.
///
/// **Deadline.** `WebworkFileActions` can spawn a child (the print
/// opener), so this file states its own harness bound (seam TEST-DEADLINE),
/// though no case here prints; [_finish] bounds a command at
/// [_commandPolls] × 20 ms, well inside the harness bound.
@Timeout(Duration(seconds: 120))
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_app/src/file_actions.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart'
    show WebworkFileActions, WebworkNativeFilePickers;
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// A `github:` backend over a map, single-file containers only.
class _GitHubMap extends TomStorage {
  final Map<String, Uint8List> objects = {};
  final Map<String, String> heads = {};
  var commits = 0;

  @override
  bool handles(String locator) => locator.startsWith('github:');
  @override
  Future<List<TomStorageEntry>> list(String locator) async => const [];
  @override
  Future<Uint8List> readBytes(String locator) async =>
      objects[locator] ?? (throw TomContainerNotFoundException(locator));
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
    for (final bytes in changeset.writes.values) {
      objects[locator] = bytes;
    }
    return heads[locator] = 'head-${++commits}';
  }

  @override
  Future<void> delete(String locator) async => objects.remove(locator);
  @override
  Future<String?> headOf(String locator) async => heads[locator];
}

/// The native dialogs, answering whatever the test queued.
class _Pickers extends WebworkNativeFilePickers {
  String? nextFile;
  String? nextSave;
  String? nextDirectory;
  final List<String?> startedAt = [];

  @override
  Future<String?> openContainerFile({String? initialDirectory}) async {
    startedAt.add(initialDirectory);
    return nextFile;
  }

  @override
  Future<String?> directory({String? initialDirectory}) async {
    startedAt.add(initialDirectory);
    return nextDirectory;
  }

  @override
  Future<String?> saveLocation({
    required String suggestedName,
    String? initialDirectory,
  }) async {
    startedAt.add(initialDirectory);
    return nextSave;
  }
}

Directory _scratch() {
  var dir = Directory.current;
  while (!Directory('${dir.path}/ztmp').existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('no ztmp above ${Directory.current.path}');
    }
    dir = parent;
  }
  return (Directory(
    '${dir.path}/ztmp/woneprpd156',
  )..createSync(recursive: true)).createTempSync('app-');
}

typedef _Rig = ({WebworkAppState app, WebworkFileActions actions});

Future<_Rig> _rig(
  WidgetTester tester,
  _GitHubMap github,
  _Pickers pickers,
  TomLocationRegistry locations,
) async {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [const TomLocalFileSystemStorage(), github],
    ),
    keys: keys,
  );
  addTearDown(app.dispose);
  final actions = webworkDesktopFileActions(
    app,
    pickers: pickers,
    locations: locations,
  );
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    ),
  );
  return (app: app, actions: actions);
}

BuildContext _context(WidgetTester tester) =>
    tester.element(find.byType(WebworkShell));

/// Lets real file IO finish, then settles the UI.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pumpAndSettle();
  }
}

/// How many 20 ms polls [_finish] gives a command before it is a failure.
const _commandPolls = 1500;

/// Waits for [command] — the future a shell command returned — pumping frames
/// and letting real IO run until it completes, then settles the UI.
///
/// Its errors are the test's: a flow that threw is a failed command, not a
/// pending one.
Future<void> _finish(WidgetTester tester, Future<void> command) async {
  var done = false;
  final observed = command.whenComplete(() => done = true);
  for (var i = 0; !done && i < _commandPolls; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  if (!done) fail('the command did not complete');
  await observed;
  await tester.pumpAndSettle();
}

/// Drives the W10 dialog a just-started create command opened to its
/// location picker; the command's future stays pending until [_confirmCreate].
Future<void> _fillCreate(WidgetTester tester, String title) async {
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('webwork-create-title')), title);
  // W10's Location field opens the host's picker (D4 §4.1).
  await tester.tap(find.byKey(const Key('webwork-create-location')));
  await tester.pumpAndSettle();
}

/// Confirms the W10 dialog once its Location field holds a place, and waits
/// for the create [command] to land the document.
Future<void> _confirmCreate(WidgetTester tester, Future<void> command) async {
  await tester.tap(find.byKey(const Key('webwork-create-confirm')));
  await _finish(tester, command);
}

Future<void> _typeLocator(WidgetTester tester, String locator) async {
  await tester.enterText(
    find.byKey(const Key('tom-storage-github-locator')),
    locator,
  );
  await tester.tap(find.byKey(const Key('tom-storage-github-locator-confirm')));
  await _settle(tester);
}

void main() {
  testWidgets(
    'WONEPRPD156-A1: create and open on GitHub and in a folder through the '
    'same commands; each registers its place, and the next command offers '
    'both [1001]',
    (tester) async {
      final dir = _scratch();
      addTearDown(() => dir.deleteSync(recursive: true));
      final github = _GitHubMap();
      final pickers = _Pickers();
      final locations = TomInMemoryLocationRegistry();
      const remote = 'github:acme/notes/plan.webwork.zip';
      // The desktop's default format is a folder bundle, made in a directory.
      final local = '${dir.path}/Journal.webwork';

      // ── Create, GitHub tier. Nothing registered, yet the picker is shown: it
      // is the "a folder or a repository?" question.
      var rig = await _rig(tester, github, pickers, locations);
      var command = rig.actions.newDocument(_context(tester));
      await _fillCreate(tester, 'Plan');
      expect(
        find.byKey(const Key('tom-storage-location-picker')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('tom-storage-elsewhere-gitHub')));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('tom-storage-github-locator')),
          matching: find.byType(TextField),
        ),
      );
      expect(
        field.controller!.text,
        'github:owner/repo/Plan.webwork',
        reason: 'the name and the format are filled in',
      );
      await _typeLocator(tester, remote);
      await _confirmCreate(tester, command);
      expect(github.objects.keys, [remote]);
      expect(rig.app.workspace.documents.keys, contains(remote));

      // ── Create, folder tier. The repository is now offered too.
      command = rig.actions.newDocument(_context(tester));
      await _fillCreate(tester, 'Journal');
      expect(
        find.byKey(const Key('tom-storage-location-github:acme/notes')),
        findsOneWidget,
      );
      pickers.nextDirectory = dir.path;
      await tester.tap(
        find.byKey(const Key('tom-storage-elsewhere-localFolder')),
      );
      await _settle(tester);
      await _confirmCreate(tester, command);
      expect(Directory(local).existsSync(), isTrue);
      expect(rig.app.workspace.documents.keys, contains(local));

      // ── Open both, in a fresh session over the same registry: the same
      // command, starting from the registered places.
      rig = await _rig(tester, github, pickers, locations);
      command = rig.actions.openDocument(_context(tester));
      await tester.pumpAndSettle();
      expect(
        find.byKey(Key('tom-storage-location-${dir.path}')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const Key('tom-storage-location-github:acme/notes')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: find.byKey(const Key('tom-storage-github-locator')),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text,
        'github:acme/notes/',
      );
      await _typeLocator(tester, remote);
      await _finish(tester, command);
      expect(rig.app.workspace.documents.keys, [remote]);

      pickers
        ..nextFile = null
        ..nextDirectory = local;
      command = rig.actions.openDocument(_context(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('tom-storage-location-${dir.path}')));
      await _finish(tester, command);
      expect(
        pickers.startedAt.last,
        dir.path,
        reason: 'the native dialog starts at the registered folder',
      );
      expect(rig.app.workspace.documents.keys, containsAll([remote, local]));
    },
  );
}
