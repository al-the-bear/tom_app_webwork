/// A durable, failure-injectable [WebworkAnnotationStore] for the D11 §5
/// migration suites.
///
/// Extracted from `woneprpb21_backend_migration_test.dart` when woneprpc74
/// needed the same store to fail halfway. Two copies of a fixture whose whole
/// point is that state survives a re-open is exactly the kind of duplication
/// that ends with one of them quietly forgetting to be durable.
// intentionally-not-discovered: a fixture the migration suites import; it
// declares no tests of its own.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';

/// What a fake backend's transport failure looks like.
///
/// A type of its own, because the panel's message mapping has a deliberate
/// **last resort** branch for failures it cannot name — every backend's own
/// exceptions live behind entry points the shell may not import (S26) — and a
/// fixture that threw `Exception('boom')` would exercise that branch while
/// looking like a test that had not been finished.
class FakeAnnotationTransportFailure implements Exception {
  final WebworkAnnotationScope scope;
  final WebworkAnnotationBackend backend;

  const FakeAnnotationTransportFailure(this.scope, this.backend);

  @override
  String toString() => 'The "${backend.wire}" backend could not reach '
      '${scope.folder}: connection closed';
}

/// A store with **durable** state, keyed by folder and backend.
///
/// Not an in-memory stub that forgets on close, because the one behaviour D11
/// §5 singles out — "re-running an interrupted migration must be safe" — is
/// only observable across a re-open: the second run has to find the target
/// already holding what the first run put there. A fake whose state died with
/// the instance would make that test pass by construction and prove nothing.
///
/// So [loadAll] hydrates from the shared durable map, [persist] writes back to
/// it, and [retireSource] removes the folder's entry — which is exactly the
/// real contract, "make the durable state undiscoverable as this folder's
/// annotation source", observable as: a freshly built store on the same folder
/// loads nothing.
///
/// Deliberately *not* a stub that returns canned reports either — the
/// migration under test is the real `webworkMigrateAnnotations`, so the idempotence
/// and the per-kind counts are the production ones.
final class FakeDurableAnnotationStore extends WebworkAnnotationStoreBase {
  FakeDurableAnnotationStore(this.scope, this.backend, this._durable);

  @override
  final WebworkAnnotationScope scope;

  final WebworkAnnotationBackend backend;

  final Map<String, Map<String, WebworkSectionAnnotations>> _durable;

  int loads = 0;
  int disposals = 0;
  int retirements = 0;
  final List<Set<String>> persisted = [];

  // ── Failure injection ───────────────────────────────────────────────────
  //
  // Three points, because a migration can die at three *materially different*
  // places and the whole question woneprpc74 asks is what the folder looks
  // like afterwards. Before anything is written the answer is easy; after a
  // partial write it is the one the design's safety claim rests on.

  /// Makes [loadAll] throw — the target could not be opened at all.
  bool failLoad = false;

  /// Makes [loadSection] throw for this section — the copy dies mid-read,
  /// after earlier sections have already been buffered.
  String? failLoadSection;

  /// Makes [persist] write this many sections and then throw, leaving a
  /// **durable partial copy** — the shape a real interrupted migration has,
  /// since `webworkMigrateAnnotations` buffers every section and flushes once.
  int? failPersistAfter;

  /// Makes the first N retirements throw — a transport that refuses the one
  /// act D11 §5 calls irreversible, which must therefore stay retryable.
  int failRetireTimes = 0;

  /// Sections this store actually wrote through to durable state.
  final List<String> written = [];

  String get _key => '${scope.folder}|${backend.wire}';

  Map<String, WebworkSectionAnnotations> get _stored =>
      _durable.putIfAbsent(_key, () => {});

  @override
  Future<void> loadAll() async {
    loads++;
    if (failLoad) throw FakeAnnotationTransportFailure(scope, backend);
    // Copies, so a loaded store and the durable state are not the same lists —
    // an uncommitted mutation must not be visible to the next store built.
    for (final entry in _stored.entries) {
      state.sections[entry.key] = entry.value.copy();
    }
  }

  @override
  Future<void> loadSection(String sectionId) async {
    if (failLoadSection == sectionId) {
      throw FakeAnnotationTransportFailure(scope, backend);
    }
    await super.loadSection(sectionId);
  }

  @override
  Future<void> persist(Set<String> sections) async {
    persisted.add(sections);
    // Sorted, so "the first N" is the same N twice — `webworkMigrateAnnotations`
    // walks its sections sorted for the same reason.
    final ordered = sections.toList()..sort();
    for (final id in ordered) {
      if (failPersistAfter != null && written.length >= failPersistAfter!) {
        throw FakeAnnotationTransportFailure(scope, backend);
      }
      final bucket = state.sections[id];
      if (bucket == null || bucket.isEmpty) {
        _stored.remove(id);
      } else {
        _stored[id] = bucket.copy();
      }
      written.add(id);
    }
  }

  @override
  Future<void> retireSource() async {
    if (failRetireTimes > 0) {
      failRetireTimes--;
      throw FakeAnnotationTransportFailure(scope, backend);
    }
    retirements++;
    _durable.remove(_key);
  }

  @override
  Future<void> dispose() async {
    disposals++;
    await super.dispose();
  }
}
