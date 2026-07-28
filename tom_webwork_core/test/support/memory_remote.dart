/// An in-memory CAS remote, and per-device [WebworkStorage] views onto it.
///
/// The point of splitting these two is the two-device tests: convergence is a
/// claim about **one** remote seen by **two** independently-failing clients, so
/// the container state is shared and the reachability switch is not.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The shared container store. Head-guarded exactly as D3 §2.3 requires.
class MemoryRemote {
  final Map<String, Map<String, String>> _files = {};
  final Map<String, int> _revisions = {};

  /// Every commit that landed, in order — the "one atomic commit per save"
  /// trail D28 §9 expects a GitHub history to show.
  final List<String> commits = [];

  bool exists(String locator) => _files.containsKey(locator);

  String? headOf(String locator) {
    final revision = _revisions[locator];
    return revision == null ? null : 'h$revision';
  }

  Map<String, String> snapshot(String locator) =>
      Map.of(_files[locator] ?? const {});

  String apply(String locator, WebworkChangeset changeset, String? message) {
    final files = _files.putIfAbsent(locator, () => {});
    for (final entry in changeset.writes.entries) {
      files[entry.key] = utf8.decode(entry.value);
    }
    files.removeWhere((path, _) => changeset.deletes.contains(path));
    final revision = (_revisions[locator] ?? 0) + 1;
    _revisions[locator] = revision;
    commits.add(message ?? '<no message>');
    return 'h$revision';
  }
}

/// One device's view of [remote].
///
/// Reachability is modelled in two switches rather than one because offline is
/// not symmetric in this system: D3 §3 serves **reads** from the local cache
/// while offline, so the ordinary offline document is one whose *writes* fail —
/// which is precisely the case that produces a journal entry (D3 §4), since the
/// changeset can still be built. A full blackout ([readsFail]) is the weaker
/// case where there is nothing to journal.
class MemoryStorage extends WebworkStorage {
  final MemoryRemote remote;

  bool writesFail = false;
  bool readsFail = false;

  /// When set, every request is refused for quota — the *reachable but
  /// throttled* case, which is not the same failure as [readsFail].
  DateTime? rateLimitedUntil;

  /// One-locator head reads, so a test can show what an unbatched loop costs.
  int headOfCalls = 0;

  /// Batched head reads — the number of *requests* a tick actually spends.
  int headsOfCalls = 0;

  /// Fired just before a commit is applied — the hook the edit-during-sync
  /// test uses to land an edit inside a cycle.
  void Function()? onCommit;

  MemoryStorage(this.remote);

  /// Puts the device offline in the ordinary sense: reads still come from the
  /// cache, writes do not reach the remote.
  void goOffline() => writesFail = true;

  void goOnline() {
    writesFail = false;
    readsFail = false;
  }

  @override
  bool handles(String locator) => locator.startsWith('mem:');

  @override
  Future<List<WebworkStorageEntry>> list(String locator) async {
    _guardRead(locator);
    return [
      for (final path in remote.snapshot(locator).keys)
        WebworkStorageEntry(
          name: path.split('/').last,
          path: path,
          kind: WebworkEntryKind.file,
        ),
    ];
  }

  @override
  Future<Uint8List> readBytes(String locator) async {
    _guardRead(locator);
    throw UnsupportedError('MemoryStorage serves folder bundles only');
  }

  @override
  Future<BundleMedium> readBundle(String locator) async {
    _guardRead(locator);
    return MemoryBundleMedium(remote.snapshot(locator));
  }

  @override
  Future<String> commit(
    String locator,
    WebworkChangeset changeset, {
    String? expectedHead,
    String? message,
  }) async {
    final until = rateLimitedUntil;
    if (until != null) {
      throw WebworkRateLimitException(locator, resetAt: until);
    }
    if (writesFail) {
      throw WebworkStorageException(locator, 'device is offline');
    }
    final actual = remote.headOf(locator);
    if (actual != expectedHead) {
      throw WebworkCasConflictException(
        locator,
        expectedHead: expectedHead,
        actualHead: actual,
      );
    }
    onCommit?.call();
    if (changeset.isEmpty) return actual ?? WebworkStorage.emptyHead;
    return remote.apply(locator, changeset, message);
  }

  @override
  Future<void> delete(String locator) async {}

  @override
  Future<String?> headOf(String locator) async {
    headOfCalls++;
    _guardRequest(locator);
    return remote.headOf(locator);
  }

  /// Answers every locator in one request, as the GitHub backend does for the
  /// documents sharing a repository and branch.
  @override
  Future<Map<String, String?>> headsOf(Iterable<String> locators) async {
    headsOfCalls++;
    final all = locators.toList();
    _guardRequest(all.isEmpty ? '' : all.first);
    return {for (final locator in all) locator: remote.headOf(locator)};
  }

  void _guardRead(String locator) {
    _guardRequest(locator);
    if (!remote.exists(locator)) {
      throw WebworkContainerNotFoundException(locator);
    }
  }

  void _guardRequest(String locator) {
    final until = rateLimitedUntil;
    if (until != null) {
      throw WebworkRateLimitException(locator, resetAt: until);
    }
    if (readsFail) throw WebworkStorageException(locator, 'device is offline');
  }
}
