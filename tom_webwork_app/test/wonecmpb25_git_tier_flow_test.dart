/// wonecmpb25 — the desktop root reaches git repositories (D3 §2.5): one on a
/// server, and one in a folder on this computer.
///
/// Driven through the same commands and location picker as the other tiers:
/// New, the git dialog, a save, a sync pass that brings in another device's
/// change, and Open from the place the first command registered. The server
/// is `tom_git`'s in-memory git server; the folder repository is a real one on
/// disk, opened in place, whose checked-out branch Webwork reads and refuses
/// to write.
///
/// The native directory dialog is the one thing a widget test cannot answer,
/// so it is stood in for through `WebworkNativeFilePickers`.
///
/// **Deadline.** `WebworkFileActions` can spawn a child (the print
/// opener), so this file states its own harness bound (seam TEST-DEADLINE),
/// though no case here prints; [_finish] bounds a command at
/// [_commandPolls] × 20 ms, well inside the harness bound.
@Timeout(Duration(seconds: 120))
library;

import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/git.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:tom_git/io.dart';
import 'package:tom_git/testing.dart';
import 'package:tom_git/tom_git.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_app/src/file_actions.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart'
    show WebworkFileActions, WebworkNativeFilePickers;
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// The native directory dialog, answering whatever the test queued.
class _Pickers extends WebworkNativeFilePickers {
  String? nextDirectory;

  @override
  Future<String?> directory({String? initialDirectory}) async => nextDirectory;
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
    '${dir.path}/ztmp/wonecmpb25',
  )..createSync(recursive: true)).createTempSync('app-');
}

TomGitStorage _gitStorage(GitMemoryServer server) => TomGitStorage(
  openClone: tomGitMemoryClones(),
  openLocal: tomGitLocalRepositories(),
  client: server.client,
  committer: () => (name: 'Ada', email: ''),
  commitMessagePrefix: webworkCommitMessagePrefix,
);

typedef _Rig = ({
  WebworkAppState app,
  WebworkFileActions actions,
  TomSyncScheduler scheduler,
});

Future<_Rig> _rig(
  WidgetTester tester,
  GitMemoryServer server,
  _Pickers pickers,
  TomLocationRegistry locations,
) async {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final lifecycle = WebworkLifecycleController(
    keys: keys,
    backends: [const TomLocalFileSystemStorage(), _gitStorage(server)],
  );
  final scheduler = TomSyncScheduler();
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: lifecycle,
    keys: keys,
    sync: WebworkSyncController(
      scheduler: scheduler,
      journal: TomMemoryCommitJournal(),
      documentStore: lifecycle.store,
    ),
  );
  addTearDown(() async {
    app.dispose();
    await scheduler.dispose();
    lifecycle.close();
  });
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
  return (app: app, actions: actions, scheduler: scheduler);
}

BuildContext _context(WidgetTester tester) =>
    tester.element(find.byType(WebworkShell));

/// How many 20 ms polls [_finish] gives a command before it is a failure.
const _commandPolls = 1500;

/// Waits for [command], pumping frames and letting real IO run until it
/// completes, then settles the UI. Its errors are the test's.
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

/// Lets real IO run until [ready] holds, then settles the UI.
Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; !ready() && i < _commandPolls; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  if (!ready()) fail('the condition never held');
  await tester.pumpAndSettle();
}

Future<void> _fillCreate(WidgetTester tester, String title) async {
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('webwork-create-title')), title);
  await tester.tap(find.byKey(const Key('webwork-create-location')));
  await tester.pumpAndSettle();
}

String _field(WidgetTester tester, String key) => tester
    .widget<TextField>(
      find.descendant(
        of: find.byKey(Key(key)),
        matching: find.byType(TextField),
      ),
    )
    .controller!
    .text;

/// Fills the git dialog's fields that are given and confirms it.
Future<void> _gitDialog(
  WidgetTester tester, {
  String? repository,
  String? branch,
  String? path,
}) async {
  if (repository != null) {
    await tester.enterText(
      find.byKey(const Key('tom-storage-git-repository')),
      repository,
    );
  }
  if (branch != null) {
    await tester.enterText(
      find.byKey(const Key('tom-storage-git-branch')),
      branch,
    );
  }
  if (path != null) {
    await tester.enterText(find.byKey(const Key('tom-storage-git-path')), path);
  }
  await tester.tap(find.byKey(const Key('tom-storage-git-locator-confirm')));
  await tester.pump();
}

/// The text of `<path>` on [branch] of [repo], or null.
Future<String?> _fileAt(GitRepository repo, String branch, String path) async {
  final tip = await repo.refs.read('refs/heads/$branch');
  if (tip == null) return null;
  final entry = await repo.entryAt((await repo.readCommit(tip)).tree, path);
  if (entry == null) return null;
  return utf8.decode(await repo.readBlob(entry.id));
}

void main() {
  testWidgets('WONECMPB25-A1: a document created in a git repository on a '
      'server is saved there, takes in another device\'s change on a sync '
      'pass, and opens again from the place its creation registered', (
    tester,
  ) async {
    final server = GitMemoryServer();
    final url = server.url.toString();
    final pickers = _Pickers();
    final locations = TomInMemoryLocationRegistry();

    // ── New: the picker offers a git repository on a server.
    var rig = await _rig(tester, server, pickers, locations);
    var command = rig.actions.newDocument(_context(tester));
    await _fillCreate(tester, 'Plan');
    await tester.tap(find.byKey(const Key('tom-storage-elsewhere-git')));
    await tester.pumpAndSettle();
    expect(
      _field(tester, 'tom-storage-git-path'),
      'Plan.webwork',
      reason: 'the name and the format are filled in',
    );
    await _gitDialog(tester, repository: url, path: 'notes/Plan.webwork');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-create-confirm')));
    await _finish(tester, command);

    final locator = 'git:$url::notes/Plan.webwork';
    expect(rig.app.workspace.documents.keys, contains(locator));
    final manifest = await _fileAt(
      server.repository,
      'main',
      'notes/Plan.webwork/webwork.yaml',
    );
    expect(manifest, isNotNull, reason: 'the bundle was committed to main');
    final tip = await server.repository.refs.read('refs/heads/main');
    final commit = await server.repository.readCommit(tip!);
    expect(commit.author.name, 'Ada');
    expect(commit.message, startsWith(webworkCommitMessagePrefix));
    expect(
      locations.locations.map((l) => l.locator),
      contains('git:$url::notes'),
      reason: 'the folder the document is in is registered',
    );

    // ── Save an edit: it lands on the server.
    final open = rig.app.workspace.handleFor(locator)!;
    final rootId = open.document.rootId;
    open.document.updateHeadline(rootId, 'Plan, revised');
    await _finish(tester, rig.app.lifecycle.save(open));
    final other = WebworkDocumentStore(backends: [_gitStorage(server)]);
    addTearDown(other.close);
    final fetched = await tester.runAsync(() => other.open(locator));
    expect(fetched!.document.sections[rootId]!.headline, 'Plan, revised');

    // ── Another device changes it; a sync pass brings the change in.
    fetched.document.updateHeadline(rootId, 'Plan, from the other device');
    await tester.runAsync(() => other.save(fetched));
    await _finish(tester, rig.app.sync.syncNow(locator: locator));
    await _until(
      tester,
      () =>
          open.document.sections[rootId]!.headline ==
          'Plan, from the other device',
    );

    // ── Open, in a fresh session, from the registered place.
    rig = await _rig(tester, server, pickers, locations);
    command = rig.actions.openDocument(_context(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('tom-storage-location-git:$url::notes')));
    await tester.pumpAndSettle();
    expect(_field(tester, 'tom-storage-git-repository'), url);
    expect(_field(tester, 'tom-storage-git-path'), 'notes');
    await _gitDialog(tester, path: 'notes/Plan.webwork');
    await _finish(tester, command);
    expect(rig.app.workspace.documents.keys, [locator]);
    expect(
      rig.app.workspace.documents[locator]!.sections[rootId]!.headline,
      'Plan, from the other device',
    );
  });

  testWidgets('WONECMPB25-A2: a git repository on this computer is opened in '
      'place: its checked-out branch is refused for a save, with the reason, '
      'and another branch is written beside it and registered with its '
      'branch', (tester) async {
    final dir = _scratch();
    addTearDown(() => dir.deleteSync(recursive: true));
    final folder = '${dir.path}/notes';
    final repo = gitOpenDirectory('$folder/.git', create: true);
    File('$folder/.git/config').writeAsStringSync(
      '[core]\n\trepositoryformatversion = 0\n\tbare = false\n',
    );
    final tree = await tester.runAsync(
      () => repo.editTree(null, writes: {'readme.md': utf8.encode('hi')}),
    );
    final first = await tester.runAsync(
      () => repo.commit(
        tree: tree!,
        parents: [],
        message: 'init',
        author: GitPerson(name: 'T', email: 't@x', seconds: 1700000000),
      ),
    );
    await tester.runAsync(() => repo.refs.write('refs/heads/main', first!));

    final server = GitMemoryServer();
    final pickers = _Pickers()..nextDirectory = folder;
    final locations = TomInMemoryLocationRegistry();
    final rig = await _rig(tester, server, pickers, locations);
    final repository = Uri.directory(folder).toString();

    // ── The checked-out branch: refused, and the storage layer says why.
    var command = rig.actions.newDocument(_context(tester));
    await _fillCreate(tester, 'Journal');
    await tester.tap(find.byKey(const Key('tom-storage-elsewhere-localGit')));
    await tester.pumpAndSettle();
    expect(_field(tester, 'tom-storage-git-repository'), repository);
    expect(find.byKey(const Key('tom-storage-git-local-note')), findsOneWidget);
    await _gitDialog(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-create-confirm')));
    await _until(
      tester,
      () => find.byKey(const Key('tom-storage-failure')).evaluate().isNotEmpty,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('tom-storage-failure-why')))
          .data,
      allOf(contains('"main"'), contains('checked out')),
    );
    await tester.tap(find.byKey(const Key('tom-storage-failure-close')));
    await _finish(tester, command);
    final mainTip = await tester.runAsync(
      () => repo.refs.read('refs/heads/main'),
    );
    expect(mainTip, first, reason: 'the checked-out branch did not move');

    // ── Another branch: written in place, in git's own layout.
    command = rig.actions.newDocument(_context(tester));
    await _fillCreate(tester, 'Journal');
    await tester.tap(find.byKey(const Key('tom-storage-elsewhere-localGit')));
    await tester.pumpAndSettle();
    await _gitDialog(tester, branch: 'webwork');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-create-confirm')));
    await _finish(tester, command);

    final locator = 'git:$repository#webwork::Journal.webwork';
    expect(rig.app.workspace.documents.keys, contains(locator));
    final manifest = await tester.runAsync(
      () => _fileAt(
        GitLocalRepository.open(folder).repository,
        'webwork',
        'Journal.webwork/webwork.yaml',
      ),
    );
    expect(manifest, isNotNull);
    expect(
      locations.locations.map((l) => l.locator),
      contains('git:$repository#webwork::'),
      reason: 'the branch saved to is part of the place',
    );
    expect(
      locations.locations
          .firstWhere((l) => l.locator == 'git:$repository#webwork::')
          .displayName,
      'notes (webwork)',
    );
  });
}
