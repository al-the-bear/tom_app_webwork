/// A workspace of documents on one branch of a [FakeGitHubServer], with two
/// devices over it: the poller that owns the documents and a peer that moves
/// them.
///
/// Shared by the suites that measure what a scheduler tick costs the real
/// backend, which need the same two-client arrangement and differ only in what
/// the peer does.
library;

import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import 'package:tom_github_api/testing.dart';

import 'section_fixtures.dart';

const idRoot = 'c11c0de0-0000-4a5b-8c6d-000000000001';
const idIntro = 'c11c0de0-0000-4a5b-8c6d-000000000002';
const idTasks = 'c11c0de0-0000-4a5b-8c6d-000000000003';

const slug = 'al-the-bear/docs';
const branchRef = 'heads/main';

final t0 = DateTime.utc(2026, 8, 2, 9);
DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

String locatorFor(int n) => 'github:$slug/library/doc$n.webwork';

WebworkDocument seedDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    created: t0,
    modified: t0,
    children: [
      WebworkChild(ref: WebworkRef(sectionId: idIntro)),
      WebworkChild(ref: WebworkRef(sectionId: idTasks)),
    ],
  ));
  for (final id in const [idIntro, idTasks]) {
    doc.attachSection(WebworkSection(
      id: id,
      headline: id == idIntro ? 'Introduction' : 'Open Tasks',
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {'text': 'original ${id == idIntro ? 'intro' : 'tasks'}'},
    ));
  }
  return doc;
}

String textOf(WebworkDocument doc, String id) =>
    doc.sections[id]!.content['text'] as String;

/// Edits a section through the D2 §2.3 mutation API and pins its stamp, so the
/// §8.3 merge orders versions by the fixture's clock and not by the machine's.
void editInPlace(WebworkOpenDocument open, String id, String body,
    {required DateTime when}) {
  final doc = open.document;
  doc.updateContent(id, {...doc.sections[id]!.content, 'text': body});
  doc.putSection(WebworkSection(
    id: id,
    headline: doc.sections[id]!.headline,
    type: doc.sections[id]!.type,
    created: doc.sections[id]!.created,
    modified: when,
    content: doc.sections[id]!.content,
  ));
}

/// One device: its own backend instance over a server it shares with the other.
///
/// Separate instances are the point rather than tidiness — a head cache, a
/// conditional-read ETag and a record of "what I myself wrote" are all
/// per-client state, and a test that shared them would be one device pretending
/// to be two.
({WebworkGitHubStorage storage, WebworkDocumentStore store}) device(
  FakeGitHubServer server,
) {
  final storage = WebworkGitHubStorage.withClient(GitHubApiClient(
    token: 'test-token',
    httpClient: server.client,
    baseUrl: FakeGitHubServer.baseUrl,
    minMutativeInterval: Duration.zero,
  ));
  return (
    storage: storage,
    store: WebworkDocumentStore(
      backends: [storage],
      codecs: const [WebworkBundleDocumentCodec()],
    ),
  );
}

/// The open document behind a document unit — the same accessor the live L7
/// declares, for the same reason: a test asserts what converged, and the engine
/// deliberately exposes a unit rather than a document.
extension SyncEngineDocument on WebworkSyncEngine {
  WebworkOpenDocument get open => (unit as WebworkDocumentSyncUnit).open;
}

/// A whole workspace on one branch: the documents, the poller that owns them,
/// and the peer that moves one of them.
///
/// A class rather than a `setUp` closure because the size is a *variable* in
/// one of the tests below — the claim that a tick's cost does not scale with
/// the workspace cannot be made from a fixture pinned at three.
class Workspace {
  final FakeGitHubServer server;
  final ({WebworkGitHubStorage storage, WebworkDocumentStore store}) a;
  final ({WebworkGitHubStorage storage, WebworkDocumentStore store}) b;
  final WebworkSyncScheduler scheduler;
  final Map<String, WebworkSyncEngine> engines;
  final List<String> locators;

  Workspace._(
      this.server, this.a, this.b, this.scheduler, this.engines, this.locators);

  WebworkSyncEngine get moved => engines[locators[1]]!;

  /// B moves the middle document, with the replica lag armed so that A's next
  /// [staleReads] ref reads are answered with the sha the branch held before
  /// B's commit.
  Future<void> peerMovesTheMiddleOne({int staleReads = 1}) async {
    final open = await b.store.open(locators[1]);
    editInPlace(open, idIntro, 'B moved the middle one', when: at(4));
    server.staleRefReads = staleReads;
    await b.store.save(open, now: at(4));
    // Disarmed for subsequent writes; the budget already granted stands.
    server.staleRefReads = 0;
  }

  /// B moves every document, one commit each, with no replica lag.
  Future<void> peerMovesEveryOne() async {
    for (final locator in locators) {
      final open = await b.store.open(locator);
      editInPlace(open, idIntro, 'B moved this one', when: at(4));
      await b.store.save(open, now: at(4));
    }
  }

  /// Ref reads since position [from] in the request log.
  int refReadsSince(int from) => server.requestLog
      .skip(from)
      .where((r) => r == 'GET /repos/$slug/git/ref/$branchRef')
      .length;

  Future<void> dispose() async {
    await scheduler.dispose();
    for (final engine in engines.values) {
      await engine.dispose();
    }
    a.store.close();
    b.store.close();
  }
}

Future<Workspace> workspace({int documents = 3}) async {
  final server = FakeGitHubServer();
  server.repo(slug);
  final a = device(server);
  final b = device(server);
  final locators = [for (var n = 1; n <= documents; n++) locatorFor(n)];

  for (final locator in locators) {
    await a.store.create(locator, seedDoc(), now: t0);
  }
  // A is a background poller: by the time it next reads, the interval in which
  // it would refuse to believe a read that retracts its own write is long gone.
  // Closing it here is what makes the suite test the loop rather than the
  // discriminator `wonecodeprpb5` already covers.
  a.storage.refReplicaWindow = Duration.zero;

  final scheduler = WebworkSyncScheduler();
  final engines = <String, WebworkSyncEngine>{};
  for (final locator in locators) {
    final engine = WebworkSyncEngine(
      unit: WebworkDocumentSyncUnit(
        store: a.store,
        open: await a.store.open(locator),
      ),
      journal: TomMemoryCommitJournal(),
    );
    engines[locator] = engine;
    scheduler.add(engine);
  }
  return Workspace._(server, a, b, scheduler, engines, locators);
}
