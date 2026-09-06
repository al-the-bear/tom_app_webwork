/// The annotation store shape a **synced** sidecar takes.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';

/// An annotation store with no backend of its own.
///
/// The right shape for a **synced** sidecar, not a stand-in for one: once a
/// folder's collaboration file is a sync unit, the unit owns the container I/O
/// — it reads it to merge and writes it under compare-and-swap — so a store
/// that also persisted would be the second writer D11 §9 criterion 17 forbids.
/// What the store still owns is the in-memory state, the dirty set and the
/// change stream, and those are exactly what the unit reads.
final class InMemoryAnnotationStore extends WebworkAnnotationStoreBase {
  @override
  final WebworkAnnotationScope scope;

  InMemoryAnnotationStore(this.scope);

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  /// Nothing to retire: the sync unit owns the container, so this store has no
  /// durable source of its own to make undiscoverable.
  @override
  Future<void> retireSource() async {}
}
