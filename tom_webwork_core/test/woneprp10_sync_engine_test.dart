/// woneprp10 — the D28 sync loop, ported from the §12 offline spike (31/31).
///
/// The spike's five groups map onto the five things D28 actually claims:
/// **A** every section is classified by *who changed it* (§5's six classes),
/// **B** the three-way merge composes those classifications into a document,
/// **C** the four-state machine (§3) reports what the user asked, **D** two
/// independently-failing devices over one remote converge (§6), and **E** a
/// save made with the transport down survives and is delivered later (D3 §4).
///
/// Groups A and B run against `mergeDocuments` directly, because that is where
/// the rules live — the engine calls it and does not reimplement it (D-D28-1).
/// Groups C–E run the real [WebworkSyncEngine] over the real
/// [WebworkDocumentStore] and a compare-and-swap remote, so the cycle exercised
/// here is the one that ships.
///
/// Note on the todo's citation: woneprp10 (and D28's own §3–§6 cross-references)
/// say "§13 A–E spike". The spike table is **§12**; §13 is the decision table
/// D-D28-1..9. These are §12's 31 tests.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'support/memory_remote.dart';
import 'support/section_fixtures.dart';

const idRoot = '4b1d7c60-0000-4a5b-8c6d-000000000001';
const idIntro = '4b1d7c60-0000-4a5b-8c6d-000000000002';
const idTasks = '4b1d7c60-0000-4a5b-8c6d-000000000003';
const idNotes = '4b1d7c60-0000-4a5b-8c6d-000000000004';
const idExtra = '4b1d7c60-0000-4a5b-8c6d-000000000005';

const locator = 'mem:/library/handbook.webwork';

final t0 = DateTime.utc(2026, 7, 28, 9);
DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

const sectionCodec = SectionCodec();

WebworkSection rootSection([List<String> childIds = const []]) => WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      created: t0,
      modified: t0,
      children: [
        for (final id in childIds) WebworkChild(ref: WebworkRef(sectionId: id)),
      ],
    );

WebworkSection text(String id, String body, {DateTime? modified}) =>
    WebworkSection(
      id: id,
      headline: 'Section ${id.substring(id.length - 1)}',
      type: WebworkSectionType.text,
      created: t0,
      modified: modified ?? t0,
      content: {'text': body},
    );

WebworkDocument buildDoc(List<WebworkSection> sections) {
  final doc = WebworkDocument(rootId: idRoot);
  for (final section in sections) {
    doc.adoptSection(section);
  }
  return doc;
}

/// The seed both devices start from: a root plus two text sections.
///
/// The root's children are wired once and never touched again, because these
/// tests are about **section** convergence: if every scenario also rewrote the
/// root's child list, every scenario would additionally conflict on the root
/// and the thing under test would be buried under it.
WebworkDocument seedDoc() => buildDoc([
      rootSection([idIntro, idTasks]),
      text(idIntro, 'original intro'),
      text(idTasks, 'original tasks'),
    ]);

/// Whether two documents hold the same sections — the convergence claim of
/// D28 §6, which is about content and not about object identity or revision.
bool docEquals(WebworkDocument a, WebworkDocument b) {
  if (a.rootId != b.rootId) return false;
  if (a.sections.length != b.sections.length) return false;
  for (final entry in a.sections.entries) {
    final other = b.sections[entry.key];
    if (other == null) return false;
    if (!deepEquals(sectionCodec.toMap(entry.value), sectionCodec.toMap(other))) {
      return false;
    }
  }
  return true;
}

/// One device: its own reachability, its own store, its own engine, over a
/// remote it shares with the other device.
class Device {
  final MemoryStorage storage;
  final WebworkDocumentStore store;
  final WebworkOpenDocument open;
  final WebworkCommitJournal journal;
  final WebworkSyncEngine engine;

  Device._(this.storage, this.store, this.open, this.journal, this.engine);

  static Device over(
    MemoryRemote remote,
    WebworkOpenDocument open, {
    MemoryStorage? storage,
    WebworkDocumentStore? store,
  }) {
    final backend = storage ?? MemoryStorage(remote);
    final documentStore = store ?? WebworkDocumentStore(backends: [backend]);
    final journal = WebworkMemoryCommitJournal();
    return Device._(
      backend,
      documentStore,
      open,
      journal,
      WebworkSyncEngine(
        unit: WebworkDocumentSyncUnit(store: documentStore, open: open),
        journal: journal,
      ),
    );
  }

  WebworkDocument get document => open.document;

  /// Edits a section in place — how an editor mutates a document — and tells
  /// the engine.
  ///
  /// The body goes through the D2 §2.3 mutation API, so the §8.2 event carries
  /// origin `user` and the unit dirties for the real reason. The stamp is then
  /// pinned through the load path, because §8.3 reconciles on `modified` and a
  /// sync test that took the wall clock would be asserting against the machine
  /// it runs on rather than against the ordering contract.
  void edit(String sectionId, String body, {required DateTime when}) {
    final doc = open.document;
    doc.updateContent(
        sectionId, {...doc.sections[sectionId]!.content, 'text': body});
    restateSection(doc, sectionId, modified: when);
    engine.markEdited();
  }

  void addSection(WebworkSection section) {
    open.document.adoptSection(section);
    engine.markEdited();
  }
}

/// Creates the seed document at [locator] and returns the device that made it.
Future<Device> seedRemote(MemoryRemote remote) async {
  final storage = MemoryStorage(remote);
  final store = WebworkDocumentStore(backends: [storage]);
  final open = WebworkOpenDocument(locator: locator, document: seedDoc());
  await store.save(open, now: t0);
  return Device.over(remote, open, storage: storage, store: store);
}

/// Opens the existing container as a second, independent device.
Future<Device> joinRemote(MemoryRemote remote) async {
  final storage = MemoryStorage(remote);
  final store = WebworkDocumentStore(backends: [storage]);
  return Device.over(remote, await store.open(locator),
      storage: storage, store: store);
}

void main() {
  // ── A — per-UUID classification (D28 §5) ────────────────────────────────

  group('A: per-UUID classification', () {
    test('WONEPRP10-1: a section neither side touched survives unchanged '
        '[0728]', () {
      final base = buildDoc([rootSection(), text(idIntro, 'original')]);

      final result =
          mergeDocuments(base.clone(), base.clone(), base: base);

      expect(result.conflicts, isEmpty);
      expect(result.merged.sections[idIntro]!.content['text'], 'original');
    });

    test('WONEPRP10-2: takeOurs — only we changed the section [0728]', () {
      final base = buildDoc([rootSection(), text(idIntro, 'original')]);
      final ours =
          buildDoc([rootSection(), text(idIntro, 'ours', modified: at(1))]);

      final result = mergeDocuments(ours, base.clone(), base: base);

      expect(result.conflicts, isEmpty, reason: 'one-sided change is not a '
          'disagreement');
      expect(result.merged.sections[idIntro]!.content['text'], 'ours');
    });

    test('WONEPRP10-3: takeTheirs — only they changed the section [0728]', () {
      final base = buildDoc([rootSection(), text(idIntro, 'original')]);
      final theirs =
          buildDoc([rootSection(), text(idIntro, 'theirs', modified: at(1))]);

      final result = mergeDocuments(base.clone(), theirs, base: base);

      expect(result.conflicts, isEmpty);
      expect(result.merged.sections[idIntro]!.content['text'], 'theirs');
    });

    test('WONEPRP10-4: coincident — both sides made the identical change '
        '[0728]', () {
      final base = buildDoc([rootSection(), text(idIntro, 'original')]);
      final edited =
          buildDoc([rootSection(), text(idIntro, 'same', modified: at(1))]);

      final result = mergeDocuments(edited.clone(), edited.clone(), base: base);

      expect(result.conflicts, isEmpty,
          reason: 'agreement reached independently is still agreement');
      expect(result.merged.sections[idIntro]!.content['text'], 'same');
    });

    test('WONEPRP10-5: conflict — both sides changed it differently [0728]',
        () {
      final base = buildDoc([rootSection(), text(idIntro, 'original')]);
      final ours =
          buildDoc([rootSection(), text(idIntro, 'ours', modified: at(1))]);
      final theirs =
          buildDoc([rootSection(), text(idIntro, 'theirs', modified: at(2))]);

      final result = mergeDocuments(ours, theirs, base: base);

      expect(result.conflicts.single.sectionId, idIntro);
    });

    test('WONEPRP10-6: a section added on one side only is kept, not treated '
        'as a conflict [0728]', () {
      // The spike fix: with no ancestor entry, `base.sections[id]` is null on
      // both sides, and a null ancestor must read as "added", not as "both
      // changed it".
      final base = buildDoc([rootSection()]);
      final ours =
          buildDoc([rootSection(), text(idNotes, 'new', modified: at(1))]);

      final result = mergeDocuments(ours, base.clone(), base: base);

      expect(result.conflicts, isEmpty);
      expect(result.merged.sections[idNotes]!.content['text'], 'new');
    });

    test('WONEPRP10-7: the same section added on both sides is coincident, '
        'not a conflict [0728]', () {
      final base = buildDoc([rootSection()]);
      final added =
          buildDoc([rootSection(), text(idNotes, 'new', modified: at(1))]);

      final result = mergeDocuments(added.clone(), added.clone(), base: base);

      expect(result.conflicts, isEmpty);
      expect(result.merged.sections[idNotes]!.content['text'], 'new');
    });

    test('WONEPRP10-8: keepModifiedOverDelete — the editing side survives a '
        'concurrent delete [0728]', () {
      final base = buildDoc([rootSection(), text(idIntro, 'original')]);
      final ours = buildDoc([rootSection()]); // deleted
      final theirs =
          buildDoc([rootSection(), text(idIntro, 'theirs', modified: at(1))]);

      final result = mergeDocuments(ours, theirs, base: base);

      expect(result.merged.sections[idIntro]!.content['text'], 'theirs',
          reason: 'the deleter can delete again; the editor cannot retype');
      expect(result.conflicts.single.chosen.content['text'], 'theirs');
    });

    test('WONEPRP10-9: a delete made on both sides is silent — it is checked '
        'before delete-vs-modify [0728]', () {
      // The spike's second fix: classify "both deleted" as agreement first,
      // otherwise the delete-vs-modify rule reads two absences as a conflict
      // with no surviving version to choose.
      final base = buildDoc([rootSection(), text(idIntro, 'original')]);
      final deleted = buildDoc([rootSection()]);

      final result =
          mergeDocuments(deleted.clone(), deleted.clone(), base: base);

      expect(result.conflicts, isEmpty);
      expect(result.merged.sections.containsKey(idIntro), isFalse);
    });
  });

  // ── B — three-way merge (D28 §5 composed over a document) ───────────────

  group('B: three-way merge', () {
    test('WONEPRP10-10: disjoint edits are both applied with no conflict '
        '[0728]', () {
      final base = seedDoc();
      final ours = seedDoc()
        ..adoptSection(text(idIntro, 'our intro', modified: at(1)));
      final theirs = seedDoc()
        ..adoptSection(text(idTasks, 'their tasks', modified: at(2)));

      final result = mergeDocuments(ours, theirs, base: base);

      expect(result.conflicts, isEmpty);
      expect(result.merged.sections[idIntro]!.content['text'], 'our intro');
      expect(result.merged.sections[idTasks]!.content['text'], 'their tasks');
    });

    test('WONEPRP10-11: a two-sided divergence auto-settles to the newer '
        'modified [0728]', () {
      final base = seedDoc();
      final ours = seedDoc()..adoptSection(text(idIntro, 'ours', modified: at(1)));
      final theirs = seedDoc()..adoptSection(text(idIntro, 'theirs', modified: at(5)));

      final result = mergeDocuments(ours, theirs, base: base);

      expect(result.merged.sections[idIntro]!.content['text'], 'theirs');
    });

    test('WONEPRP10-12: the conflict record carries both divergent versions '
        '[0728]', () {
      final base = seedDoc();
      final ours = seedDoc()..adoptSection(text(idIntro, 'ours', modified: at(1)));
      final theirs = seedDoc()..adoptSection(text(idIntro, 'theirs', modified: at(5)));

      final conflict = mergeDocuments(ours, theirs, base: base).conflicts.single;

      expect(conflict.ours!.content['text'], 'ours');
      expect(conflict.theirs!.content['text'], 'theirs');
      expect(conflict.chosen.content['text'], 'theirs');
    });

    test('WONEPRP10-13: the losing version is offered for .history/ [0728]',
        () {
      final base = seedDoc();
      final ours = seedDoc()..adoptSection(text(idIntro, 'ours', modified: at(1)));
      final theirs = seedDoc()..adoptSection(text(idIntro, 'theirs', modified: at(5)));

      final result = mergeDocuments(ours, theirs, base: base);

      expect(result.losersForHistory[idIntro]!.content['text'], 'ours',
          reason: 'auto-settling is not discarding — both sides stay '
              'recoverable');
    });

    test('WONEPRP10-14: identical modified timestamps settle to ours [0728]',
        () {
      final base = seedDoc();
      final ours = seedDoc()..adoptSection(text(idIntro, 'ours', modified: at(3)));
      final theirs = seedDoc()..adoptSection(text(idIntro, 'theirs', modified: at(3)));

      final result = mergeDocuments(ours, theirs, base: base);

      expect(result.merged.sections[idIntro]!.content['text'], 'ours');
      expect(result.losersForHistory[idIntro]!.content['text'], 'theirs');
    });

    test('WONEPRP10-15: delete-vs-modify conflicts, and the deleted side has '
        'nothing to snapshot [0728]', () {
      final base = seedDoc();
      final ours = seedDoc()..detachSection(idIntro);
      final theirs = seedDoc()..adoptSection(text(idIntro, 'theirs', modified: at(5)));

      final result = mergeDocuments(ours, theirs, base: base);

      expect(result.conflicts.single.chosen.content['text'], 'theirs');
      expect(result.losersForHistory.containsKey(idIntro), isFalse);
    });

    test('WONEPRP10-16: a document only one side moved produces no conflict '
        'records at all [0728]', () {
      final base = seedDoc();
      final ours = seedDoc()
        ..adoptSection(text(idIntro, 'our intro', modified: at(1)))
        ..adoptSection(text(idTasks, 'our tasks', modified: at(2)))
        ..adoptSection(text(idNotes, 'our notes', modified: at(3)));

      final result = mergeDocuments(ours, seedDoc(), base: base);

      expect(result.conflicts, isEmpty);
      expect(result.merged.sections, hasLength(4));
    });
  });

  // ── C — the state machine (D28 §3) ──────────────────────────────────────

  group('C: state machine', () {
    test('WONEPRP10-17: a freshly opened document is clean [0728]', () async {
      final remote = MemoryRemote();
      await seedRemote(remote);
      final device = await joinRemote(remote);
      addTearDown(device.engine.dispose);

      expect(device.engine.state, WebworkSyncState.clean);
      expect(device.engine.status.pendingCount, 0);
    });

    test('WONEPRP10-18: an edit moves clean → dirty [0728]', () async {
      final remote = MemoryRemote();
      await seedRemote(remote);
      final device = await joinRemote(remote);
      addTearDown(device.engine.dispose);

      device.edit(idIntro, 'edited', when: at(1));

      expect(device.engine.state, WebworkSyncState.dirty);
      expect(device.engine.status.offline, isFalse,
          reason: 'unpushed edits and an unreachable remote are different '
              'things the shell says differently');
    });

    test('WONEPRP10-19: one cycle publishes a never-committed document and '
        'returns it to clean [0728]', () async {
      final remote = MemoryRemote();
      final storage = MemoryStorage(remote);
      final store = WebworkDocumentStore(backends: [storage]);
      final device = Device.over(
        remote,
        WebworkOpenDocument(locator: locator, document: seedDoc()),
        storage: storage,
        store: store,
      );
      addTearDown(device.engine.dispose);

      device.engine.markEdited();
      final status = await device.engine.syncNow();

      expect(status.state, WebworkSyncState.clean);
      expect(device.open.head, 'h1');
      expect(remote.commits, hasLength(1),
          reason: 'D28 §9: one save is one atomic commit');
    });

    test('WONEPRP10-20: the remote holds what the cycle pushed [0728]',
        () async {
      final remote = MemoryRemote();
      final storage = MemoryStorage(remote);
      final store = WebworkDocumentStore(backends: [storage]);
      final device = Device.over(
        remote,
        WebworkOpenDocument(locator: locator, document: seedDoc()),
        storage: storage,
        store: store,
      );
      addTearDown(device.engine.dispose);

      device.engine.markEdited();
      await device.engine.syncNow();

      expect(remote.textSnapshot(locator)['webwork.yaml'], contains(idIntro));
    });

    test('WONEPRP10-21: an edit landing mid-cycle re-dirties the document, '
        'and the next cycle carries it [0728]', () async {
      final remote = MemoryRemote();
      final device = await seedRemote(remote);
      addTearDown(device.engine.dispose);

      device.engine.markEdited();
      // Land the edit inside the cycle, after `ours` was serialized.
      device.storage.onCommit = () => device.edit(idIntro, 'late', when: at(9));
      final first = await device.engine.syncNow();
      expect(first.state, WebworkSyncState.dirty,
          reason: 'the in-flight push may have serialized before the edit');

      device.storage.onCommit = null;
      final second = await device.engine.syncNow();

      expect(second.state, WebworkSyncState.clean);
      expect(remote.textSnapshot(locator).values.join(), contains('late'));
    });
  });

  // ── D — two-device convergence (D28 §6) ─────────────────────────────────

  group('D: two-device convergence', () {
    test('WONEPRP10-22: a section added on one device reaches the other '
        '[0728]', () async {
      final remote = MemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.addSection(text(idNotes, 'a notes', modified: at(1)));
      await a.engine.syncNow();
      await b.engine.syncNow();

      expect(b.document.sections[idNotes]!.content['text'], 'a notes');
      expect(b.engine.state, WebworkSyncState.clean);
    });

    test('WONEPRP10-23: disjoint edits on two devices merge without a '
        'conflict [0728]', () async {
      final remote = MemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.edit(idIntro, 'a intro', when: at(1));
      await a.engine.syncNow();

      b.edit(idTasks, 'b tasks', when: at(2));
      await b.engine.syncNow();

      expect(b.engine.conflicts, isEmpty);
      expect(b.document.sections[idIntro]!.content['text'], 'a intro');
      expect(b.document.sections[idTasks]!.content['text'], 'b tasks');
    });

    test('WONEPRP10-24: both devices hold the same document after each has '
        'synced twice [0728]', () async {
      final remote = MemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.edit(idIntro, 'a intro', when: at(1));
      b.edit(idTasks, 'b tasks', when: at(2));
      expect(docEquals(a.document, b.document), isFalse,
          reason: 'the devices must genuinely diverge, or convergence is '
              'vacuous');

      await a.engine.syncNow();
      await b.engine.syncNow();
      await a.engine.syncNow();
      await b.engine.syncNow();

      expect(docEquals(a.document, b.document), isTrue,
          reason: 'convergence is the claim; the order of the two cycles is '
              'not part of it');
      expect(a.engine.state, WebworkSyncState.clean);
      expect(b.engine.state, WebworkSyncState.clean);
    });

    test('WONEPRP10-25: a same-section divergence auto-settles to the newer '
        'version [0728]', () async {
      final remote = MemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.edit(idIntro, 'a intro', when: at(1));
      await a.engine.syncNow();

      b.edit(idIntro, 'b intro', when: at(5));
      await b.engine.syncNow();

      expect(b.document.sections[idIntro]!.content['text'], 'b intro');
      await a.engine.syncNow();
      expect(a.document.sections[idIntro]!.content['text'], 'b intro');
    });

    test('WONEPRP10-26: the settled conflict is surfaced with both sides '
        '[0728]', () async {
      final remote = MemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.edit(idIntro, 'a intro', when: at(1));
      await a.engine.syncNow();
      b.edit(idIntro, 'b intro', when: at(5));
      await b.engine.syncNow();

      // A document unit only ever flags section conflicts; the queue is typed
      // to the D28 §9 union because a *sidecar* unit fills the same queue with
      // annotation conflicts instead.
      final conflict = b.engine.conflicts.single as WebworkMergeConflict;
      expect(conflict.sectionId, idIntro);
      expect(conflict.ours!.content['text'], 'b intro');
      expect(conflict.theirs!.content['text'], 'a intro');
    });

    test('WONEPRP10-27: the document is flagged conflicted and the loser is '
        'retained in .history/ [0728]', () async {
      final remote = MemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.edit(idIntro, 'a intro', when: at(1));
      await a.engine.syncNow();
      b.edit(idIntro, 'b intro', when: at(5));
      await b.engine.syncNow();

      expect(b.engine.state, WebworkSyncState.conflicted);
      final history = remote
          .snapshot(locator)
          .keys
          .where((path) => path.startsWith('.history/$idIntro/'));
      expect(history, isNotEmpty,
          reason: 'D28 §5: the auto-settled loser stays recoverable');

      // Not a dead end: once the D5 §5 merge view clears the records, the next
      // clean cycle returns the document to `clean`.
      b.engine.clearConflicts();
      expect((await b.engine.syncNow()).state, WebworkSyncState.clean);
    });
  });

  // ── E — offline journal replay (D3 §4) ──────────────────────────────────

  group('E: offline journal replay', () {
    /// A device whose writes fail, holding one edit and one new section.
    Future<(Device a, Device b)> divergedWithOfflineB(MemoryRemote remote) async {
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);

      b.storage.goOffline();
      b.edit(idTasks, 'b tasks', when: at(2));
      b.addSection(text(idNotes, 'b notes', modified: at(2)));
      await b.engine.syncNow();

      return (a, b);
    }

    test('WONEPRP10-28: a save the transport refuses is journaled with its '
        'base head [0728]', () async {
      final remote = MemoryRemote();
      final (a, b) = await divergedWithOfflineB(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      final pending = await b.journal.pending(locator: locator);
      expect(pending, hasLength(1));
      expect(pending.single.baseHead, 'h1',
          reason: 'D3 §4: the record is the changeset plus the head it was '
              'built against');
      expect(pending.single.changeset.writes, isNotEmpty);
      expect(b.engine.state, WebworkSyncState.dirty);
      expect(b.engine.status.offline, isTrue);
      expect(b.engine.status.pendingCount, 1);
    });

    test('WONEPRP10-29: the other device keeps working while B is offline '
        '[0728]', () async {
      final remote = MemoryRemote();
      final (a, b) = await divergedWithOfflineB(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.addSection(text(idExtra, 'a extra', modified: at(3)));
      await a.engine.syncNow();

      expect(remote.headOf(locator), 'h2');
      expect(a.engine.state, WebworkSyncState.clean);
    });

    test('WONEPRP10-30: on reconnect one cycle delivers B\'s work and keeps '
        'A\'s [0728]', () async {
      final remote = MemoryRemote();
      final (a, b) = await divergedWithOfflineB(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.addSection(text(idExtra, 'a extra', modified: at(3)));
      await a.engine.syncNow();
      expect(b.document.sections.containsKey(idExtra), isFalse,
          reason: 'B has not seen A\'s section yet — the reconnect cycle is '
              'what has to fetch it');

      b.storage.goOnline();
      await b.engine.syncNow();

      expect(b.document.sections[idTasks]!.content['text'], 'b tasks');
      expect(b.document.sections[idNotes]!.content['text'], 'b notes');
      expect(b.document.sections[idExtra]!.content['text'], 'a extra');
      expect(b.engine.conflicts, isEmpty,
          reason: 'the two devices touched different sections');

      await a.engine.syncNow();
      expect(docEquals(a.document, b.document), isTrue);
    });

    test('WONEPRP10-31: the delivered queue is retired, not merely retried '
        '[0728]', () async {
      final remote = MemoryRemote();
      final (a, b) = await divergedWithOfflineB(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.addSection(text(idExtra, 'a extra', modified: at(3)));
      await a.engine.syncNow();

      b.storage.goOnline();
      final status = await b.engine.syncNow();

      expect(status.state, WebworkSyncState.clean);
      expect(status.offline, isFalse);
      expect(status.pendingCount, 0);
      expect(await b.journal.pending(), isEmpty,
          reason: 'the coalesced push carried everything the entry held, so '
              'the queue is subsumed rather than discarded');
    });
  });

  // ── Engine-specific additions (beyond the §12 spike) ────────────────────

  test('WONEPRP10-33: an uncontended queue is delivered by the replay itself, '
      'not only by the push that follows [0728]', () async {
    // The spike could not reach this path: it had no second writer to keep
    // quiet. When the remote has *not* moved, the entry commits at its own
    // recorded base head and is retired there — which is the ordinary D3 §4
    // replay, with the coalescing push as the fallback rather than the rule.
    final remote = MemoryRemote();
    final device = await seedRemote(remote);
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

  // ── Cadence (D3 §1.2 `sync` group) ──────────────────────────────────────

  test('WONEPRP10-32: a poll interval below the floor is clamped, and says so '
      '[0728]', () async {
    final remote = MemoryRemote();
    final device = await seedRemote(remote);
    addTearDown(device.engine.dispose);

    final engine = WebworkSyncEngine(
      unit: WebworkDocumentSyncUnit(store: device.store, open: device.open),
      pollInterval: const Duration(seconds: 5),
    );
    addTearDown(engine.dispose);

    expect(engine.pollInterval, WebworkSyncEngine.minPollInterval);
    expect(WebworkSyncEngine.defaultPollInterval, const Duration(seconds: 300));
  });
}
