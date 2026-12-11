/// woneprp5 — the live GitHub storage backend (D3 §2.3).
///
/// The five requirements of the todo, each with the assertions that make it
/// checkable:
///
/// 1. **AUTH** — the credential comes from the KDBX-backed [TomTokenSource],
///    never from plaintext settings, and is resolved lazily.
/// 2. **READ** — a document's parts list and read back in *both* serializations:
///    the single-file `.webwork.kdbx` container and the directory-shaped YAML
///    bundle with its per-section files, manifest and `.history/`.
/// 3. **WRITE** — a save is **one commit** carrying every changed part, under
///    branch-HEAD compare-and-swap.
/// 4. **RETRY** — a lost race is re-read, re-merged per section UUID by the
///    existing [webworkMergeDocuments], and retried, bounded at
///    [WebworkDocumentStore.maxAttempts].
/// 5. **LIMITS** — rate-limit backoff, and head checks batched so several
///    documents on one branch cost one read.
///
/// Everything here runs against [FakeGitHubServer], an in-memory but genuinely
/// content-addressed git object store. That is what lets the CAS be *proved*
/// rather than simulated: a subtree sha moves exactly when its content does,
/// and a non-fast-forward ref update is refused, both for the same reasons the
/// real API does it. The live counterpart is
/// `woneprp5_github_storage_live_test.dart`.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import 'package:tom_github_api/testing.dart';

import 'support/section_fixtures.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000001';
const idIntro = '7f3c9e21-2222-4a5b-8c6d-000000000002';
const idTasks = '7f3c9e21-3333-4a5b-8c6d-000000000003';

final t0 = DateTime.utc(2026, 7, 20, 12);

/// A changeset payload. The content is irrelevant to the tests that use it —
/// they are asserting that the write is *refused*, so what it would have
/// written only has to be well-formed bytes.
Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));

WebworkDocument sampleDoc() {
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
  doc.attachSection(WebworkSection(
    id: idIntro,
    headline: 'Introduction',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: {'text': 'Hello world.'},
  ));
  doc.attachSection(WebworkSection(
    id: idTasks,
    headline: 'Open Tasks',
    type: WebworkSectionType.todo,
    created: t0,
    modified: t0,
    content: {
      'items': [
        {'id': 't1', 'title': 'Write spec', 'status': 'not-started'},
      ],
    },
  ));
  return doc;
}

/// Edits one section's body and stamps it [at], which is what the per-UUID
/// merge orders concurrent versions by.
WebworkDocument edited(
  WebworkDocument doc,
  String sectionId,
  Map<String, Object?> content, {
  required DateTime at,
}) {
  final section = doc.sections[sectionId]!;
  return WebworkDocument.of(
    rootId: doc.rootId,
    preferences: doc.preferences.clone(),
    sections: [
      for (final other in doc.sections.values)
        if (other.id == sectionId)
          WebworkSection(
            id: section.id,
            headline: section.headline,
            type: section.type,
            categories: section.categories,
            created: section.created,
            modified: at,
            children: section.children,
            content: content,
          )
        else
          other.clone(),
    ],
  );
}

/// A backend over the fake server, plus a store that speaks both formats.
({
  FakeGitHubServer server,
  TomGitHubStorage storage,
  WebworkDocumentStore store,
}) harness({String defaultBranch = 'main', DateTime Function()? clock}) {
  final server = FakeGitHubServer();
  server.repo('al-the-bear/docs').defaultBranch = defaultBranch;
  final storage = TomGitHubStorage.withClient(
    GitHubApiClient(
      token: 'test-token',
      httpClient: server.client,
      baseUrl: FakeGitHubServer.baseUrl,
      minMutativeInterval: Duration.zero,
    ),
    clock: clock,
  );
  final store = WebworkDocumentStore(
    backends: [storage],
    codecs: [
      const WebworkBundleDocumentCodec(),
      WebworkKdbxDocumentCodec(
        keys: TomKdbxKeyProvider(
          defaultKey: Credentials(ProtectedValue.fromString('test-key')),
        ),
      ),
    ],
  );
  return (server: server, storage: storage, store: store);
}

/// [open] holding [document] instead — the same revision and ancestor, with
/// a different working copy. A handle's document is final (D2 §7: a merge
/// edits it in place), so a test that stands in for another device's edit
/// builds the handle that device would hold.
WebworkOpenDocument handleWith(
  WebworkOpenDocument open,
  WebworkDocument document,
) =>
    WebworkOpenDocument(
      locator: open.locator,
      document: document,
      head: open.head,
      base: open.base,
    );

void main() {
  // ── Requirement 2 (locators) ─────────────────────────────────────────────

  group('woneprp5 locator (D3 §2.2)', () {
    test(
        'WONEPRP5-01: a locator without @branch defers to the repository '
        'default rather than guessing "main" [0727]', () {
      final loc = TomGitHubLocator.parse(
        'github:al-the-bear/docs/notes/handbook.webwork',
      );
      expect(loc.owner, 'al-the-bear');
      expect(loc.repo, 'docs');
      expect(loc.path, 'notes/handbook.webwork');
      expect(loc.branch, isNull);
      expect(loc.isResolved, isFalse);
      // Naming a ref without knowing the branch would address the wrong one.
      expect(() => loc.refName, throwsStateError);
      expect(() => loc.repoKey, throwsStateError);
    });

    test('WONEPRP5-02: an explicit branch round-trips through toString [0727]',
        () {
      const raw = 'github:al-the-bear/docs@release/handbook.webwork.kdbx';
      final loc = TomGitHubLocator.parse(raw);
      expect(loc.branch, 'release');
      expect(loc.refName, 'heads/release');
      expect(loc.repoKey, 'al-the-bear/docs@release');
      expect(loc.toString(), raw);
      expect(TomGitHubLocator.parse(loc.toString()), loc);
    });

    test('WONEPRP5-03: malformed locators are rejected, not guessed at [0727]',
        () {
      for (final bad in [
        'https://github.com/a/b/c.webwork',
        'github:owner',
        'github:owner/repo',
        'github:owner/repo/',
        'github:/repo/x.webwork',
        'github:owner/@main/x.webwork',
        'github:owner/repo@/x.webwork',
      ]) {
        expect(
          () => TomGitHubLocator.parse(bad),
          throwsA(isA<FormatException>()),
          reason: bad,
        );
      }
    });

    test(
        'WONEPRP5-04: the backend resolves the repository default branch from '
        'the API, once per repository [0727]', () async {
      final h = harness(defaultBranch: 'trunk');
      h.server.commitFiles(
        'al-the-bear/docs',
        {'a.txt': 'on trunk'},
        branch: 'trunk',
      );
      // A bare locator must find the document on `trunk`, not on `main`.
      final head = await h.storage
          .headOf('github:al-the-bear/docs/notes/x.webwork.kdbx');
      expect(head, isNull, reason: 'that path does not exist yet');
      final repoReads = h.server.requestLog
          .where((r) => r == 'GET /repos/al-the-bear/docs')
          .length;
      expect(repoReads, 1);

      await h.storage.headOf('github:al-the-bear/docs/notes/y.webwork.kdbx');
      expect(
        h.server.requestLog
            .where((r) => r == 'GET /repos/al-the-bear/docs')
            .length,
        1,
        reason: 'the default branch is cached for the session',
      );
    });
  });

  // ── Requirement 1 ────────────────────────────────────────────────────────

  group('woneprp5 auth (requirement 1)', () {
    test(
        'WONEPRP5-05: the token is taken from the token source, lazily, and '
        'its absence is a typed prompt-me error [0727]', () async {
      final source = TomInMemoryTokenSource();
      // Constructing the backend must not require a credential — the app wires
      // storage up long before the user opens anything from GitHub.
      final storage = TomGitHubStorage(tokens: source);
      await expectLater(
        storage.headOf('github:a/b/x.webwork.kdbx'),
        throwsA(isA<TomTokenRequiredException>()),
      );
      expect(
        source.tokenFor(TomGitHubStorage.host),
        completion(isNull),
      );
    });

    test('WONEPRP5-06: a token never prints its own secret [0727]', () {
      const token = TomToken(host: 'github.com', secret: 'ghp_supersecret');
      expect(token.toString(), isNot(contains('ghp_supersecret')));
    });
  });

  // ── Requirements 2 + 3, YAML bundle ──────────────────────────────────────

  group('woneprp5 bundle directory round-trip (requirements 2, 3)', () {
    const locator = 'github:al-the-bear/docs/notes/handbook.webwork';

    test(
        'WONEPRP5-07: creating a bundle writes every part in ONE commit and '
        'reads back identical [0727]', () async {
      final h = harness();
      // The branch does not exist yet: the first save creates it.
      h.server.repo('al-the-bear/docs');

      final result = await h.store.create(locator, sampleDoc(), now: t0);
      expect(result.attempts, 1);
      expect(result.conflicts, isEmpty);

      // One commit — not one per part.
      expect(h.server.commits.length, 1);
      final paths = h.server.pathsOn('al-the-bear/docs');
      expect(
        paths,
        containsAll([
          'notes/handbook.webwork/webwork.yaml',
          'notes/handbook.webwork/handbook--7f3c9e21.webwork.yaml',
          'notes/handbook.webwork/introduction--7f3c9e21.webwork.yaml',
          'notes/handbook.webwork/open-tasks--7f3c9e21.webwork.yaml',
        ]),
      );

      final reopened = await h.store.open(locator);
      expect(reopened.document.rootId, idRoot);
      expect(reopened.document.sections.keys.toSet(),
          {idRoot, idIntro, idTasks});
      expect(reopened.document.sections[idIntro]!.content['text'],
          'Hello world.');
      expect(reopened.head, result.head);
    });

    test(
        'WONEPRP5-08: list() enumerates the parts with per-part revisions '
        '[0727]', () async {
      final h = harness();
      await h.store.create(locator, sampleDoc(), now: t0);

      final entries = await h.storage.list(locator);
      expect(entries.map((e) => e.path), contains('webwork.yaml'));
      expect(entries.every((e) => e.kind == TomEntryKind.file), isTrue);
      expect(entries.every((e) => e.revision != null), isTrue);
      // Paths are bundle-relative, not repository-relative: the codec reads a
      // medium, and a medium is rooted at the container.
      expect(entries.every((e) => !e.path.startsWith('notes/')), isTrue);
    });

    test(
        'WONEPRP5-09: the head is the container subtree sha — it moves when a '
        'part changes and stands still when the rest of the repo does [0727]',
        () async {
      final h = harness();
      var open = await h.store.open(locator).catchError(
            (_) => WebworkOpenDocument(locator: locator, document: sampleDoc()),
          );
      final first = await h.store.save(open, now: t0);

      // Something else in the repository moves. The document did not change,
      // so its head must not either.
      h.server.commitFiles('al-the-bear/docs', {'README.md': 'unrelated'});
      expect(await h.storage.headOf(locator), first.head);

      // Now the document itself changes.
      open = handleWith(open, edited(
        open.document,
        idIntro,
        {'text': 'Hello again.'},
        at: t0.add(const Duration(minutes: 5)),
      ));
      final second = await h.store.save(open, now: t0);
      expect(second.head, isNot(first.head));
      expect(await h.storage.headOf(locator), second.head);
    });

    test(
        'WONEPRP5-10: a second save rewrites only what changed and snapshots '
        'the old part into .history/ [0727]', () async {
      final h = harness();
      var open = WebworkOpenDocument(locator: locator, document: sampleDoc());
      await h.store.save(open, now: t0);
      final before = h.server.commits.length;

      open = handleWith(open, edited(
        open.document,
        idIntro,
        {'text': 'Revised.'},
        at: t0.add(const Duration(minutes: 5)),
      ));
      await h.store.save(open, now: t0.add(const Duration(minutes: 5)));

      expect(h.server.commits.length, before + 1,
          reason: 'still one commit per save');
      final paths = h.server.pathsOn('al-the-bear/docs');
      expect(
        paths.where((p) => p.contains('/.history/')),
        isNotEmpty,
        reason: 'the superseded part is retained (spec §8, .history/)',
      );
      expect(
        h.server.fileAt(
          'al-the-bear/docs',
          'notes/handbook.webwork/introduction--7f3c9e21.webwork.yaml',
        ),
        contains('Revised.'),
      );
    });
  });

  // ── Requirements 2 + 3, KDBX ─────────────────────────────────────────────

  group('woneprp5 KDBX single-file round-trip (requirements 2, 3)', () {
    const locator = 'github:al-the-bear/docs/notes/handbook.webwork.kdbx';

    test(
        'WONEPRP5-11: an encrypted container round-trips through the same '
        'backend, unchanged [0727]', () async {
      final h = harness();
      final result = await h.store.create(locator, sampleDoc(), now: t0);
      expect(h.server.commits.length, 1);
      expect(
        h.server.pathsOn('al-the-bear/docs'),
        {'notes/handbook.webwork.kdbx'},
      );

      final reopened = await h.store.open(locator);
      expect(reopened.document.sections.keys.toSet(),
          {idRoot, idIntro, idTasks});
      expect(reopened.document.sections[idTasks]!.type,
          WebworkSectionType.todo);
      expect(reopened.head, result.head);
    });

    test(
        'WONEPRP5-12: the container really is encrypted — the plaintext body '
        'is not in the committed bytes [0727]', () async {
      final h = harness();
      await h.store.create(locator, sampleDoc(), now: t0);
      final raw =
          h.server.bytesAt('al-the-bear/docs', 'notes/handbook.webwork.kdbx');
      expect(raw, isNotNull);
      // latin1 maps every byte to one character, so an ASCII needle survives
      // the decode byte-for-byte and a plaintext leak anywhere in the
      // container would show up here. utf8 would simply throw on the
      // ciphertext and prove nothing.
      final scannable = latin1.decode(raw!);
      expect(scannable, isNot(contains('Hello world.')));
      expect(scannable, isNot(contains('Introduction')));
    });

    test(
        'WONEPRP5-13: list() reports a single-file container as one part at '
        'the container path [0727]', () async {
      final h = harness();
      await h.store.create(locator, sampleDoc(), now: t0);
      final entries = await h.storage.list(locator);
      expect(entries, hasLength(1));
      expect(entries.single.path, TomChangeset.containerPath);
      expect(entries.single.name, 'handbook.webwork.kdbx');
    });

    test('WONEPRP5-14: a missing container is a typed not-found [0727]',
        () async {
      final h = harness();
      h.server.commitFiles('al-the-bear/docs', {'README.md': 'hi'});
      await expectLater(
        h.storage.readBytes(locator),
        throwsA(isA<TomContainerNotFoundException>()),
      );
      expect(await h.storage.headOf(locator), isNull);
    });
  });

  // ── Requirement 4 ────────────────────────────────────────────────────────

  group('woneprp5 compare-and-swap and convergence (requirement 4)', () {
    const locator = 'github:al-the-bear/docs/notes/handbook.webwork';

    test(
        'WONEPRP5-15: a stale expectedHead is refused outright — the inner, '
        'per-document CAS [0727]', () async {
      final h = harness();
      final open = WebworkOpenDocument(locator: locator, document: sampleDoc());
      await h.store.save(open, now: t0);

      await expectLater(
        h.storage.commit(
          locator,
          TomChangeset(writes: {'x.webwork.yaml': _bytes('nope')}),
          expectedHead: 'stale-head-sha',
        ),
        throwsA(isA<TomCasConflictException>()),
      );
      // Nothing was committed.
      expect(
        h.server.pathsOn('al-the-bear/docs'),
        isNot(contains('notes/handbook.webwork/x.webwork.yaml')),
      );
    });

    test(
        'WONEPRP5-16: a deliberately raced save is caught by CAS and '
        'converges through the existing per-UUID merge [0727]', () async {
      final h = harness();

      // Writer A and writer B both open the same document.
      final seed = WebworkOpenDocument(locator: locator, document: sampleDoc());
      await h.store.save(seed, now: t0);
      var a = await h.store.open(locator);
      var b = await h.store.open(locator);
      expect(a.head, b.head);

      // A edits the intro; B edits the todo list. Disjoint sections, so the
      // per-UUID merge must settle them without a conflict.
      a = handleWith(a, edited(a.document, idIntro, {'text': 'A was here.'},
          at: t0.add(const Duration(minutes: 1))));
      b = handleWith(b, edited(
        b.document,
        idTasks,
        {
          'items': [
            {'id': 't1', 'title': 'Write spec', 'status': 'completed'},
          ],
        },
        at: t0.add(const Duration(minutes: 2)),
      ));

      // B lands first. A is still holding the head it opened at, so A's save
      // is a lost race however the interleaving actually happened — which is
      // the point: the CAS is decided by the head A carries, not by timing.
      await h.store.save(b, now: t0.add(const Duration(minutes: 2)));

      // A's save now finds the container moved.
      final result = await h.store.save(a, now: t0.add(const Duration(minutes: 3)));
      expect(result.attempts, 2, reason: 'one lost race, then convergence');
      expect(result.conflicts, isEmpty,
          reason: 'disjoint sections never conflict');

      // Both edits survived, in the container and in A's in-memory handle.
      final converged = await h.store.open(locator);
      expect(converged.document.sections[idIntro]!.content['text'],
          'A was here.');
      expect(
        (converged.document.sections[idTasks]!.content['items']
            as List)[0]['status'],
        'completed',
      );
      expect(a.document.sections[idTasks]!.content['items'], isNotEmpty);
    });

    test(
        'WONEPRP5-17: a same-section race is settled by the merge and the '
        'loser is recorded, not dropped [0727]', () async {
      final h = harness();
      final seed = WebworkOpenDocument(locator: locator, document: sampleDoc());
      await h.store.save(seed, now: t0);
      var a = await h.store.open(locator);
      var b = await h.store.open(locator);

      a = handleWith(a, edited(a.document, idIntro, {'text': 'A wins (later).'},
          at: t0.add(const Duration(minutes: 9))));
      b = handleWith(b, edited(b.document, idIntro, {'text': 'B loses (earlier).'},
          at: t0.add(const Duration(minutes: 2))));

      await h.store.save(b, now: t0.add(const Duration(minutes: 2)));
      final result =
          await h.store.save(a, now: t0.add(const Duration(minutes: 9)));

      expect(result.attempts, 2);
      expect(result.conflicts, isNotEmpty);
      expect(result.conflicts.single.key, idIntro);

      final converged = await h.store.open(locator);
      expect(converged.document.sections[idIntro]!.content['text'],
          'A wins (later).');
      // The loser is retained in history rather than discarded.
      expect(
        h.server
            .pathsOn('al-the-bear/docs')
            .where((p) => p.contains('/.history/')),
        isNotEmpty,
      );
    });

    test(
        'WONEPRP5-18: an unrelated commit on the branch is an outer-CAS loss '
        'and still converges [0727]', () async {
      final h = harness();
      var open = WebworkOpenDocument(locator: locator, document: sampleDoc());
      await h.store.save(open, now: t0);

      open = handleWith(open, edited(open.document, idIntro, {'text': 'Edit.'},
          at: t0.add(const Duration(minutes: 1))));

      // Someone commits elsewhere in the repository between our tree read and
      // our ref update. Our document's object sha has not moved (the inner CAS
      // passes), but the branch has, so GitHub refuses the non-fast-forward.
      h.server.beforeRefUpdate = () => h.server.commitFiles(
            'al-the-bear/docs',
            {'CHANGELOG.md': 'someone else'},
          );

      final result =
          await h.store.save(open, now: t0.add(const Duration(minutes: 1)));
      expect(result.attempts, 2);
      expect(result.conflicts, isEmpty);
      // Both changes are on the branch: the retry rebased onto the new head.
      final paths = h.server.pathsOn('al-the-bear/docs');
      expect(paths, contains('CHANGELOG.md'));
      final reopened = await h.store.open(locator);
      expect(reopened.document.sections[idIntro]!.content['text'], 'Edit.');
    });

    test(
        'WONEPRP5-19: retries are bounded — a container that moves on every '
        'attempt gives up with the merged work intact in the caller [0727]',
        () async {
      final h = harness();
      var open = WebworkOpenDocument(locator: locator, document: sampleDoc());
      await h.store.save(open, now: t0);

      open = handleWith(open, edited(open.document, idIntro, {'text': 'Mine.'},
          at: t0.add(const Duration(minutes: 1))));

      // Re-arm the hook after every firing, so every attempt loses.
      void arm() {
        h.server.beforeRefUpdate = () {
          h.server.commitFiles(
            'al-the-bear/docs',
            {'noise-${h.server.commits.length}.md': 'again'},
          );
          arm();
        };
      }

      arm();

      await expectLater(
        h.store.save(open, now: t0.add(const Duration(minutes: 1))),
        throwsA(
          isA<TomCasExhaustedException>().having(
              (e) => e.attempts, 'attempts', WebworkDocumentStore.maxAttempts),
        ),
      );

      // Nothing was lost: the user's work is in the caller's own open document,
      // where it always was. The exception carries no copy of it — a second
      // reference would only invite a caller to read the stale one.
      expect(open.document.sections[idIntro]!.content['text'], 'Mine.');
    });

    test(
        'WONEPRP5-20: the retry re-serializes rather than resending the '
        'rejected bytes, so the version counter tracks the container [0727]',
        () async {
      final h = harness();
      final seed = WebworkOpenDocument(locator: locator, document: sampleDoc());
      final first = await h.store.save(seed, now: t0);
      var a = await h.store.open(locator);
      var b = await h.store.open(locator);

      b = handleWith(b, edited(b.document, idTasks, {'items': const []},
          at: t0.add(const Duration(minutes: 2))));
      final second = await h.store.save(b, now: t0.add(const Duration(minutes: 2)));
      expect(second.version, first.version + 1);

      a = handleWith(a, edited(a.document, idIntro, {'text': 'Third.'},
          at: t0.add(const Duration(minutes: 3))));
      final third = await h.store.save(a, now: t0.add(const Duration(minutes: 3)));
      expect(third.attempts, 2);
      expect(third.version, second.version + 1,
          reason: 'the re-serialization saw the container B had written');
    });
  });

  // ── Requirement 5 ────────────────────────────────────────────────────────

  group('woneprp5 rate limits and batching (requirement 5)', () {
    test(
        'WONEPRP5-21: heads for several documents on one branch cost one tree '
        'read, and are keyed by the caller\'s own locator string [0727]',
        () async {
      final h = harness();
      await h.store.create(
        'github:al-the-bear/docs/a.webwork.kdbx',
        sampleDoc(),
        now: t0,
      );
      await h.store.create(
        'github:al-the-bear/docs/b.webwork.kdbx',
        sampleDoc(),
        now: t0,
      );

      final before = h.server.requestLog
          .where((r) => r.startsWith('GET /repos/al-the-bear/docs/git/trees'))
          .length;

      // Deliberately mixed: one locator names the branch, one does not. Both
      // must come back under exactly the string they were asked with.
      const bare = 'github:al-the-bear/docs/a.webwork.kdbx';
      const named = 'github:al-the-bear/docs@main/b.webwork.kdbx';
      final heads = await h.storage.headsOf([bare, named]);

      expect(heads.keys.toSet(), {bare, named});
      expect(heads[bare], isNotNull);
      expect(heads[named], isNotNull);

      final after = h.server.requestLog
          .where((r) => r.startsWith('GET /repos/al-the-bear/docs/git/trees'))
          .length;
      expect(after - before, lessThanOrEqualTo(1),
          reason: 'one snapshot serves every document on the branch');
    });

    test(
        'WONEPRP5-22: an unchanged branch is re-checked with a conditional '
        'request that costs no quota [0727]', () async {
      final h = harness();
      const locator = 'github:al-the-bear/docs/a.webwork.kdbx';
      await h.store.create(locator, sampleDoc(), now: t0);

      // Baseline *after* a read, not after the write. A commit caches the tree
      // it just built rather than re-reading the ref for it, so it has no ETag
      // to poll against and the first poll after a write is legitimately a
      // full read. The claim under test is about the poll after that.
      await h.storage.headOf(locator);

      final treeReadsBefore = h.server.requestLog
          .where((r) => r.startsWith('GET /repos/al-the-bear/docs/git/trees'))
          .length;
      final notModifiedBefore = h.server.notModifiedCount;

      await h.storage.headOf(locator);

      expect(h.server.notModifiedCount, greaterThan(notModifiedBefore),
          reason: 'the ref poll was answered 304');
      expect(
        h.server.requestLog
            .where((r) => r.startsWith('GET /repos/al-the-bear/docs/git/trees'))
            .length,
        treeReadsBefore,
        reason: 'a 304 means the cached tree is still good',
      );
    });

    test(
        'WONEPRP5-37: N idle polls cost N requests and N of them are free — '
        "the backend's own tally, not the token's [0918]", () async {
      // The counter this pins exists because the claim could not otherwise be
      // asserted LIVE. `WONEPRP5-22` above proves the same property offline by
      // reading the fake server's `notModifiedCount` — a witness a real GitHub
      // does not provide. The only number a live run can read is the per-TOKEN
      // rate limit, and the live suites share a token while `dart test` runs
      // their files concurrently, so an assertion against it reads every other
      // suite's traffic. `requestCounts` is per backend INSTANCE, which is the
      // scope the question actually has (`woneprpc45`).
      //
      // Cross-checked against the fake's own counter rather than trusted: a
      // tally that agreed with nothing would be a tally that could drift
      // silently, which is the defect this is meant to prevent in the first
      // place.
      final h = harness();
      const locator = 'github:al-the-bear/docs/a.webwork.kdbx';
      await h.store.create(locator, sampleDoc(), now: t0);

      // Baseline after a READ, for WONEPRP5-22's reason: a commit caches the
      // tree it just built, so the first poll after a write has no ETag to
      // poll against and is legitimately a full read.
      final settled = await h.storage.headOf(locator);

      const polls = 5;
      h.storage.resetRequestCounts();
      final serverNotModifiedBefore = h.server.notModifiedCount;
      for (var i = 0; i < polls; i++) {
        expect(await h.storage.headOf(locator), settled,
            reason: 'an idle branch answers the same head every time');
      }
      final counts = h.storage.requestCounts;

      expect(counts.requests, polls,
          reason: 'one conditional ref read per poll — no tree read, no '
              'commit read, and no second ref read to confirm the first');
      expect(counts.notModified, polls,
          reason: 'every one of them was answered 304, which GitHub does not '
              'charge — this IS the "costs no quota" claim, stated in terms a '
              'live run can observe');
      expect(h.server.notModifiedCount - serverNotModifiedBefore, polls,
          reason: "the fake's own count must agree with the client's, or the "
              'new tally is measuring something else');
    });

    test(
        'WONEPRP5-38: the tally counts a retried request twice, because it was '
        'two round trips [0918]', () async {
      // The cost question is "how many times did this client go to the
      // network", not "how many logical calls did it make". A rate-limit retry
      // is a second request and is charged like one, so a tally that collapsed
      // it would under-report exactly the traffic a budget cares about.
      final server = FakeGitHubServer();
      server.repo('al-the-bear/docs');
      server.commitFiles('al-the-bear/docs', {'a.webwork.kdbx': 'x'});
      final storage = TomGitHubStorage.withClient(GitHubApiClient(
        token: 'test-token',
        httpClient: server.client,
        baseUrl: FakeGitHubServer.baseUrl,
        retryPolicy: GitHubRetryPolicy(sleep: (_) async {}),
      ));
      addTearDown(storage.close);

      await storage.headOf('github:al-the-bear/docs/a.webwork.kdbx');
      storage.resetRequestCounts();
      server.canned.add(rateLimited(
        DateTime.now().add(const Duration(seconds: 60)),
      ));
      await storage.headOf('github:al-the-bear/docs/a.webwork.kdbx');

      expect(storage.requestCounts.requests, greaterThanOrEqualTo(2),
          reason: 'the refusal and the retry are two round trips');
      expect(storage.requestCounts.notModified, lessThan(2),
          reason: 'a 429 is not a free answer');
    });

    test(
        'WONEPRP5-23: a primary rate limit is waited out and the call then '
        'succeeds [0727]', () async {
      final server = FakeGitHubServer();
      server.repo('al-the-bear/docs');
      server.commitFiles('al-the-bear/docs', {'a.webwork.kdbx': 'x'});

      final slept = <Duration>[];
      final storage = TomGitHubStorage.withClient(GitHubApiClient(
        token: 'test-token',
        httpClient: server.client,
        baseUrl: FakeGitHubServer.baseUrl,
        retryPolicy: GitHubRetryPolicy(
          sleep: (d) async => slept.add(d),
        ),
      ));

      // The very next request is refused for quota, with a reset one minute
      // out; the one after it is served normally.
      server.canned.add(rateLimited(
        DateTime.now().add(const Duration(seconds: 60)),
      ));

      final head =
          await storage.headOf('github:al-the-bear/docs/a.webwork.kdbx');
      expect(head, isNotNull, reason: 'the retry succeeded');
      expect(slept, isNotEmpty, reason: 'the policy waited for the reset');
      expect(slept.first.inSeconds, greaterThan(0));
    });

    test('WONEPRP5-24: a transient 5xx is retried with backoff [0727]',
        () async {
      final server = FakeGitHubServer();
      server.repo('al-the-bear/docs');
      server.commitFiles('al-the-bear/docs', {'a.webwork.kdbx': 'x'});

      final slept = <Duration>[];
      final storage = TomGitHubStorage.withClient(GitHubApiClient(
        token: 'test-token',
        httpClient: server.client,
        baseUrl: FakeGitHubServer.baseUrl,
        retryPolicy: GitHubRetryPolicy(sleep: (d) async => slept.add(d)),
      ));
      server.canned.add(serverError());

      expect(
        await storage.headOf('github:al-the-bear/docs/a.webwork.kdbx'),
        isNotNull,
      );
      expect(slept, hasLength(1));
    });

    test(
        'WONEPRP5-25: a refused credential surfaces as a storage error naming '
        'the operation, not as a raw HTTP failure [0727]', () async {
      final server = FakeGitHubServer();
      server.repo('al-the-bear/docs');
      final storage = TomGitHubStorage.withClient(GitHubApiClient(
        token: 'bad-token',
        httpClient: server.client,
        baseUrl: FakeGitHubServer.baseUrl,
        retryPolicy: GitHubRetryPolicy.none,
      ));
      server.canned.add(unauthorized());

      await expectLater(
        storage.headOf('github:al-the-bear/docs/a.webwork.kdbx'),
        throwsA(
          isA<TomStorageException>()
              .having((e) => e.message, 'message', contains('credential')),
        ),
      );
    });

    test(
        'WONEPRPB20-01: a secondary rate limit surfaces as rate limiting, not '
        'as a refused credential [0809]', () async {
      // The trap woneprpb20 walked into live: a secondary limit leaves the
      // primary quota untouched, so its headers are byte-for-byte an
      // authorization failure and the old mapping told the user their token
      // had been refused. It had not — the account was going too fast. The
      // sync loop cares about the difference too: a throttled remote is
      // healthy and should be retried, a refused credential is not.
      final server = FakeGitHubServer();
      server.repo('al-the-bear/docs');
      final storage = TomGitHubStorage.withClient(GitHubApiClient(
        token: 'test-token',
        httpClient: server.client,
        baseUrl: FakeGitHubServer.baseUrl,
        retryPolicy: GitHubRetryPolicy.none,
      ));
      server.canned.add(secondaryRateLimited());

      await expectLater(
        storage.headOf('github:al-the-bear/docs/a.webwork.kdbx'),
        throwsA(isA<TomRateLimitException>()),
      );
    });
    // This test once also asserted `resetAt` was null, on the grounds that a
    // secondary limit carries no reset time and inventing one would be a
    // promise the backend never made. woneprpb36 changed that premise: what
    // the *backend* stated is still never invented, but the storage layer now
    // chooses a wait of its own, because the sync loop defers only a backend it
    // was given one for. See the B36 group below for what it chooses and why.
  });

  // ── A repository that has never been committed to ────────────────────────

  group('woneprp11 first save into a fresh repository', () {
    const locator = 'github:al-the-bear/docs/handbook.webwork.kdbx';

    test(
        'WONEPRP11-01: a repository with no commits reads as "nothing there", '
        'not as an error [0728]', () async {
      final h = harness();
      h.server.repo('al-the-bear/docs').uninitialized = true;

      expect(await h.storage.headOf(locator), isNull);
    });

    test(
        'WONEPRP11-02: the first save initializes the repository and then '
        'commits the document normally [0728]', () async {
      final h = harness();
      h.server.repo('al-the-bear/docs').uninitialized = true;

      final result = await h.store.create(locator, sampleDoc(), now: t0);
      expect(result.head, isNotNull);
      expect(result.attempts, 1);

      // The bootstrap is one commit and the save is one commit — the document
      // is *not* smuggled into the initializing commit, so a save is still
      // exactly one commit whatever state the repository was in.
      expect(h.server.commits.length, 2);
      expect(h.server.pathsOn('al-the-bear/docs'),
          containsAll(['README.md', 'handbook.webwork.kdbx']));

      final reopened = await h.store.open(locator);
      expect(reopened.document.sections[idIntro]!.content['text'],
          'Hello world.');
    });

    test(
        'WONEPRP11-03: a second save into the now-initialized repository does '
        'not bootstrap again [0728]', () async {
      final h = harness();
      h.server.repo('al-the-bear/docs').uninitialized = true;
      await h.store.create(locator, sampleDoc(), now: t0);

      final open = await h.store.open(locator);
      open.document.putSection(WebworkSection(
        id: idIntro,
        headline: 'Introduction',
        type: WebworkSectionType.text,
        created: t0,
        modified: t0.add(const Duration(minutes: 1)),
        content: {'text': 'Edited.'},
      ));
      await h.store.save(open, now: t0.add(const Duration(minutes: 1)));

      // Bootstrap + create + save. A fourth would mean the backend re-ran the
      // bootstrap on a repository that no longer needs it. The bootstrap is
      // the one write of `README.md`; the save itself may go through the
      // contents API too (tom_core_storage 0.1.4: a single-file container is
      // saved with one `PUT /contents/{path}`), so only the README write is
      // counted.
      expect(h.server.commits.length, 3);
      expect(
        h.server.requestLog
            .where((r) => r.contains('/contents/README.md'))
            .where((r) => r.startsWith('PUT')),
        hasLength(1),
      );
    });
  });

  // ── The bootstrap, read by a replica that has not caught up ──────────────

  group('wonecodeprpc12 the bootstrap is a write we know the result of', () {
    const locator = 'github:al-the-bear/docs/handbook.webwork.kdbx';
    const branchRef = 'heads/main';

    ({FakeGitHubServer server, WebworkDocumentStore store}) empty() {
      final h = harness();
      h.server.repo('al-the-bear/docs').uninitialized = true;
      // A replica that has not caught up with the commit the contents API just
      // made. One read is enough: the backend reads the ref exactly once
      // between bootstrapping and committing.
      h.server.staleRefReads = 1;
      return (server: h.server, store: h.store);
    }

    test(
        'WONECODEPRPC12-01: a contents-API write leaves the next ref read '
        'answering 404 — the precondition the rest of the group rests on '
        '[0802]', () async {
      // Asserted against the fake directly, and before any Webwork backend has
      // looked, because that is the only moment the claim is observable: the
      // save that follows moves the ref itself, which re-arms the lag with its
      // own superseded sha and overwrites the evidence.
      //
      // Without this, the two tests below would pass just as happily against a
      // fake that never lagged at all — which is what they did before
      // `_writeContents` was taught to arm it. GitHub's replicas do not care
      // which endpoint moved a ref, and a fake that armed the lag only on
      // `POST`/`PATCH /git/refs` made the bootstrap path look linearizable.
      final server = FakeGitHubServer();
      server.repo('al-the-bear/docs').uninitialized = true;
      server.staleRefReads = 1;
      final client = GitHubApiClient(
        token: 'test-token',
        httpClient: server.client,
        baseUrl: FakeGitHubServer.baseUrl,
        minMutativeInterval: Duration.zero,
      );
      addTearDown(client.close);

      final created = await client.contents.writeFile(
        owner: 'al-the-bear',
        repo: 'docs',
        path: 'README.md',
        message: 'webwork: initialize repository',
        bytes: Uint8List.fromList(utf8.encode('# docs\n')),
        branch: 'main',
      );

      expect(server.repo('al-the-bear/docs').staleRefBudget[branchRef], 1,
          reason: 'the bootstrap moved the branch, so the next reader is '
              'behind it');
      expect(server.repo('al-the-bear/docs').supersededRefs[branchRef], isNull,
          reason: 'the branch did not exist before, so a lagging replica '
              'answers 404 rather than an older sha — the same shape as after '
              'a createRef, which is why the same authority fixes both');
      await expectLater(
        client.git.getRef(owner: 'al-the-bear', repo: 'docs', ref: branchRef),
        throwsA(isA<GitHubNotFoundException>()),
        reason: 'the read really is answered 404, not merely armed to be',
      );

      // And the write told us what it created, which is what makes believing
      // the 404 unnecessary rather than merely unwise.
      expect(created.commitSha, isNotEmpty);
      expect(created.treeSha, isNotEmpty);
    });

    test(
        'WONECODEPRPC12-02: a first save into a fresh repository is ONE '
        'create-ref, even when the read after the bootstrap is stale [0802]',
        () async {
      final h = empty();

      final result = await h.store.create(locator, sampleDoc(), now: t0);

      expect(result.attempts, 1,
          reason: 'the backend authored the bootstrap commit, so a replica '
              'answering "no branch" afterwards is describing a moment that '
              'has already passed — believing it costs a refused create and a '
              'compare-and-swap retry on a user\'s very first save');
      expect(result.conflicts, isEmpty);
      expect(
        h.server.requestLog.where((r) => r == 'POST /repos/al-the-bear/docs'
            '/git/refs'),
        hasLength(0),
        reason: 'the branch already exists after the bootstrap, so the save '
            'updates the ref rather than creating it',
      );
      expect(
        h.server.requestLog.where((r) => r == 'PATCH /repos/al-the-bear/docs'
            '/git/refs/$branchRef'),
        hasLength(1),
      );
    });

    test(
        'WONECODEPRPC12-03: the commit it writes descends from the bootstrap '
        'rather than being a second root [0802]', () async {
      final h = empty();

      final result = await h.store.create(locator, sampleDoc(), now: t0);

      // The consequence that is not merely wasted requests. A save that
      // believed "no branch" would build its commit with no parent, so the
      // README the bootstrap wrote would not be reachable from the branch.
      expect(h.server.commits.length, 2);
      final head = h.server.repo('al-the-bear/docs').refs[branchRef]!;
      expect(h.server.commits[head]!.parents, hasLength(1),
          reason: 'a parentless commit here means the bootstrap was orphaned');
      expect(h.server.pathsOn('al-the-bear/docs'),
          containsAll(['README.md', 'handbook.webwork.kdbx']));
      expect(await h.store.open(locator), isNotNull);
      expect(result.head, isNotNull);
    });

    test(
        'WONECODEPRPC12-04: a document on a NON-default branch is not covered '
        'by the bootstrap, because the bootstrap never touched its ref [0802]',
        () async {
      // The contents API can only author onto the repository's default branch,
      // so a document addressed elsewhere genuinely has no ref after the
      // bootstrap and the create path is right for it. An authority recorded
      // here would be a claim about a branch this write never moved — it would
      // make a real 404 look historical, and the save would then try to
      // *update* a ref that does not exist.
      const onBranch = 'github:al-the-bear/docs@drafts/handbook.webwork.kdbx';
      final h = harness();
      h.server.repo('al-the-bear/docs').uninitialized = true;
      h.server.staleRefReads = 1;

      final result = await h.store.create(onBranch, sampleDoc(), now: t0);

      expect(result.attempts, 1);
      expect(
        h.server.requestLog.where((r) => r == 'POST /repos/al-the-bear/docs'
            '/git/refs'),
        hasLength(1),
        reason: 'the drafts branch is created, not updated',
      );
      expect(h.server.pathsOn('al-the-bear/docs', branch: 'drafts'),
          contains('handbook.webwork.kdbx'));
      expect(h.server.pathsOn('al-the-bear/docs'), ['README.md'],
          reason: 'the bootstrap landed on the default branch and stayed there');
    });
  });

  // ── What one client remembers ────────────────────────────────────────────

  group('wonecodeprpc14 the per-repository caches are bounded', () {
    /// A repository with [files] files on its default branch, so a snapshot of
    /// it costs that many tree entries.
    void repoOf(FakeGitHubServer server, String slug, int files) {
      server.repo(slug);
      server.commitFiles(slug, {
        for (var i = 0; i < files; i++) 'f$i.txt': 'x',
      });
    }

    ({FakeGitHubServer server, TomGitHubStorage storage}) client() {
      final server = FakeGitHubServer();
      final storage = TomGitHubStorage.withClient(GitHubApiClient(
        token: 'test-token',
        httpClient: server.client,
        baseUrl: FakeGitHubServer.baseUrl,
        minMutativeInterval: Duration.zero,
      ));
      return (server: server, storage: storage);
    }

    int treeReads(FakeGitHubServer server, int from) =>
        server.requestLog.skip(from).where((r) => r.contains('/git/trees/')).length;

    test(
        'WONECODEPRPC14-01: reading from more repositories than the budget '
        'holds evicts the least recently used one [0802]', () async {
      final h = client();
      h.storage.maxCachedTreeEntries = 25;
      for (final slug in ['o/a', 'o/b', 'o/c']) {
        repoOf(h.server, slug, 10);
      }

      // Three repositories, ten entries each: the third pushes the total past
      // twenty-five and the first — least recently used — is dropped.
      await h.storage.headOf('github:o/a/f0.txt');
      await h.storage.headOf('github:o/b/f0.txt');
      expect(h.storage.cacheSizes.snapshots, 2);
      await h.storage.headOf('github:o/c/f0.txt');

      expect(h.storage.cacheSizes.snapshots, 2,
          reason: 'the cache grew to three and evicted back to two');
      expect(h.storage.cacheSizes.treeEntries, lessThanOrEqualTo(25));

      // And the eviction is observable where it costs something: the dropped
      // repository is re-read, the one that was kept is not.
      final from = h.server.requestLog.length;
      await h.storage.headOf('github:o/c/f0.txt');
      expect(treeReads(h.server, from), 0,
          reason: 'the most recent snapshot is still cached');
      final beforeEvicted = h.server.requestLog.length;
      await h.storage.headOf('github:o/a/f0.txt');
      expect(treeReads(h.server, beforeEvicted), 1,
          reason: 'the evicted snapshot has to be fetched again');
    });

    test(
        'WONECODEPRPC14-02: a read renews a snapshot, so the one in constant '
        'use is not the one evicted [0802]', () async {
      final h = client();
      h.storage.maxCachedTreeEntries = 25;
      for (final slug in ['o/a', 'o/b', 'o/c']) {
        repoOf(h.server, slug, 10);
      }

      await h.storage.headOf('github:o/a/f0.txt');
      await h.storage.headOf('github:o/b/f0.txt');
      // Touching `a` again makes `b` the oldest — which is the whole point of
      // least-recently-*used* rather than least-recently-inserted.
      await h.storage.headOf('github:o/a/f0.txt');
      await h.storage.headOf('github:o/c/f0.txt');

      final from = h.server.requestLog.length;
      await h.storage.headOf('github:o/a/f0.txt');
      expect(treeReads(h.server, from), 0, reason: 'a was renewed by use');
      final beforeB = h.server.requestLog.length;
      await h.storage.headOf('github:o/b/f0.txt');
      expect(treeReads(h.server, beforeB), 1, reason: 'b was the oldest');
    });

    test(
        'WONECODEPRPC14-03: a repository whose tree alone exceeds the budget '
        'is still cached, or every operation would re-read it [0802]', () async {
      final h = client();
      h.storage.maxCachedTreeEntries = 5;
      repoOf(h.server, 'o/monorepo', 40);

      await h.storage.headOf('github:o/monorepo/f0.txt');
      expect(h.storage.cacheSizes.snapshots, 1,
          reason: 'evicting the only snapshot would leave the cache unable to '
              'cache anything at all');
      expect(h.storage.cacheSizes.treeEntries, greaterThan(5),
          reason: 'the bound yields to the last snapshot rather than the other '
              'way round — it is still a bound, just not this one');

      final from = h.server.requestLog.length;
      await h.storage.headOf('github:o/monorepo/f1.txt');
      expect(treeReads(h.server, from), 0);
    });

    test(
        'WONECODEPRPC14-04: a dead write authority is swept on the next write, '
        'not left until someone reads that branch [0802]', () async {
      final h = client();
      h.storage.refReplicaWindow = Duration.zero;
      // A dead record is otherwise kept a little longer, to report on.
      h.storage.refLagWatch = Duration.zero;
      repoOf(h.server, 'o/a', 1);
      repoOf(h.server, 'o/b', 1);

      final store = WebworkDocumentStore(
        backends: [h.storage],
        codecs: const [WebworkBundleDocumentCodec()],
      );
      await store.create('github:o/a/one.webwork', sampleDoc(), now: t0);
      expect(h.storage.cacheSizes.authorities, 1);

      // A second write, to a different branch. With the window at zero the
      // first authority is already dead — and nothing was ever going to read
      // `o/a`'s ref again, which is precisely the case that used to keep it.
      await store.create('github:o/b/two.webwork', sampleDoc(), now: t0);
      expect(h.storage.cacheSizes.authorities, 1,
          reason: 'the dead record went when the live one arrived');
    });

    test(
        'WONECODEPRPC14-05: close() clears every per-repository cache, '
        'including the one that was forgotten [0802]', () async {
      final h = client();
      repoOf(h.server, 'o/a', 2);
      h.server.repo('o/empty').uninitialized = true;

      final store = WebworkDocumentStore(
        backends: [h.storage],
        codecs: const [WebworkBundleDocumentCodec()],
      );
      await store.create('github:o/a/one.webwork', sampleDoc(), now: t0);
      // The 409 on a repository with no commits is what populates `_emptyRepos`.
      expect(await h.storage.headOf('github:o/empty/x.webwork'), isNull);

      final before = h.storage.cacheSizes;
      expect(before.snapshots, greaterThan(0));
      expect(before.defaultBranches, greaterThan(0));
      expect(before.emptyRepos, greaterThan(0));
      expect(before.authorities, greaterThan(0));

      h.storage.close();

      final after = h.storage.cacheSizes;
      expect(after.snapshots, 0);
      expect(after.treeEntries, 0);
      expect(after.defaultBranches, 0);
      expect(after.authorities, 0);
      expect(after.emptyRepos, 0,
          reason: 'the fourth cache was added to a list of three and this site '
              'was the one nobody updated');
    });
  });

  // ── The window the discriminator expires on ──────────────────────────────

  group('wonecodeprpc13 the replica window has a checkable ceiling', () {
    test(
        'WONECODEPRPC13-01: it is well inside the shortest poll interval the '
        'loop allows, so a rewind is seen on the NEXT poll [0802]', () {
      // The window's floor comes from measurement and is asserted by the live
      // suite, which has the data. Its ceiling is a relation between two
      // constants in this repository, so it is checkable with no network: the
      // window is how long a genuine force-push rewind can stay hidden from the
      // client that made the write it retracts, and the claim in
      // `github_storage.dart` is that a rewind is noticed on the next poll.
      // That claim is only true while the window is shorter than the shortest
      // interval D28 will poll at — and nothing else in the codebase would
      // notice if someone raised one of the two numbers.
      final window = TomGitHubStorage(tokens: TomInMemoryTokenSource())
          .refReplicaWindow;

      expect(window, lessThan(WebworkSyncSettings.minPollInterval),
          reason: 'a window at or past the minimum poll interval can hide a '
              'rewind for a whole cycle, which is the one cost the window '
              'has — and the comment that justifies it would become false');
      expect(window * 4, lessThanOrEqualTo(WebworkSyncSettings.minPollInterval),
          reason: 'not merely shorter: comfortably shorter, so the claim '
              'survives a poll interval that was clamped up to the floor and a '
              'cycle that took a while to start');
    });
  });

  // ── A ref read that has not caught up with our own write ─────────────────

  group('wonecodeprpb5 a lagging ref read never lowers a landed head', () {
    const one = 'github:al-the-bear/docs/first.webwork';
    const two = 'github:al-the-bear/docs/second.webwork.kdbx';

    test(
        'WONECODEPRPB5-01: a document that was just written still has a head '
        'when the next ref read is served by a stale replica [0802]', () async {
      final h = harness();
      final first = await h.store.create(one, sampleDoc(), now: t0);

      // Every ref read from here on is answered once with the sha the ref held
      // *before* its most recent write — the branch as it was before `two`
      // existed. Nothing about the write failed; only the reader is behind.
      h.server.staleRefReads = 1;
      final second = await h.store.create(two, sampleDoc(), now: t0);

      final heads = await h.storage.headsOf([one, two]);
      expect(
        heads[two],
        second.head,
        reason: 'a head is a fact established by the write that landed it; a '
            'replica that has not caught up must not be allowed to retract it',
      );
      expect(heads[one], first.head,
          reason: 'the neighbouring document was never in question');
    });

    test(
        'WONECODEPRPB5-02: the very first write onto a branch survives a '
        'replica that still answers 404 [0802]', () async {
      final h = harness();
      h.server.staleRefReads = 1;

      // A create, not an update: the replica has not seen the ref exist at
      // all, so it answers 404 — which reads as "nothing is there", the exact
      // shape of a document that was never saved.
      final result = await h.store.create(one, sampleDoc(), now: t0);
      expect(await h.storage.headOf(one), result.head);
    });

    test(
        'WONECODEPRPB5-03: a save on a stale-reading branch is one commit, not '
        'a compare-and-swap retry [0802]', () async {
      final h = harness();
      await h.store.create(one, sampleDoc(), now: t0);
      final before = h.server.commits.length;

      h.server.staleRefReads = 1;
      var open = await h.store.open(one);
      open = handleWith(open, edited(open.document, idIntro, {'text': 'Edited.'},
          at: t0.add(const Duration(minutes: 1))));
      final saved =
          await h.store.save(open, now: t0.add(const Duration(minutes: 1)));

      expect(saved.attempts, 1,
          reason: 'the stale read is recognised, so the save does not have to '
              'lose a race and merge its way out of one');
      expect(h.server.commits.length, before + 1);
      expect(await h.storage.headOf(one), saved.head);
    });

    test(
        'WONEPRPB13-01: a lost race lands BOTH edits even with the replica '
        'window closed — what lags is the read-back, and it converges [0803]',
        () async {
      // This case was filed as a silent LOSS (woneprpc44): "the save reports
      // success while the section it was called to write is left at its
      // previous value". Measured, that is not what happens, and the
      // difference matters — the container is right, so nothing is lost and
      // nothing needs recovering.
      //
      // What actually happens, traced end to end:
      //
      //   attempt 1  CAS refused — the document's object sha moved when B
      //              landed. Nothing was written.
      //   converge   reads B's document truthfully and merges: ours="A was
      //              here", theirs="Hello world.", base="Hello world." ->
      //              merged = "A was here", no conflicts.
      //   attempt 2  commits, and the changeset DOES carry the intro file.
      //
      // The server then holds both edits. Only the caller's next READ is
      // behind, because that save's own ref write armed the modelled replica
      // lag and the window that would out-rank it is closed. One more read
      // returns the truth.
      //
      // So the assertions below are the ones worth keeping: the CONTAINER is
      // the authority on whether anything was lost, and convergence is what
      // the design promises when the window is shut. See wonecodeprpc11, which
      // makes the same point one layer up: with the window closed "the only
      // thing standing between a lagging replica and a wrong answer is the
      // loop being correct without it".
      final h = harness();
      await h.store.create(one, sampleDoc(), now: t0);
      var a = await h.store.open(one);
      var b = await h.store.open(one);
      a = handleWith(a, edited(a.document, idIntro, {'text': 'A was here'},
          at: t0.add(const Duration(minutes: 1))));
      b = handleWith(b, edited(b.document, idTasks, {'text': 'B was here'},
          at: t0.add(const Duration(minutes: 2))));
      await h.store.save(b, now: t0.add(const Duration(minutes: 2)));

      h.storage.refReplicaWindow = Duration.zero;
      h.server.staleRefReads = 2;
      final result =
          await h.store.save(a, now: t0.add(const Duration(minutes: 3)));
      expect(result.attempts, 2, reason: 'one CAS loss, then the merged retry');
      expect(result.conflicts, isEmpty,
          reason: 'the two writers touched different sections');

      // THE CONTAINER, read straight off the server rather than through the
      // client's cache — the only witness that cannot itself be stale, and
      // therefore the only one that can answer "was anything lost".
      final onDisk = h.server.fileAt(
        'al-the-bear/docs',
        'first.webwork/introduction--7f3c9e21.webwork.yaml',
      );
      expect(onDisk, isNotNull);
      expect(onDisk, contains('A was here'),
          reason: 'the save reported success, so its edit must be committed — '
              'this is the assertion that decides loss, and it holds');

      // The read-back, however, may be behind: this client just wrote the ref,
      // the modelled replica has not caught up, and the window that would
      // out-rank it is zero. That is a stale READ, not a lost write.
      final immediately = await h.store.open(one);
      expect(immediately.document.sections[idTasks]!.content['text'],
          'B was here');

      // And it converges, which is the promise the design actually makes.
      final later = await h.store.open(one);
      expect(later.document.sections[idIntro]!.content['text'], 'A was here');
      expect(later.document.sections[idTasks]!.content['text'], 'B was here');
    });

    test(
        'WONEPRPB13-02: with the shipped window the read-back is correct at '
        'any lag depth — the mitigation is not a one-read trick [0918]',
        () async {
      // The companion to the case above, and the one that protects the
      // mitigation rather than describing its absence. `refReplicaWindow` is
      // left at its default, so `_authoritative` out-ranks every stale answer
      // while it is live; the burst is four deep, well past the one read a
      // retry would absorb by luck.
      //
      // Written because the previous version of this group only ever armed
      // `staleRefReads = 1`, so a mitigation that happened to absorb exactly
      // one read would have passed every test in it.
      final h = harness();
      await h.store.create(one, sampleDoc(), now: t0);
      var a = await h.store.open(one);
      var b = await h.store.open(one);
      a = handleWith(a, edited(a.document, idIntro, {'text': 'A was here'},
          at: t0.add(const Duration(minutes: 1))));
      b = handleWith(b, edited(b.document, idTasks, {'text': 'B was here'},
          at: t0.add(const Duration(minutes: 2))));
      await h.store.save(b, now: t0.add(const Duration(minutes: 2)));

      h.server.staleRefReads = 4;
      await h.store.save(a, now: t0.add(const Duration(minutes: 3)));

      final immediately = await h.store.open(one);
      expect(immediately.document.sections[idIntro]!.content['text'],
          'A was here',
          reason: 'inside the window our own landed write out-ranks a read '
              'that contradicts it, however many times the replica repeats '
              'itself');
      expect(immediately.document.sections[idTasks]!.content['text'],
          'B was here');
    });

    test(
        'WONECODEPRPB5-04: a genuinely rewound branch is honoured, so the '
        'discriminator cannot pin a head forever [0802]', () async {
      // The storage's clock, advanced by hand: the window is a duration, and
      // asserting "after it" against the real clock means sleeping past it
      // with slack — the pattern that is either slow or flaky.
      var now = DateTime.utc(2026, 8, 2, 12);
      final h = harness(clock: () => now);
      final window = h.storage.refReplicaWindow;
      final first = await h.store.create(one, sampleDoc(), now: t0);
      final rewindTo = h.server.repo('al-the-bear/docs').refs['heads/main']!;

      var open = await h.store.open(one);
      open = handleWith(open, edited(open.document, idIntro, {'text': 'Edited.'},
          at: t0.add(const Duration(minutes: 1))));
      final second =
          await h.store.save(open, now: t0.add(const Duration(minutes: 1)));
      expect(second.head, isNot(first.head));

      // Somebody force-pushed the branch back. The sha the ref now names is
      // exactly the one our own save superseded — indistinguishable from a
      // stale replica by inspection, and separated from it only by time.
      h.server.repo('al-the-bear/docs').refs['heads/main'] = rewindTo;

      now = now.add(window - const Duration(milliseconds: 1));
      expect(await h.storage.headOf(one), isNot(first.head),
          reason: 'inside the window the rewind still reads as a stale '
              'replica, however close to its end');

      now = now.add(const Duration(milliseconds: 1));
      expect(await h.storage.headOf(one), first.head,
          reason: 'once the window closes the ref is the truth again');
    });
  });
}
