/// The two-device sync harness shared by the D28 sync tests.
///
/// It was extracted from `woneprp10_sync_engine_test.dart` when a second suite
/// (woneprpb32) needed to run the same scenarios over a *different* journal
/// implementation. That is the whole reason [Device] takes a
/// [TomCommitJournal] rather than making one: the scenarios are about the
/// engine, and which journal is underneath them is exactly the variable the
/// durability suite varies.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:collection';
import 'dart:typed_data';

import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'package:tom_core_storage/testing.dart';
import 'section_fixtures.dart';

const idRoot = '4b1d7c60-0000-4a5b-8c6d-000000000001';
const idIntro = '4b1d7c60-0000-4a5b-8c6d-000000000002';
const idTasks = '4b1d7c60-0000-4a5b-8c6d-000000000003';
const idNotes = '4b1d7c60-0000-4a5b-8c6d-000000000004';
const idExtra = '4b1d7c60-0000-4a5b-8c6d-000000000005';

const locator = 'mem:/library/handbook.webwork';

final t0 = DateTime.utc(2026, 7, 28, 9);
DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

const sectionCodec = WebworkSectionCodec();

WebworkSection rootSection([List<String> childIds = const []]) =>
    WebworkSection(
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

WebworkDocument buildDoc(List<WebworkSection> sections) =>
    WebworkDocument.of(rootId: idRoot, sections: sections);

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

/// The whole document as the bundle serialization writes it: every file of a
/// fresh mode-a container, path → bytes.
///
/// Serialized rather than compared field by field, because D28 §6's claim is
/// that the two devices hold **byte-identical** documents — the manifest with
/// its `version`, its `preferences` and its §8.4 `conflicts:`, every section
/// fragment, and the `.history/` snapshot a conflict record names. A section
/// map comparison passes for two devices that disagree on any of those.
///
/// Written into an empty container with a pinned clock, so the only input is
/// the document: a device's own container also holds the history *it* wrote,
/// which is a record of what happened on that device and not part of the
/// document both of them now hold. A clone is serialized, because the bundle
/// writer stamps the snapshot path onto each §8.4 record it emits.
Future<Map<String, Uint8List>> documentBytes(WebworkDocument doc) async {
  final medium = TomMemoryBundleMedium();
  await const WebworkBundleStore().save(doc.clone(), medium, now: t0);
  return SplayTreeMap.of(medium.files);
}

/// Whether two documents serialize to the same bytes — see [documentBytes].
Future<bool> docEquals(WebworkDocument a, WebworkDocument b) async =>
    (await bytesDiffer(a, b)).isEmpty;

/// The container paths whose bytes differ between [a] and [b], including a
/// path only one of them has — empty when the documents are byte-identical.
/// A list rather than a flag so a failing expectation names what diverged.
Future<List<String>> bytesDiffer(WebworkDocument a, WebworkDocument b) async {
  final left = await documentBytes(a);
  final right = await documentBytes(b);
  return [
    for (final path in {...left.keys, ...right.keys})
      if (!_sameBytes(left[path], right[path])) path,
  ]..sort();
}

bool _sameBytes(Uint8List? a, Uint8List? b) {
  if (a == null || b == null) return a == null && b == null;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// One device: its own reachability, its own store, its own engine, over a
/// remote it shares with the other device.
class Device {
  final TomMemoryStorage storage;
  final WebworkDocumentStore store;
  final WebworkOpenDocument open;
  final TomCommitJournal journal;
  final TomSyncEngine engine;

  Device._(this.storage, this.store, this.open, this.journal, this.engine);

  static Device over(
    TomMemoryRemote remote,
    WebworkOpenDocument open, {
    TomMemoryStorage? storage,
    WebworkDocumentStore? store,
    TomCommitJournal? journal,
  }) {
    final backend = storage ?? TomMemoryStorage(remote);
    final documentStore = store ?? WebworkDocumentStore(backends: [backend]);
    final queue = journal ?? TomMemoryCommitJournal();
    return Device._(
      backend,
      documentStore,
      open,
      queue,
      TomSyncEngine(
        unit: WebworkDocumentSyncUnit(store: documentStore, open: open),
        journal: queue,
      ),
    );
  }

  /// The same device after a "restart": a brand-new engine over the same
  /// storage, the same on-disk journal, and a document re-read from the
  /// remote — i.e. a process that never saw the edit that is queued.
  ///
  /// The store is rebuilt too, since a store that survived would be carrying
  /// the previous process's cached heads and the restart would prove less than
  /// it claims.
  static Future<Device> restart(
    Device previous, {
    required TomCommitJournal journal,
  }) async {
    final store = WebworkDocumentStore(backends: [previous.storage]);
    return Device.over(
      previous.storage.remote,
      await store.open(previous.open.locator),
      storage: previous.storage,
      store: store,
      journal: journal,
    );
  }

  WebworkDocument get document => open.document;

  /// Edits a section in place — how an editor mutates a document.
  ///
  /// Nothing tells the engine: the body goes through the D2 §2.3 mutation API,
  /// the §8.2 event carries origin `user`, and the unit dirties for the real
  /// reason. That is the point of the harness — a scenario that nudged the
  /// engine by hand would prove the state machine and not the wiring.
  ///
  /// The stamp is then pinned through the restore path ([restateSection]),
  /// because §8.3 reconciles on `modified` and a sync test that took the wall
  /// clock would be asserting against the machine it runs on rather than
  /// against the ordering contract. Only the stamp differs by then, so that
  /// second write emits nothing and records nothing — the `user` event from
  /// the line above is the one the loop hears.
  void edit(String sectionId, String body, {required DateTime when}) {
    final doc = open.document;
    doc.updateContent(sectionId, {
      ...doc.sections[sectionId]!.content,
      'text': body,
    });
    restateSection(doc, sectionId, modified: when);
  }

  /// Adds a pre-stamped section through §2.3 `attachSection`, which is the
  /// creation path an editor uses and which emits origin `user`.
  ///
  /// Not the load path: that one is the stores' alone (S8), it emits origin
  /// `load`, and a section added that way would leave the document dirty in
  /// fact and clean to the loop. `attachSection` takes the section as given,
  /// so the fixture's `modified` stamp survives.
  void addSection(WebworkSection section) {
    open.document.attachSection(section);
  }
}

/// Creates the seed document at [locator] and returns the device that made it.
Future<Device> seedRemote(
  TomMemoryRemote remote, {
  TomCommitJournal? journal,
}) async {
  final storage = TomMemoryStorage(remote);
  final store = WebworkDocumentStore(backends: [storage]);
  final open = WebworkOpenDocument(locator: locator, document: seedDoc());
  await store.save(open, now: t0);
  return Device.over(
    remote,
    open,
    storage: storage,
    store: store,
    journal: journal,
  );
}

/// Opens the existing container as a second, independent device.
Future<Device> joinRemote(
  TomMemoryRemote remote, {
  TomCommitJournal? journal,
}) async {
  final storage = TomMemoryStorage(remote);
  final store = WebworkDocumentStore(backends: [storage]);
  return Device.over(
    remote,
    await store.open(locator),
    storage: storage,
    store: store,
    journal: journal,
  );
}

/// A device whose writes fail, holding one edit and one new section.
///
/// The E-group premise, shared so the durability suite runs the *same*
/// scenario rather than a lookalike of it.
Future<(Device a, Device b)> divergedWithOfflineB(
  TomMemoryRemote remote, {
  TomCommitJournal? journalB,
}) async {
  final a = await seedRemote(remote);
  final b = await joinRemote(remote, journal: journalB);

  b.storage.goOffline();
  b.edit(idTasks, 'b tasks', when: at(2));
  b.addSection(text(idNotes, 'b notes', modified: at(2)));
  await b.engine.syncNow();

  return (a, b);
}
