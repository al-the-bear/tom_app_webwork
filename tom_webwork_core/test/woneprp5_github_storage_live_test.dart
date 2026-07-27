/// woneprp5 — the GitHub storage backend against a **real repository**.
///
/// `woneprp5_github_storage_test.dart` proves the mechanics against a
/// content-addressed fake. This proves the *assumptions*: that GitHub's git
/// data API really does move a subtree sha only when the subtree moves, really
/// does refuse a non-fast-forward ref update, and really does answer a
/// conditional ref read with a 304. A fake cannot establish any of that — it
/// can only encode what we believe.
///
/// The whole file is skipped unless both of these are set, so a normal
/// `dart test` run neither touches the network nor needs a credential:
///
/// ```bash
/// export WEBWORK_GITHUB_TEST_REPO=owner/repo   # a scratch repo you own
/// export WEBWORK_GITHUB_TOKEN=github_pat_…     # fine-grained PAT, Contents: RW
/// dart test test/woneprp5_github_storage_live_test.dart
/// ```
///
/// **The token needs write access to that repository, and the tests commit to
/// it.** Point them at a throwaway repo. Every run works under a unique
/// `webwork-test/<timestamp>-<n>/` prefix on the default branch and deletes it
/// again, so concurrent runs cannot collide and a crashed run leaves one
/// abandoned folder rather than a corrupted document.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

const _repoVar = 'WEBWORK_GITHUB_TEST_REPO';
const _tokenVar = 'WEBWORK_GITHUB_TOKEN';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000001';
const idIntro = '7f3c9e21-2222-4a5b-8c6d-000000000002';
const idTasks = '7f3c9e21-3333-4a5b-8c6d-000000000003';

final t0 = DateTime.utc(2026, 7, 20, 12);

WebworkDocument sampleDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.add(WebworkSection(
    id: idRoot,
    headline: 'Live Handbook',
    type: WebworkSectionType.container,
    created: t0,
    modified: t0,
    children: [
      WebworkChild(ref: WebworkRef(sectionId: idIntro)),
      WebworkChild(ref: WebworkRef(sectionId: idTasks)),
    ],
  ));
  doc.add(WebworkSection(
    id: idIntro,
    headline: 'Introduction',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: {'text': 'Hello from the live test.'},
  ));
  doc.add(WebworkSection(
    id: idTasks,
    headline: 'Open Tasks',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: {'text': 'original tasks'},
  ));
  return doc;
}

WebworkDocument withEdit(
  WebworkDocument doc,
  String sectionId,
  String text, {
  required DateTime at,
}) {
  final clone = doc.clone();
  final section = clone.sections[sectionId]!;
  clone.add(WebworkSection(
    id: section.id,
    headline: section.headline,
    type: section.type,
    categories: section.categories,
    created: section.created,
    modified: at,
    children: section.children,
    content: {'text': text},
  ));
  return clone;
}

void main() {
  final repo = Platform.environment[_repoVar];
  final token = Platform.environment[_tokenVar];
  if (repo == null || repo.isEmpty || token == null || token.isEmpty) {
    // A skip rather than a failure: the suite is opt-in, and a developer
    // without a scratch repository must still get a green `dart test`.
    test(
      'WONEPRP5-LIVE: skipped — set $_repoVar and $_tokenVar to run the live '
      'GitHub round-trip [0727]',
      () {},
      skip: 'set $_repoVar (owner/repo) and $_tokenVar to enable',
    );
    return;
  }

  // One prefix per run, so two developers (or a developer and CI) can point at
  // the same scratch repository without racing each other.
  final prefix =
      'webwork-test/${DateTime.now().toUtc().millisecondsSinceEpoch}';
  var counter = 0;
  String nextLocator(String extension) =>
      'github:$repo/$prefix/doc${++counter}$extension';

  late WebworkGitHubStorage storage;
  late WebworkDocumentStore store;
  final created = <String>[];

  setUp(() {
    storage = WebworkGitHubStorage(
      tokens: InMemoryTokenSource([
        WebworkToken(host: WebworkGitHubStorage.host, secret: token),
      ]),
    );
    store = WebworkDocumentStore(
      backends: [storage],
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(
          keys: WebworkKeyProvider(
            defaultKey: Credentials(ProtectedValue.fromString('live-test-key')),
          ),
        ),
      ],
    );
  });

  tearDown(() async {
    // Leave the scratch repository as we found it, even when a test failed.
    for (final locator in created) {
      try {
        await storage.delete(locator);
      } on WebworkStorageException {
        // Best effort: an abandoned folder is untidy, not harmful.
      }
    }
    created.clear();
    store.close();
  });

  /// Registers [locator] for cleanup and returns it.
  String scratch(String extension) {
    final locator = nextLocator(extension);
    created.add(locator);
    return locator;
  }

  group('woneprp5 live GitHub round-trip', () {
    test(
        'WONEPRP5-L1: a YAML bundle round-trips through a real repository, '
        'one commit per save [0727]', () async {
      final locator = scratch('.webwork');
      final result = await store.create(locator, sampleDoc(), now: t0);
      expect(result.head, isNotNull);
      expect(result.attempts, 1);

      final reopened = await store.open(locator);
      expect(reopened.document.sections.keys.toSet(),
          {idRoot, idIntro, idTasks});
      expect(reopened.document.sections[idIntro]!.content['text'],
          'Hello from the live test.');
      expect(reopened.head, result.head);

      // Every part is a separate file under the bundle directory (D1 §5).
      final parts = await storage.list(locator);
      expect(parts.map((e) => e.name), contains('webwork.yaml'));
      expect(parts.length, greaterThanOrEqualTo(4));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test(
        'WONEPRP5-L2: an encrypted KDBX container round-trips through the '
        'same backend [0727]', () async {
      final locator = scratch('.webwork.kdbx');
      await store.create(locator, sampleDoc(), now: t0);

      final reopened = await store.open(locator);
      expect(reopened.document.sections[idIntro]!.content['text'],
          'Hello from the live test.');

      // The committed blob really is ciphertext.
      final bytes = await storage.readBytes(locator);
      expect(latin1.decode(bytes),
          isNot(contains('Hello from the live test.')));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test(
        'WONEPRP5-L3: GitHub really does move the container subtree sha only '
        'when the container changes [0727]', () async {
      final locator = scratch('.webwork');
      final first = await store.create(locator, sampleDoc(), now: t0);

      // A commit elsewhere in the repository advances the branch but must not
      // advance *this* document's head — that separation is the whole basis
      // of the per-document CAS, and it is an assumption about GitHub, not
      // about our code.
      final neighbour = scratch('.webwork');
      await store.create(neighbour, sampleDoc(), now: t0);
      expect(await storage.headOf(locator), first.head,
          reason: 'a neighbouring document must not move our head');

      final open = await store.open(locator);
      open.document = withEdit(open.document, idIntro, 'edited live',
          at: t0.add(const Duration(minutes: 1)));
      final second =
          await store.save(open, now: t0.add(const Duration(minutes: 1)));
      expect(second.head, isNot(first.head),
          reason: 'editing a part must move the subtree sha');
    }, timeout: const Timeout(Duration(minutes: 3)));

    test(
        'WONEPRP5-L4: a deliberately raced save is caught by CAS and '
        'converges through the per-UUID merge [0727]', () async {
      final locator = scratch('.webwork');
      await store.create(locator, sampleDoc(), now: t0);

      // Two independent handles on the same document, both pinned to the same
      // head — exactly two editors that opened before either saved.
      final a = await store.open(locator);
      final b = await store.open(locator);
      expect(a.head, b.head);

      a.document = withEdit(a.document, idIntro, 'A was here',
          at: t0.add(const Duration(minutes: 1)));
      b.document = withEdit(b.document, idTasks, 'B was here',
          at: t0.add(const Duration(minutes: 2)));

      await store.save(b, now: t0.add(const Duration(minutes: 2)));
      final result =
          await store.save(a, now: t0.add(const Duration(minutes: 3)));

      expect(result.attempts, 2, reason: 'A lost the race, then converged');
      expect(result.conflicts, isEmpty,
          reason: 'disjoint sections are not a disagreement');

      final converged = await store.open(locator);
      expect(converged.document.sections[idIntro]!.content['text'],
          'A was here');
      expect(converged.document.sections[idTasks]!.content['text'],
          'B was here');
    }, timeout: const Timeout(Duration(minutes: 3)));

    test(
        'WONEPRP5-L5: a same-section race is settled and the loser is kept in '
        '.history/ [0727]', () async {
      final locator = scratch('.webwork');
      await store.create(locator, sampleDoc(), now: t0);
      final a = await store.open(locator);
      final b = await store.open(locator);

      a.document = withEdit(a.document, idIntro, 'A wins (later)',
          at: t0.add(const Duration(minutes: 9)));
      b.document = withEdit(b.document, idIntro, 'B loses (earlier)',
          at: t0.add(const Duration(minutes: 2)));

      await store.save(b, now: t0.add(const Duration(minutes: 2)));
      final result =
          await store.save(a, now: t0.add(const Duration(minutes: 9)));

      expect(result.attempts, 2);
      expect(result.conflicts.single.sectionId, idIntro);

      final converged = await store.open(locator);
      expect(converged.document.sections[idIntro]!.content['text'],
          'A wins (later)');

      final parts = await storage.list(locator);
      expect(parts.map((e) => e.path).where((p) => p.contains('.history/')),
          isNotEmpty, reason: 'the losing version is recoverable');
    }, timeout: const Timeout(Duration(minutes: 3)));

    test(
        'WONEPRP5-L6: heads for several documents on one branch are answered '
        'together, and an unchanged branch costs no quota [0727]', () async {
      final one = scratch('.webwork');
      final two = scratch('.webwork.kdbx');
      await store.create(one, sampleDoc(), now: t0);
      await store.create(two, sampleDoc(), now: t0);

      final heads = await storage.headsOf([one, two]);
      expect(heads.keys.toSet(), {one, two},
          reason: "keyed by the caller's own locator strings");
      expect(heads.values, everyElement(isNotNull));

      // The second read is served from the conditional-request cache. We
      // cannot see GitHub's counter from here, so this asserts the observable
      // consequence: the answer is stable and cheap enough to poll.
      expect(await storage.headsOf([one, two]), heads);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
