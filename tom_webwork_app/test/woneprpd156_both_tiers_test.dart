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
/// **Deadline.** `WebworkLocalFileActions` can spawn a child (the print
/// opener), so this file states its own harness bound (seam TEST-DEADLINE),
/// though no case here prints.
@Timeout(Duration(seconds: 120))
library;

import 'dart:async';

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_app/src/local_file_actions.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// A `github:` backend over a map, single-file containers only.
class _GitHubMap extends WebworkStorage {
  final Map<String, Uint8List> objects = {};
  final Map<String, String> heads = {};
  var commits = 0;

  @override
  bool handles(String locator) => locator.startsWith('github:');
  @override
  Future<List<WebworkStorageEntry>> list(String locator) async => const [];
  @override
  Future<Uint8List> readBytes(String locator) async =>
      objects[locator] ?? (throw WebworkContainerNotFoundException(locator));
  @override
  Future<WebworkBundleMedium> readBundle(String locator) =>
      throw UnimplementedError('single-file only');
  @override
  Future<String> commit(
    String locator,
    WebworkChangeset changeset, {
    String? expectedHead,
    String? message,
    WebworkCommitProgressSink? onProgress,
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

typedef _Rig = ({WebworkAppState app, WebworkLocalFileActions actions});

Future<_Rig> _rig(
  WidgetTester tester,
  _GitHubMap github,
  _Pickers pickers,
  WebworkLocationRegistry locations,
) async {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: WebworkInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [const WebworkLocalFileSystemStorage(), github],
    ),
    keys: keys,
  );
  addTearDown(app.dispose);
  final actions = WebworkLocalFileActions(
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

Future<void> _create(WidgetTester tester, _Rig rig, String title) async {
  unawaited(rig.actions.newDocument(_context(tester)));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('webwork-create-title')), title);
  // W10's Location field opens the host's picker (D4 §4.1).
  await tester.tap(find.byKey(const Key('webwork-create-location')));
  await tester.pumpAndSettle();
}

/// Confirms the W10 dialog once its Location field holds a place.
Future<void> _confirmCreate(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('webwork-create-confirm')));
  await _settle(tester);
}

Future<void> _typeLocator(WidgetTester tester, String locator) async {
  await tester.enterText(
    find.byKey(const Key('webwork-github-locator')),
    locator,
  );
  await tester.tap(find.byKey(const Key('webwork-github-locator-confirm')));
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
      final locations = WebworkInMemoryLocationRegistry();
      const remote = 'github:acme/notes/plan.webwork.zip';
      // The desktop's default format is a folder bundle, made in a directory.
      final local = '${dir.path}/Journal.webwork';

      // ── Create, GitHub tier. Nothing registered, yet the picker is shown: it
      // is the "a folder or a repository?" question.
      var rig = await _rig(tester, github, pickers, locations);
      await _create(tester, rig, 'Plan');
      expect(find.byKey(const Key('webwork-location-picker')), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('webwork-location-elsewhere-gitHub')),
      );
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(
        find.byKey(const Key('webwork-github-locator')),
      );
      expect(
        field.controller!.text,
        'github:owner/repo/Plan.webwork',
        reason: 'the name and the format are filled in',
      );
      await _typeLocator(tester, remote);
      await _confirmCreate(tester);
      expect(github.objects.keys, [remote]);
      expect(rig.app.workspace.documents.keys, contains(remote));

      // ── Create, folder tier. The repository is now offered too.
      await _create(tester, rig, 'Journal');
      expect(
        find.byKey(const Key('webwork-location-github:acme/notes')),
        findsOneWidget,
      );
      pickers.nextDirectory = dir.path;
      await tester.tap(
        find.byKey(const Key('webwork-location-elsewhere-localFolder')),
      );
      await _settle(tester);
      await _confirmCreate(tester);
      expect(Directory(local).existsSync(), isTrue);
      expect(rig.app.workspace.documents.keys, contains(local));

      // ── Open both, in a fresh session over the same registry: the same
      // command, starting from the registered places.
      rig = await _rig(tester, github, pickers, locations);
      unawaited(rig.actions.openDocument(_context(tester)));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('webwork-location-${dir.path}')), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('webwork-location-github:acme/notes')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('webwork-github-locator')))
            .controller!
            .text,
        'github:acme/notes/',
      );
      await _typeLocator(tester, remote);
      expect(rig.app.workspace.documents.keys, [remote]);

      pickers
        ..nextFile = null
        ..nextDirectory = local;
      unawaited(rig.actions.openDocument(_context(tester)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('webwork-location-${dir.path}')));
      await _settle(tester);
      expect(
        pickers.startedAt.last,
        dir.path,
        reason: 'the native dialog starts at the registered folder',
      );
      expect(rig.app.workspace.documents.keys, containsAll([remote, local]));
    },
  );
}
