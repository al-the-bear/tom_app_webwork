/// D3 §6 "Forget this repo/location": removing a storage location and every
/// trace this device holds for it.
///
/// Removing the D3 §1.2 `locations` entry alone ([WebworkLocationRegistry.
/// forget]) is the convenience half — the place stops being offered. The
/// security half is everything else this device kept *because* of that
/// location, all of it keyed by the locators inside it:
///
/// | Trace | Where | Removed by |
/// | ----- | ----- | ---------- |
/// | per-file key overrides | `keys` group and the session's key registries | [WebworkKeyStore.removeOverride], [WebworkKeyRegistry.removeKeyFor] |
/// | blobs reachable only from it | the D3 §3 cache's `blobs/` | [WebworkStorageCache.scrubLocation] |
/// | its `meta/` | the D3 §3 cache's `meta/` | the same, under the backend's [WebworkStorage.cacheMetaScope] |
/// | its journal entries | the D3 §4 offline journal | [WebworkCommitJournal.scrubLocation] |
///
/// Journal entries are **unpushed work**, so the action is two steps: [survey]
/// says what forgetting would remove — the caller asks for confirmation, and
/// says plainly that the pending changes go with it — and [forget] removes it.
///
/// Nothing *at* the location is touched. A repository or folder that is
/// forgotten still holds every document it held; only this device's memory of
/// it goes.
library;

import '../keys/key_registry.dart';
import '../keys/key_store.dart';
import '../storage/storage.dart';
import '../storage/storage_cache.dart';
import '../sync/commit_journal.dart';
import 'location_prefix.dart';
import 'location_registry.dart';

/// What forgetting a location would remove, gathered before anything is.
class WebworkLocationTraces {
  final String location;

  /// Journal entries for containers inside the location — unpushed work that
  /// forgetting discards.
  final List<WebworkPendingCommit> unpushed;

  /// Locators inside the location with a per-file key override, persisted or
  /// session-only.
  final List<String> keyOverrides;

  const WebworkLocationTraces({
    required this.location,
    this.unpushed = const [],
    this.keyOverrides = const [],
  });

  /// Whether forgetting needs the stronger confirmation: it would discard
  /// changes that never reached the remote.
  bool get hasUnpushed => unpushed.isNotEmpty;

  /// The distinct documents [unpushed] is for.
  List<String> get unpushedLocators =>
      {for (final entry in unpushed) entry.locator}.toList()..sort();
}

/// What [WebworkLocationForgetting.forget] removed.
class WebworkForgottenLocation {
  final String location;

  /// Whether the `locations` entry's removal was persisted (see
  /// [WebworkLocationRegistry.forget]).
  final bool persisted;
  final int journalEntriesRemoved;
  final int keyOverridesRemoved;
  final WebworkCacheScrub cache;

  const WebworkForgottenLocation({
    required this.location,
    required this.persisted,
    this.journalEntriesRemoved = 0,
    this.keyOverridesRemoved = 0,
    this.cache = const WebworkCacheScrub(),
  });

  @override
  String toString() =>
      'WebworkForgottenLocation($location: '
      '$journalEntriesRemoved journal, $keyOverridesRemoved keys, $cache)';
}

/// Forgets a storage location and scrubs its traces (D3 §6).
///
/// Built **per action**, over whatever the composition root holds at that
/// moment: the key store is late-bound (it lives inside the settings
/// container), and a build without a cache or a journal passes null and has
/// nothing of that kind to scrub.
class WebworkLocationForgetting {
  final WebworkLocationRegistry locations;

  /// The persisted `keys` group, or null on a build that persists none.
  final WebworkKeyStore? keyStore;

  /// The session's key registries — documents and collaboration (P8) — which
  /// also hold overrides that were never persisted.
  final List<WebworkKeyRegistry> keyRegistries;
  final WebworkStorageCache? cache;
  final WebworkCommitJournal? journal;

  /// The backends this build offers, asked for the location's `meta/` scope.
  final List<WebworkStorage> backends;

  const WebworkLocationForgetting({
    required this.locations,
    this.keyStore,
    this.keyRegistries = const [],
    this.cache,
    this.journal,
    this.backends = const [],
  });

  /// What [forget] would remove for [location]. Changes nothing.
  Future<WebworkLocationTraces> survey(String location) async {
    final unpushed = [
      for (final entry
          in await journal?.pending() ?? const <WebworkPendingCommit>[])
        if (webworkLocationCovers(location, entry.locator)) entry,
    ];
    return WebworkLocationTraces(
      location: location,
      unpushed: unpushed,
      keyOverrides: (await _overridesUnder(location)).toList()..sort(),
    );
  }

  /// Forgets [location] and removes every trace of it this device holds.
  ///
  /// Call only after the user has confirmed what [survey] reported: the
  /// journal entries it removes are changes that never reached the remote.
  Future<WebworkForgottenLocation> forget(String location) async {
    // The meta scope is decided against the *other* locations before this one
    // is removed from the list it is compared with.
    final metaScope = _exclusiveMetaScope(location);

    final overrides = await _overridesUnder(location);
    for (final locator in overrides) {
      for (final registry in keyRegistries) {
        registry.removeKeyFor(locator);
      }
      await keyStore?.removeOverride(locator);
    }
    final dropped =
        await journal?.scrubLocation(location) ??
        const <WebworkPendingCommit>[];
    final scrub =
        await cache?.scrubLocation(location, metaScope: metaScope) ??
        const WebworkCacheScrub();
    final persisted = await locations.forget(location);
    return WebworkForgottenLocation(
      location: location,
      persisted: persisted,
      journalEntriesRemoved: dropped.length,
      keyOverridesRemoved: overrides.length,
      cache: scrub,
    );
  }

  Future<Set<String>> _overridesUnder(String location) async => {
    for (final locator
        in (await keyStore?.loadOverrides())?.keys ?? const <String>[])
      if (webworkLocationCovers(location, locator)) locator,
    for (final registry in keyRegistries)
      for (final locator in registry.overriddenLocators)
        if (webworkLocationCovers(location, locator)) locator,
  };

  /// The backend's `meta/` scope for [location], or null when it keeps none
  /// or another registered location shares it — records another location
  /// reaches are not this one's to remove.
  List<String>? _exclusiveMetaScope(String location) {
    List<String>? scopeOf(String locator) {
      for (final backend in backends) {
        if (!backend.handles(locator)) continue;
        return backend.cacheMetaScope(locator);
      }
      return null;
    }

    final scope = scopeOf(location);
    if (scope == null) return null;
    final key = scope.join('/');
    for (final other in locations.locations) {
      if (other.locator == location) continue;
      if (scopeOf(other.locator)?.join('/') == key) return null;
    }
    return scope;
  }
}
