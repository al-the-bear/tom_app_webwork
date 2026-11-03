/// wonecmpc10 — a git folder's D11 collaboration file, end to end.
///
/// A git folder (D3 §2.5) cannot hold the plaintext sidecar, so its
/// annotations live in the encrypted `collaboration.webwork.kdbx`, built by the
/// desktop store factory over `TomGitStorage` and kept in step by its D28 sync
/// unit. Two devices share one repository — `tom_git`'s in-memory server, and a
/// bare repository on disk opened in place — and each runs exactly what a
/// desktop host builds: the factory's store, the unit factory's unit, an
/// engine. Annotations are written the way the D11 §8.1 panel writes them
/// (`WebworkCommentEdit.add`).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/git.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:tom_git/io.dart';
import 'package:tom_git/testing.dart';
import 'package:tom_git/tom_git.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';

const _root = 'a0000000-0000-4000-8000-000000000001';
const _section = 'a0000000-0000-4000-8000-000000000002';

/// What one device runs for one folder.
typedef _Device = ({
  WebworkDocumentStore documents,
  WebworkAnnotationStore store,
  TomSyncEngine engine,
});

/// The shape a desktop host builds, over [git]: its storage tiers, the
/// annotation-store factory and the collaboration sync-unit factory.
Future<_Device> _device(TomGitStorage git, String folder) async {
  final keys = TomKdbxKeyProvider(
    defaultKey: Credentials(ProtectedValue.fromString('wonecmpc10')),
  );
  final backends = <TomStorage>[git];
  final documents = WebworkDocumentStore(backends: backends);
  final scope = WebworkAnnotationScope(folder);
  final result = await webworkAnnotationStores(
    keys: keys,
    tokens: TomInMemoryTokenSource(const {}),
    journalMedium: TomMemoryBundleMedium(),
    storageBackends: backends,
  )(scope, WebworkAnnotationBackend.sidecar, null);
  final store = result.store;
  await store.load();
  final unit = webworkCollaborationSyncUnits(documents: documents, keys: keys)(
    scope,
    store,
    result.container!.form,
  )!;
  final engine = TomSyncEngine(unit: unit, journal: TomMemoryCommitJournal());
  addTearDown(() async {
    await engine.dispose();
    await store.dispose();
    documents.close();
  });
  return (documents: documents, store: store, engine: engine);
}

WebworkComment _comment(String id, String body, String author) =>
    WebworkComment(
      id: id,
      author: author,
      body: body,
      created: DateTime.utc(2026, 11, 3),
    );

Set<String> _bodies(WebworkAnnotationStore store) =>
    store.annotationsFor(_section).comments.map((c) => c.body).toSet();

/// Lets the store's change event reach the unit.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

/// The scenario, over [repository] (a `git:` repository part, branch
/// included) and the storage each device reaches it through.
Future<void> _scenario({
  required String repository,
  required String path,
  required TomGitStorage Function() storage,
  required Future<List<String>> Function() filesOnMain,
}) async {
  final folderPath = path.contains('/')
      ? path.substring(0, path.lastIndexOf('/'))
      : '';
  final locator = '$repository::$path';
  final folder = WebworkAnnotationScope.forDocument(locator).folder;
  expect(folder, '$repository::$folderPath');

  // Device A creates the document in the git folder.
  final a = await _device(storage(), folder);
  await a.documents.create(
    locator,
    WebworkDocument.of(
      rootId: _root,
      sections: [
        WebworkSection(
          id: _root,
          headline: 'Plan',
          type: WebworkSectionType.container,
          children: const [WebworkChild(ref: WebworkRef(sectionId: _section))],
        ),
        WebworkSection(
          id: _section,
          headline: 'Goals',
          type: WebworkSectionType.text,
        ),
      ],
    ),
  );

  // A writes a comment the way the §8.1 panel does, and syncs.
  final edit = await WebworkCommentEdit.add(
    a.store,
    _section,
    _comment('c0000000-0000-4000-8000-0000000000a1', 'from A', 'ada'),
  );
  expect(edit.annotationId, 'c0000000-0000-4000-8000-0000000000a1');
  await a.store.flush();
  await _settle();
  expect((await a.engine.syncNow()).state, TomSyncState.clean);

  // The file is the encrypted form, in the folder the document is in.
  final collaboration = folderPath.isEmpty
      ? WebworkCollaborationFiles.kdbx
      : '$folderPath/${WebworkCollaborationFiles.kdbx}';
  expect(await filesOnMain(), contains(collaboration));
  expect(
    await filesOnMain(),
    isNot(contains(WebworkCollaborationFiles.yaml)),
    reason: 'a git folder cannot hold the plaintext sidecar',
  );

  // Device B opens the document and reads the comment back.
  final b = await _device(storage(), folder);
  final opened = await b.documents.open(locator);
  expect(opened.document.sections[_section]!.headline, 'Goals');
  await b.engine.syncNow();
  expect(_bodies(b.store), {'from A'});

  // Both write at once; a sync pass on each converges both.
  await WebworkCommentEdit.add(
    a.store,
    _section,
    _comment('c0000000-0000-4000-8000-0000000000a2', 'A again', 'ada'),
  );
  await WebworkCommentEdit.add(
    b.store,
    _section,
    _comment('c0000000-0000-4000-8000-0000000000b1', 'from B', 'bob'),
  );
  await a.store.flush();
  await b.store.flush();
  await _settle();
  await a.engine.syncNow();
  await b.engine.syncNow();
  await a.engine.syncNow();
  final all = {'from A', 'A again', 'from B'};
  expect(_bodies(a.store), all);
  expect(_bodies(b.store), all);
  expect(a.engine.status.state, TomSyncState.clean);
  expect(b.engine.status.state, TomSyncState.clean);
}

/// The paths of every file on [repository]'s `main`.
Future<List<String>> _files(GitRepository repository) async {
  final tip = await repository.refs.read('refs/heads/main');
  if (tip == null) return const [];
  final commit = await repository.readCommit(tip);
  return [
    for (final entry in await repository.listFiles(commit.tree, '')) entry.path,
  ];
}

TomGitStorage _memoryStorage(GitMemoryServer server) => TomGitStorage(
  openClone: tomGitMemoryClones(),
  openLocal: tomGitLocalRepositories(),
  client: server.client,
  committer: () => (name: 'Tester', email: ''),
  commitMessagePrefix: webworkCommitMessagePrefix,
);

Directory _scratch() {
  var dir = Directory.current;
  while (!Directory('${dir.path}/ztmp').existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('no ztmp above ${Directory.current.path}');
    }
    dir = parent;
  }
  return Directory('${dir.path}/ztmp/wonecmpc10')..createSync(recursive: true);
}

void main() {
  group('a git folder on a server', () {
    test('WONECMPC10-1: a folder in the repository holds the collaboration '
        'file, and two devices converge on it', () async {
      final server = GitMemoryServer();
      await _scenario(
        repository: 'git:${server.url}',
        path: 'notes/Plan.webwork',
        storage: () => _memoryStorage(server),
        filesOnMain: () => _files(server.repository),
      );
    });

    test('WONECMPC10-2: a folder at the repository root puts the file at the '
        'root', () async {
      final server = GitMemoryServer();
      await _scenario(
        repository: 'git:${server.url}',
        path: 'Plan.webwork',
        storage: () => _memoryStorage(server),
        filesOnMain: () => _files(server.repository),
      );
    });
  });

  group('a bare repository on disk, opened in place', () {
    late Directory dir;
    late String bare;

    setUp(() {
      dir = _scratch().createTempSync('bare-');
      bare = '${dir.path}/notes.git';
      gitOpenDirectory(bare, create: true);
      File('$bare/config').writeAsStringSync(
        '[core]\n\trepositoryformatversion = 0\n\tbare = true\n',
      );
    });
    tearDown(() => dir.deleteSync(recursive: true));

    TomGitStorage local() => TomGitStorage(
      openClone: tomGitMemoryClones(),
      openLocal: tomGitLocalRepositories(),
      client: GitMemoryServer().client,
      committer: () => (name: 'Tester', email: ''),
      commitMessagePrefix: webworkCommitMessagePrefix,
    );

    test('WONECMPC10-3: a folder in the repository', () async {
      await _scenario(
        repository: 'git:${Uri.directory(bare)}#main',
        path: 'notes/Plan.webwork',
        storage: local,
        filesOnMain: () => _files(gitOpenDirectory(bare)),
      );
    });

    test('WONECMPC10-4: the repository root', () async {
      await _scenario(
        repository: 'git:${Uri.directory(bare)}#main',
        path: 'Plan.webwork',
        storage: local,
        filesOnMain: () => _files(gitOpenDirectory(bare)),
      );
    });
  });
}
