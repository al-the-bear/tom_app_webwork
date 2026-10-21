/// woneprpc15 — the encrypted collaboration file on the D28 §4 loop.
///
/// D28 §9's argument is that a document and a collaboration container are
/// driven by **one** loop as independent units. The encrypted form was outside
/// it: `WebworkKdbxAnnotationStore` ran its own compare-and-swap on write, so
/// it was never broken — but a mechanism the scheduler cannot see never
/// **pulls**, and a remote annotation arrived only when this device happened to
/// write something of its own. D-ARC-15 is one loop, not two that resemble each
/// other.
///
/// The seam that fixes it is a container **codec**, because the unit's three
/// jobs — pull, §7.2 merge, CAS commit — are all form-independent. So these
/// tests are mostly about the two things that are not: that the encrypted form
/// converges through the ordinary engine, and that encoding it preserves what
/// is *inside* the container.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import 'support/memory_annotation_store.dart';
import 'package:tom_core_storage/testing.dart';
import 'support/annotation_ids.dart';

const _folder = '/docs';
const _scope = WebworkAnnotationScope(_folder);
const _section = '11111111-1111-4111-8111-111111111111';
final _locator = WebworkCollaborationForm.kdbx.locatorIn(_folder);

Credentials _key([String pass = 'open sesame']) =>
    Credentials(ProtectedValue.fromString(pass));

/// Lets the store's change event reach the unit's edit relay.
///
/// The store's `changes` controller is an ordinary broadcast one, so a
/// mutation dirties its unit on the next microtask rather than in the same
/// turn. Every sync test pays this; it is the sidecar's own `settle()`.
Future<void> _settle() => pumpEventQueue();

WebworkComment _comment(String id, String body) => WebworkComment(
      id: cid(id),
      author: 'tester',
      body: body,
      created: DateTime.utc(2026, 9, 18),
    );

/// Runs one two-sided divergence through [codec] and reports what the unit
/// made of it.
///
/// The differential harness. The claim the codec seam rests on is that the
/// container's *form* changes the bytes and nothing else — so the same
/// divergence has to produce the same conflict through either one, and a
/// difference here would mean the seam had leaked into the merge.
Future<({Set<String> bodies, List<TomSyncConflict> conflicts})> _diverge(
  WebworkCollaborationContainerCodec codec,
) async {
  final remote = TomMemoryRemote();
  final storage = TomMemoryStorage(remote);
  final locator = codec.form.locatorIn(_folder);
  final annotations = InMemoryAnnotationStore(_scope);
  await annotations.load();
  final unit = WebworkCollaborationSyncUnit(
    annotations: annotations,
    storage: storage,
    folder: _folder,
    container: codec,
  );
  final engine =
      TomSyncEngine(unit: unit, journal: TomMemoryCommitJournal());

  Future<void> publish(WebworkCollaboration state) async {
    final head = await storage.headOf(locator);
    final current = head == null ? null : await storage.readBytes(locator);
    await storage.commit(
      locator,
      TomChangeset.singleFile(await codec.encode(state, current: current)),
      expectedHead: head,
      message: 'another device',
    );
  }

  await annotations.addComment(_section, _comment('c-1', 'original'));
  await annotations.addComment(_section, _comment('c-keep', 'untouched'));
  await _settle();
  await engine.syncNow();

  await publish(WebworkCollaboration(sections: {
    _section: WebworkSectionAnnotations(comments: [
      _comment('c-1', 'their edit'),
      _comment('c-keep', 'untouched'),
      _comment('c-theirs', 'only theirs'),
    ]),
  }));
  await annotations.updateComment(_section, _comment('c-1', 'our edit'));
  await annotations.addComment(_section, _comment('c-ours', 'only ours'));
  await _settle();

  final status = await engine.syncNow();
  final result = (
    bodies: annotations
        .annotationsFor(_section)
        .comments
        .map((c) => c.body)
        .toSet(),
    conflicts: status.conflicts,
  );
  await engine.dispose();
  return result;
}

void main() {
  late TomMemoryRemote remote;
  late TomMemoryStorage storage;
  late TomKdbxKeyProvider keys;
  late WebworkKdbxCollaborationContainerCodec codec;
  late InMemoryAnnotationStore annotations;
  late WebworkCollaborationSyncUnit unit;
  late TomSyncEngine engine;

  /// Builds the unit and engine over whatever is currently in [storage].
  Future<void> attach() async {
    annotations = InMemoryAnnotationStore(_scope);
    await annotations.load();
    unit = WebworkCollaborationSyncUnit(
      annotations: annotations,
      storage: storage,
      folder: _folder,
      container: codec,
    );
    engine = TomSyncEngine(
      unit: unit,
      journal: TomMemoryCommitJournal(),
    );
  }

  /// Publishes [state] into the container as **another device** would, through
  /// the same codec — which is the only writer the encrypted form has.
  Future<void> publishRemotely(WebworkCollaboration state) async {
    final head = await storage.headOf(_locator);
    final current =
        head == null ? null : await storage.readBytes(_locator);
    final bytes = await codec.encode(state, current: current);
    await storage.commit(
      _locator,
      TomChangeset.singleFile(bytes),
      expectedHead: head,
      message: 'another device',
    );
  }

  setUp(() async {
    remote = TomMemoryRemote();
    storage = TomMemoryStorage(remote);
    keys = TomKdbxKeyProvider(defaultKey: _key());
    codec = WebworkKdbxCollaborationContainerCodec.forFolder(
      keys: keys,
      folder: _folder,
    );
    await attach();
  });

  tearDown(() async => engine.dispose());

  group('woneprpc15 the encrypted form is a unit like any other', () {
    test('WONEPRPC15-1: it addresses the KDBX file, derived from the codec '
        '[0918]', () {
      expect(unit.locator, _locator);
      expect(unit.locator, endsWith(WebworkCollaborationFiles.kdbx));
      expect(unit.container.form, WebworkCollaborationForm.kdbx);
    });

    test('WONEPRPC15-2: a remote annotation arrives on a TICK, with no local '
        'write at all [0918]', () async {
      await publishRemotely(WebworkCollaboration(sections: {
        _section: WebworkSectionAnnotations(
          comments: [_comment('c-remote', 'from the other device')],
        ),
      }));

      // Nothing local has happened: no mutation, no flush, no save. This is
      // the case the store's own compare-and-swap could never serve, because
      // it only ran on write.
      expect(annotations.annotationsFor(_section).comments, isEmpty);

      final status = await engine.syncNow();

      expect(status.state, TomSyncState.clean);
      expect(
        annotations.annotationsFor(_section).comments.single.body,
        'from the other device',
      );
    });

    test('WONEPRPC15-3: a local annotation is pending, then published [0918]',
        () async {
      await annotations.addComment(_section, _comment('c-local', 'mine'));
      await _settle();

      expect(engine.status.state, TomSyncState.dirty,
          reason: 'the workspace aggregate counts this folder now');
      expect(unit.hasLocalChanges, isTrue);

      final status = await engine.syncNow();
      expect(status.state, TomSyncState.clean);

      // Read the container back the way a second device would.
      final published =
          await codec.decode(await storage.readBytes(_locator));
      expect(published.sections[_section]!.comments.single.body, 'mine');
    });

    test('WONEPRPC15-4: both sides added — the union is kept, not one of them '
        '[0918]', () async {
      await annotations.addComment(_section, _comment('c-ours', 'ours'));
      await _settle();
      await engine.syncNow();

      await publishRemotely(WebworkCollaboration(sections: {
        _section: WebworkSectionAnnotations(comments: [
          _comment('c-ours', 'ours'),
          _comment('c-theirs', 'theirs'),
        ]),
      }));
      await annotations.addComment(_section, _comment('c-more', 'more'));
      await _settle();

      await engine.syncNow();

      final bodies = annotations
          .annotationsFor(_section)
          .comments
          .map((c) => c.body)
          .toSet();
      // §7.2: additions union. `KdbxFile.merge` would have kept one side's
      // bucket and lost the other's comment, which is why the encrypted form
      // reuses `webworkMergeAnnotations` rather than the format's own merge.
      expect(bodies, {'ours', 'theirs', 'more'});
    });

    test('WONEPRPC15-5: a two-sided edit reaches the SAME conflict queue '
        '[0918]', () async {
      await annotations.addComment(_section, _comment('c-1', 'original'));
      await _settle();
      await engine.syncNow();

      // Each side edits the same comment differently.
      await publishRemotely(WebworkCollaboration(sections: {
        _section: WebworkSectionAnnotations(
          comments: [_comment('c-1', 'their edit')],
        ),
      }));
      await annotations.updateComment(_section, _comment('c-1', 'our edit'));
      await _settle();

      final status = await engine.syncNow();

      expect(status.conflicts, isNotEmpty,
          reason: 'D28 adds no second conflict path — this is the queue the '
              'merge view already reads');
      expect(status.conflicts.single, isA<WebworkAnnotationConflict>());
      expect(status.state, TomSyncState.conflicted);
    });
  });

  group('woneprpc15 encoding writes ONTO the container', () {
    test('WONEPRPC15-6: a bucket keeps its KDBX history across pushes [0918]',
        () async {
      await annotations.addComment(_section, _comment('c-1', 'first'));
      await _settle();
      await engine.syncNow();
      await annotations.updateComment(_section, _comment('c-1', 'second'));
      await _settle();
      await engine.syncNow();
      await annotations.updateComment(_section, _comment('c-1', 'third'));
      await _settle();
      await engine.syncNow();

      final file = await WebworkKdbxAnnotationStore.openContainer(
        keys: keys,
        format: KdbxFormat(),
        locator: _locator,
        bytes: await storage.readBytes(_locator),
      );
      final entry = file.body.rootGroup.entries
          .singleWhere(WebworkKdbxAnnotationStore.isBucketEntry);

      // The whole reason `encode` takes the bytes it replaces. Encoding a fresh
      // container from state alone produces a file that decodes correctly and
      // has silently discarded every prior version — a loss with no error and
      // no symptom until somebody looks for a version that is gone.
      expect(entry.history, isNotEmpty);
    });

    test('WONEPRPC15-12: a device that PULLED writes onto what it pulled '
        '[0918]', () async {
      // Device A gives the container a history.
      await annotations.addComment(_section, _comment('c-1', 'first'));
      await _settle();
      await engine.syncNow();
      await annotations.updateComment(_section, _comment('c-1', 'second'));
      await _settle();
      await engine.syncNow();
      await engine.dispose();

      // Device B arrives with nothing and pulls.
      await attach();
      await engine.syncNow();

      // …then writes. The bytes it encodes onto are the ones the *pull* read,
      // and nothing else has them: a push that forgot them would mint a fresh
      // container, which decodes to the right annotations and has thrown away
      // every version device A recorded. Silent, and only visible to somebody
      // looking for a version that is gone.
      await annotations.updateComment(_section, _comment('c-1', 'third'));
      await _settle();
      await engine.syncNow();

      final file = await WebworkKdbxAnnotationStore.openContainer(
        keys: keys,
        format: KdbxFormat(),
        locator: _locator,
        bytes: await storage.readBytes(_locator),
      );
      final entry = file.body.rootGroup.entries
          .singleWhere(WebworkKdbxAnnotationStore.isBucketEntry);
      expect(entry.history.length, greaterThanOrEqualTo(2),
          reason: "device A's versions must survive device B's push");
    });

    test('WONEPRPC15-13: a push that LOST the CAS writes onto what it '
        're-read [0918]', () async {
      await annotations.addComment(_section, _comment('c-1', 'ours'));
      await _settle();
      await engine.syncNow();

      // Another device writes twice while we are not looking, so the container
      // it leaves behind carries versions of its own.
      for (final body in ['theirs one', 'theirs two']) {
        await publishRemotely(WebworkCollaboration(sections: {
          _section: WebworkSectionAnnotations(comments: [
            _comment('c-1', 'ours'),
            _comment('c-2', body),
          ]),
        }));
      }

      // Pushed directly rather than through `syncNow`, because `syncNow` would
      // pull first and there would be no contention to test. This is the
      // unit's own retry path: the commit is refused, `_converge` re-reads and
      // merges, and the **retry** encodes.
      await annotations.addComment(_section, _comment('c-3', 'ours again'));
      await _settle();
      await unit.push();

      final file = await WebworkKdbxAnnotationStore.openContainer(
        keys: keys,
        format: KdbxFormat(),
        locator: _locator,
        bytes: await storage.readBytes(_locator),
      );
      final entry = file.body.rootGroup.entries
          .singleWhere(WebworkKdbxAnnotationStore.isBucketEntry);

      // The retry must write onto the bytes the re-read produced, not onto the
      // ones the losing attempt was holding. Otherwise the winner's versions
      // are discarded by the very attempt that was meant to accommodate them.
      expect(entry.history.length, greaterThanOrEqualTo(3),
          reason: 'the re-read container had two versions before this push');
      final merged =
          await codec.decode(await storage.readBytes(_locator));
      expect(
        merged.sections[_section]!.comments.map((c) => c.id).toSet(),
        {cid('c-1'), cid('c-2'), cid('c-3')},
      );
    });

    test('WONEPRPC15-7: a folder with no container yet gets one created '
        '[0918]', () async {
      expect(await storage.headOf(_locator), isNull);
      await annotations.addComment(_section, _comment('c-1', 'first ever'));
      await _settle();
      await engine.syncNow();

      expect(await storage.headOf(_locator), isNotNull);
      final published =
          await codec.decode(await storage.readBytes(_locator));
      expect(published.sections[_section]!.comments, hasLength(1));
    });

    test('WONEPRPC15-8: creating one without a key is refused, not guessed '
        '[0918]', () async {
      final keyless = WebworkKdbxCollaborationContainerCodec.forFolder(
        keys: TomKdbxKeyProvider(),
        folder: _folder,
      );
      await expectLater(
        keyless.encode(WebworkCollaboration()),
        throwsA(isA<TomKeyRequiredException>()),
      );
    });

    test('WONEPRPC15-9: a KDBX file that is not a collaboration container is '
        'refused [0918]', () async {
      // Somebody else's password database, in the place a collaboration file
      // would be. Decoding it would present its entries as annotation buckets
      // and the next push would overwrite them.
      final foreign = KdbxFormat().create(_key(), 'somebody-elses-passwords');
      await expectLater(
        codec.decode(await foreign.save()),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('woneprpc15 a fresh device converges from the container alone', () {
    test('WONEPRPC15-10: it pulls everything on its first tick [0918]',
        () async {
      await annotations.addComment(_section, _comment('c-1', 'written here'));
      await _settle();
      await engine.syncNow();
      await engine.dispose();

      // A second device: same container, nothing in memory.
      await attach();
      expect(annotations.annotationsFor(_section).comments, isEmpty);

      await engine.syncNow();
      expect(
        annotations.annotationsFor(_section).comments.single.body,
        'written here',
      );
    });

    test('WONEPRPC15-11: and a tick with nothing to do stays quiet [0918]',
        () async {
      await annotations.addComment(_section, _comment('c-1', 'x'));
      await _settle();
      await engine.syncNow();
      final commitsAfterFirst = remote.commits.length;

      await engine.syncNow();
      await engine.syncNow();

      expect(remote.commits.length, commitsAfterFirst,
          reason: 'a clean unit must not re-publish, or every poll costs a '
              'commit and the history becomes noise');
    });
  });

  group('woneprpc15 the form changes the bytes and nothing else', () {
    test('WONEPRPC15-14: the same divergence settles identically through '
        'either codec [0918]', () async {
      final plain = await _diverge(
        const WebworkYamlCollaborationContainerCodec(),
      );
      final encrypted = await _diverge(
        WebworkKdbxCollaborationContainerCodec.forFolder(
          keys: TomKdbxKeyProvider(defaultKey: _key()),
          folder: _folder,
        ),
      );

      // Anti-vacuity first: two empty conflict lists are trivially equal, and
      // a divergence that never diverged would compare the two codecs on
      // nothing at all.
      expect(plain.conflicts, hasLength(1),
          reason: 'c-1 was edited on both sides');

      // Same union, same untouched item, same single two-sided divergence.
      expect(encrypted.bodies, plain.bodies);
      expect(encrypted.bodies,
          containsAll({'only theirs', 'only ours', 'untouched'}));
      expect(encrypted.conflicts.length, plain.conflicts.length);
      expect(
        encrypted.conflicts
            .cast<WebworkAnnotationConflict>()
            .map((c) => (c.sectionId, c.kind, c.id))
            .toSet(),
        plain.conflicts
            .cast<WebworkAnnotationConflict>()
            .map((c) => (c.sectionId, c.kind, c.id))
            .toSet(),
      );
    });
  });
}
