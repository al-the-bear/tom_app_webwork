/// woneprpb32 — the D3 §4 offline journal's *durability*, which woneprp10 could
/// not test.
///
/// The whole E group of `woneprp10_sync_engine_test.dart` runs on
/// [WebworkMemoryCommitJournal], and a queue that lives in a Dart field cannot
/// fail the property the journal exists for: D3 §4 requires a save made while
/// offline to survive a **process restart**. So that group validates the replay
/// *algorithm* and says nothing about durability.
///
/// The restart is modelled the only way it can be in one process: the journal
/// object is dropped and a fresh one is constructed over the same medium, with
/// a fresh store, a fresh document read back from the remote, and a fresh
/// engine. Nothing survives except the bytes — which is exactly why the pending
/// record is `{changeset, baseHead}` and not an in-memory handle
/// (D-WONEPRP10-6): those two values are all a process that never saw the edit
/// gets.
///
/// Both media are exercised. [WebworkMemoryBundleMedium] carries the scenarios,
/// because it keeps them fast and it is a faithful `WebworkBundleMedium`; a real
/// [WebworkDirectoryBundleMedium] carries the round-trip, because "survives a restart"
/// asserted only against a map in RAM is the same tautology the E group already
/// had.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
// `WebworkDirectoryBundleMedium` sits behind the io entry point (seam S26).
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:yaml/yaml.dart' as yaml;

import 'package:tom_webwork_testkit/memory_remote.dart';
import 'support/sync_devices.dart';

const otherLocator = 'mem:/library/appendix.webwork';

WebworkChangeset changesetOf(String body, {Set<String> deletes = const {}}) =>
    WebworkChangeset(
      writes: {'webwork.yaml': Uint8List.fromList(utf8.encode(body))},
      deletes: deletes,
    );

/// Queues one entry and hands back what the journal recorded.
Future<WebworkPendingCommit> queue(
  WebworkCommitJournal journal, {
  String locator = locator,
  String body = 'body',
  String? baseHead = 'h1',
  int version = 3,
  String? message = 'webwork: save',
  Set<String> deletes = const {},
}) =>
    journal.append(
      locator: locator,
      changeset: changesetOf(body, deletes: deletes),
      baseHead: baseHead,
      version: version,
      message: message,
    );

void main() {
  // ── A — the on-disk record (D3 §4 / obligation S11) ─────────────────────

  group('A: the record round-trips through a real directory', () {
    late Directory dir;
    late WebworkDirectoryBundleMedium medium;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('webwork-journal-');
      medium = WebworkDirectoryBundleMedium(dir);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    /// Everything a restart gets: a journal that shares nothing with the one
    /// that wrote the file.
    WebworkCommitJournal reopen() =>
        WebworkMediumCommitJournal(medium: medium, clock: () => at(99));

    test('B32-1: the changeset survives byte for byte, including deletes '
        '[0905]', () async {
      final queuedAt = at(4);
      final journal = WebworkMediumCommitJournal(
          medium: medium, clock: () => queuedAt);
      await queue(journal,
          body: 'written while offline', deletes: {'sections/old.yaml'});

      final restored = (await reopen().pending()).single;

      expect(
          utf8.decode(restored.changeset.writes['webwork.yaml']!),
          'written while offline',
          reason: 'base64 in, identical bytes out — the replay commits these '
              'and nothing else');
      expect(restored.changeset.deletes, {'sections/old.yaml'});
    });

    test('B32-2: an offline *create* is recorded with a null base head '
        '[0905]', () async {
      final journal = WebworkMediumCommitJournal(medium: medium);
      await queue(journal, baseHead: null);

      final restored = (await reopen().pending()).single;

      expect(restored.baseHead, isNull,
          reason: 'D3 §4: null means "the container did not exist yet", and a '
              'YAML round-trip that turned it into the string "null" would '
              'replay a create as an update against a head nothing has');
    });

    test('B32-3: locator, version, message and queuedAt survive [0905]',
        () async {
      final queuedAt = at(7);
      final journal = WebworkMediumCommitJournal(
          medium: medium, clock: () => queuedAt);
      await queue(journal, version: 11, message: 'webwork: save handbook');

      final restored = (await reopen().pending()).single;

      expect(restored.locator, locator);
      expect(restored.version, 11);
      expect(restored.message, 'webwork: save handbook');
      expect(restored.queuedAt, queuedAt,
          reason: 'D3 §4 answers "how old is this pending change?" from the '
              'record, not from the remote\'s timestamps');
    });

    test('B32-4: the file names its format version, so a future reader can '
        'tell what it is holding [0905]', () async {
      await queue(WebworkMediumCommitJournal(medium: medium));

      final root = yaml
          .loadYaml(File('${dir.path}/${WebworkMediumCommitJournal.path}')
              .readAsStringSync()) as Map;

      expect(root['journal']['version'], WebworkMediumCommitJournal.formatVersion);
    });

    test('B32-5: a drained journal leaves no artifact behind [0905]', () async {
      final journal = WebworkMediumCommitJournal(medium: medium);
      final entry = await queue(journal);
      final file = File('${dir.path}/${WebworkMediumCommitJournal.path}');
      expect(file.existsSync(), isTrue);

      await journal.complete(entry.sequence);

      expect(file.existsSync(), isFalse,
          reason: 'an empty queue is an absent file — a reader that finds one '
              'has found pending work');
    });
  });

  // ── B — the queue survives losing its object ────────────────────────────

  group('B: restart semantics', () {
    late WebworkMemoryBundleMedium medium;
    WebworkCommitJournal reopen() => WebworkMediumCommitJournal(medium: medium);

    setUp(() => medium = WebworkMemoryBundleMedium());

    test('B32-6: sequence ordering survives the restart [0905]', () async {
      final journal = WebworkMediumCommitJournal(medium: medium);
      await queue(journal, body: 'first');
      await queue(journal, body: 'second');
      await queue(journal, body: 'third');

      final restored = await reopen().pending();

      expect(restored.map((e) => e.sequence), [1, 2, 3]);
      expect(
          restored.map((e) => utf8.decode(e.changeset.writes['webwork.yaml']!)),
          ['first', 'second', 'third'],
          reason: 'replay order is the queue order, and the file is the only '
              'thing carrying it across the restart');
    });

    test('B32-7: complete is durable — the dropped entry stays dropped [0905]',
        () async {
      final journal = WebworkMediumCommitJournal(medium: medium);
      final first = await queue(journal, body: 'first');
      await queue(journal, body: 'second');

      await journal.complete(first.sequence);

      final restored = await reopen().pending();
      expect(restored.single.sequence, 2);
      expect(utf8.decode(restored.single.changeset.writes['webwork.yaml']!),
          'second');
    });

    test('B32-8: completeAll is durable, and narrows to its locator [0905]',
        () async {
      final journal = WebworkMediumCommitJournal(medium: medium);
      await queue(journal, body: 'ours');
      await queue(journal, locator: otherLocator, body: 'theirs');

      await journal.completeAll(locator);

      final restored = await reopen().pending();
      expect(restored.single.locator, otherLocator,
          reason: 'subsumption is per container: one document\'s push says '
              'nothing about another\'s queue');
    });

    test('B32-9: a half-drained queue resumes at the right entry [0905]',
        () async {
      final journal = WebworkMediumCommitJournal(medium: medium);
      final first = await queue(journal, body: 'first');
      await queue(journal, body: 'second');
      await queue(journal, body: 'third');

      // The "process" delivers one entry and then dies.
      await journal.complete(first.sequence);

      final resumed = await reopen().pending(locator: locator);
      expect(resumed.map((e) => e.sequence), [2, 3],
          reason: 'not from the top — the first entry is already on the '
              'remote, and replaying it would re-attempt a commit against a '
              'head that has moved');
    });

    test('B32-10: a restarted journal keeps numbering above what it found '
        '[0905]', () async {
      final journal = WebworkMediumCommitJournal(medium: medium);
      await queue(journal, body: 'first');
      await queue(journal, body: 'second');

      final entry = await queue(reopen(), body: 'after the restart');

      expect(entry.sequence, 3,
          reason: 'a fresh journal that restarted at 1 would collide with a '
              'live entry, and complete() takes a bare sequence');
    });

    test('B32-11: the two implementations agree about sequences, so a scenario '
        'means the same on both [0905]', () async {
      Future<List<int>> trace(WebworkCommitJournal journal) async {
        final a = await queue(journal, body: 'a');
        final b = await queue(journal, body: 'b');
        await journal.complete(a.sequence);
        await journal.complete(b.sequence);
        // Drained: both restart their numbering, because an empty queue has
        // nothing left to order.
        final c = await queue(journal, body: 'c');
        return [a.sequence, b.sequence, c.sequence];
      }

      expect(await trace(WebworkMemoryCommitJournal()),
          await trace(WebworkMediumCommitJournal(medium: WebworkMemoryBundleMedium())));
    });
  });

  // ── C — restart replay through a fresh engine (the DONE WHEN) ───────────

  group('C: a previous process\'s edit is delivered after a restart', () {
    test('B32-12: the offline edit reaches the remote, made by an engine that '
        'never saw it [0905]', () async {
      final medium = WebworkMemoryBundleMedium();
      final remote = MemoryRemote();
      final before = await seedRemote(remote,
          journal: WebworkMediumCommitJournal(medium: medium));

      before.storage.goOffline();
      before.edit(idIntro, 'written before the restart', when: at(2));
      await before.engine.syncNow();
      expect(before.engine.status.pendingCount, 1);

      // The process ends. Everything in RAM goes with it — the engine, the
      // store, the working copy that held the edit, and the journal object.
      await before.engine.dispose();

      final after = await Device.restart(before,
          journal: WebworkMediumCommitJournal(medium: medium));
      addTearDown(after.engine.dispose);
      expect(after.document.sections[idIntro]!.content['text'], 'original intro',
          reason: 'the restarted process genuinely does not have the edit — if '
              'it did, the journal would not be what delivers it');

      after.storage.goOnline();
      final status = await after.engine.syncNow();

      expect(remote.textSnapshot(locator).values.join(),
          contains('written before the restart'));
      expect(status.state, WebworkSyncState.clean);
      expect(status.pendingCount, 0);
    });

    test('B32-13: the delivered entry is retired from the file, not merely '
        'from memory [0905]', () async {
      final medium = WebworkMemoryBundleMedium();
      final remote = MemoryRemote();
      final before = await seedRemote(remote,
          journal: WebworkMediumCommitJournal(medium: medium));

      before.storage.goOffline();
      before.edit(idIntro, 'written before the restart', when: at(2));
      await before.engine.syncNow();
      await before.engine.dispose();

      final after = await Device.restart(before,
          journal: WebworkMediumCommitJournal(medium: medium));
      addTearDown(after.engine.dispose);
      after.storage.goOnline();
      await after.engine.syncNow();

      expect(await medium.exists(WebworkMediumCommitJournal.path), isFalse);
      expect(
          await WebworkMediumCommitJournal(medium: medium).pending(), isEmpty,
          reason: 'a third process must not replay a commit the second one '
              'already delivered');
    });

    test('B32-14: an edit that stays undelivered is still queued two restarts '
        'later [0905]', () async {
      final medium = WebworkMemoryBundleMedium();
      final remote = MemoryRemote();
      var device = await seedRemote(remote,
          journal: WebworkMediumCommitJournal(medium: medium));

      device.storage.goOffline();
      device.edit(idIntro, 'still undelivered', when: at(2));
      await device.engine.syncNow();

      for (var restart = 0; restart < 2; restart++) {
        await device.engine.dispose();
        device = await Device.restart(device,
            journal: WebworkMediumCommitJournal(medium: medium));
        // Still offline: the cycle can neither drain nor push.
        await device.engine.syncNow();
        expect(device.engine.status.pendingCount, 1,
            reason: 'the queue neither grows on a failed replay nor is '
                'discarded by one');
      }
      addTearDown(device.engine.dispose);

      device.storage.goOnline();
      await device.engine.syncNow();
      expect(remote.textSnapshot(locator).values.join(),
          contains('still undelivered'));
    });
  });

  // ── D — the E group, over the durable journal ───────────────────────────
  //
  // The same four scenarios woneprp10 runs on the volatile queue. They are
  // repeated rather than parameterised in place because the point is not that
  // the code path is shared — it is that the *observable behaviour* is, and a
  // reader comparing the two files should be able to see that claim.

  group('D: the E-group scenarios on the medium-backed journal', () {
    late WebworkMemoryBundleMedium medium;
    setUp(() => medium = WebworkMemoryBundleMedium());

    Future<(Device, Device)> diverged(MemoryRemote remote) =>
        divergedWithOfflineB(remote,
            journalB: WebworkMediumCommitJournal(medium: medium));

    test('B32-15: a save the transport refuses is journaled to the file with '
        'its base head [0905]', () async {
      final remote = MemoryRemote();
      final (a, b) = await diverged(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      // Read it back through a journal that shares nothing with b's.
      final pending = await WebworkMediumCommitJournal(medium: medium)
          .pending(locator: locator);

      expect(pending, hasLength(1));
      expect(pending.single.baseHead, 'h1');
      expect(pending.single.changeset.writes, isNotEmpty);
      expect(b.engine.state, WebworkSyncState.dirty);
      expect(b.engine.status.offline, isTrue);
      expect(b.engine.status.pendingCount, 1);
    });

    test('B32-16: the other device keeps working while B is offline [0905]',
        () async {
      final remote = MemoryRemote();
      final (a, b) = await diverged(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.addSection(text(idExtra, 'a extra', modified: at(3)));
      await a.engine.syncNow();

      expect(remote.headOf(locator), 'h2');
      expect(a.engine.state, WebworkSyncState.clean);
    });

    test('B32-17: on reconnect one cycle delivers B\'s work and keeps A\'s '
        '[0905]', () async {
      final remote = MemoryRemote();
      final (a, b) = await diverged(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.addSection(text(idExtra, 'a extra', modified: at(3)));
      await a.engine.syncNow();

      b.storage.goOnline();
      await b.engine.syncNow();

      expect(b.document.sections[idTasks]!.content['text'], 'b tasks');
      expect(b.document.sections[idNotes]!.content['text'], 'b notes');
      expect(b.document.sections[idExtra]!.content['text'], 'a extra');
      expect(b.engine.conflicts, isEmpty);

      await a.engine.syncNow();
      expect(await docEquals(a.document, b.document), isTrue);
    });

    test('B32-18: the delivered queue is retired from the file, not merely '
        'retried [0905]', () async {
      final remote = MemoryRemote();
      final (a, b) = await diverged(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.addSection(text(idExtra, 'a extra', modified: at(3)));
      await a.engine.syncNow();

      b.storage.goOnline();
      final status = await b.engine.syncNow();

      expect(status.state, WebworkSyncState.clean);
      expect(status.offline, isFalse);
      expect(status.pendingCount, 0);
      expect(await WebworkMediumCommitJournal(medium: medium).pending(), isEmpty,
          reason: 'the coalesced push carried everything the entry held, so '
              'the queue is subsumed rather than discarded');
    });

    test('B32-19: an uncontended queue is delivered by the replay itself '
        '[0905]', () async {
      final remote = MemoryRemote();
      final device = await seedRemote(remote,
          journal: WebworkMediumCommitJournal(medium: medium));
      addTearDown(device.engine.dispose);

      device.storage.goOffline();
      device.edit(idIntro, 'written while offline', when: at(2));
      await device.engine.syncNow();
      expect(device.engine.status.pendingCount, 1);

      device.storage.goOnline();
      final status = await device.engine.syncNow();

      expect(status.state, WebworkSyncState.clean);
      expect(status.pendingCount, 0);
      expect(remote.textSnapshot(locator).values.join(),
          contains('written while offline'));
    });
  });

  // ── E — one journal, several documents ──────────────────────────────────

  test('B32-20: two documents share one workspace journal without draining '
      'each other [0905]', () async {
    // The journal is device-local and workspace-wide (D3 §3.1), so two engines
    // genuinely do write to one file. `pending(locator:)` is what keeps them
    // apart, and `completeAll` is scoped for the same reason.
    final medium = WebworkMemoryBundleMedium();
    final journal = WebworkMediumCommitJournal(medium: medium);
    await queue(journal, body: 'handbook');
    await queue(journal, locator: otherLocator, body: 'appendix');

    final reopened = WebworkMediumCommitJournal(medium: medium);

    expect(await reopened.pending(locator: locator), hasLength(1));
    expect(await reopened.pending(locator: otherLocator), hasLength(1));
    expect(await reopened.pending(), hasLength(2),
        reason: 'the shell aggregates the workspace queue from the same file '
            'the engines each see one slice of');
  });
}
