/// The D11 §7.3 offline journal for annotation mutations.
///
/// The journal is **operation-granular, not bucket-granular**, and that is the
/// whole design. A queue of "here is what section X's annotations look like
/// now" would, on replay, overwrite whatever a colleague added to X while we
/// were offline — the silent drop D11 §7.3 forbids in as many words. A queue of
/// "add comment c7", "set todo t3 to completed" replays *through* a concurrent
/// remote edit instead of over it.
///
/// Ordering is global rather than per-section: `remove(id)` after `add(id)`
/// must stay in that order, and a key that sorts by the time the entry was
/// queued gives that while still letting a reader group by section.
///
/// **An entry's identity is minted, never assigned from what is already
/// there.** The queue is shared by construction — a second process, or a
/// second store on the same folder — and a journal that numbered an entry
/// `max(existing) + 1` read the file, chose, and wrote the file back; two
/// writers doing that at once each read the same file and the second write
/// replaced the first, so one mutation was gone from the only record of it
/// (measured, `woneprpd85`). So the journal is a **directory of one file per
/// entry**: an append is one atomic write (the `TomBundleMedium` contract) and
/// touches no other writer's file, `pending` lists the directory, `complete`
/// deletes one file. The key is `<queuedAt µs>-<instance>-<counter>`, which
/// sorts by time across writers on one device and by counter within one.
library;

import 'package:tom_basics/utilities.dart';
import 'dart:math';

import 'package:meta/meta.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:yaml/yaml.dart' as yaml;

import '../model/annotation.dart';

/// One queued mutation.
///
/// [payload] is the serialized annotation — the same map the codec writes — so
/// a replay needs nothing from memory and survives a process restart. It is
/// null for [WebworkAnnotationChangeKind.removed], where the id is the whole
/// instruction.
class WebworkAnnotationJournalEntry {
  /// The entry's identity and its replay order —
  /// `<queuedAt µs>-<instance>-<counter>` — minted by the journal that
  /// appended it and never reused.
  final String key;

  final String sectionId;
  final WebworkAnnotationKind kind;
  final WebworkAnnotationChangeKind change;
  final String id;
  final Map<String, Object?>? payload;

  /// When the mutation was made locally — reported to the user when a replay
  /// surfaces a conflict, so "which of these two edits is older" is answerable
  /// without guessing from the remote's timestamps.
  final DateTime queuedAt;

  WebworkAnnotationJournalEntry({
    required this.key,
    required this.sectionId,
    required this.kind,
    required this.change,
    required this.id,
    required this.queuedAt,
    this.payload,
  }) {
    if ((change == WebworkAnnotationChangeKind.removed) != (payload == null)) {
      throw ArgumentError(
        'A journal entry carries a payload iff it is not a removal; '
        'got change=${change.name} payload=${payload == null ? 'null' : 'set'}',
      );
    }
  }

  Map<String, Object?> toMap() => {
        'key': key,
        'section': sectionId,
        'kind': kind.name,
        'change': change.name,
        'id': id,
        'queuedAt': webworkEncodeAnnotationTime(queuedAt),
        if (payload != null) 'payload': payload,
      };

  static WebworkAnnotationJournalEntry fromMap(Map<dynamic, dynamic> map) {
    final change = _byName(
      WebworkAnnotationChangeKind.values,
      map['change'],
      'change',
    );
    final rawPayload = map['payload'];
    return WebworkAnnotationJournalEntry(
      key: map['key'] as String,
      sectionId: map['section'] as String,
      kind: _byName(WebworkAnnotationKind.values, map['kind'], 'kind'),
      change: change,
      id: map['id'] as String,
      queuedAt: webworkDecodeAnnotationTime(map['queuedAt'], 'queuedAt'),
      payload: rawPayload == null
          ? null
          : {
              for (final entry in (rawPayload as Map).entries)
                entry.key.toString(): _plain(entry.value),
            },
    );
  }

  static T _byName<T extends Enum>(List<T> values, Object? raw, String field) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    throw FormatException(
      'Unknown annotation journal $field "$raw"; expected one of '
      '${values.map((v) => v.name).join(', ')}',
    );
  }

  /// Unwraps the `yaml` package's views so a replayed payload is
  /// indistinguishable from one that never left memory.
  static Object? _plain(Object? value) => switch (value) {
        yaml.YamlMap map => {
            for (final entry in map.entries)
              entry.key.toString(): _plain(entry.value),
          },
        yaml.YamlList list => [for (final item in list) _plain(item)],
        _ => value,
      };

  @override
  String toString() => 'WebworkAnnotationJournalEntry($key '
      '${change.name} ${kind.name} $id on $sectionId)';
}

/// Which of a folder's two queues a file holds.
enum WebworkAnnotationQueue {
  /// D11 §7.3: requests of the Issues backend that never landed.
  undelivered('annotation-journal'),

  /// D11 §7.4: mutations made while a sync unit owns the container, which
  /// its next push will carry.
  unpushed('annotation-pending');

  final String prefix;

  const WebworkAnnotationQueue(this.prefix);
}

/// A durable, ordered queue of annotation mutations awaiting a remote.
abstract interface class WebworkAnnotationJournal {
  /// Queues [entry]-worth of mutation, returning the stored entry (with the
  /// key the journal minted).
  Future<WebworkAnnotationJournalEntry> append({
    required String sectionId,
    required WebworkAnnotationKind kind,
    required WebworkAnnotationChangeKind change,
    required String id,
    Map<String, Object?>? payload,
  });

  /// Everything still awaiting replay, oldest first.
  Future<List<WebworkAnnotationJournalEntry>> pending();

  /// Drops the entry with [key].
  ///
  /// Called **only after** the corresponding API call succeeded (D11 §7.3):
  /// dropping on attempt would lose the mutation the moment the network flaps
  /// mid-replay.
  Future<void> complete(String key);

  /// Drops everything. For an operator abandoning a queue they have decided
  /// not to replay — never part of a normal replay.
  Future<void> clear();
}

/// Mints entry keys for one journal instance.
///
/// `<queuedAt µs, 16 digits>-<instance, 8 hex>-<counter, 8 hex>`: fixed
/// widths so the string order is the numeric order. Two instances on one
/// device share a clock, so their entries interleave by time; two entries of
/// one instance in the same microsecond keep their order by the counter; two
/// instances in the same microsecond order by instance, which is arbitrary
/// and harmless — they are different writers with no order between them.
final class _KeyMinter {
  final DateTime Function() clock;
  final String instance;
  int _counter = 0;

  _KeyMinter(this.clock)
      : instance = Random().nextInt(0x7fffffff).toRadixString(16).padLeft(8, '0');

  String next(DateTime queuedAt) =>
      '${queuedAt.microsecondsSinceEpoch.toString().padLeft(16, '0')}-'
      '$instance-${(_counter++).toRadixString(16).padLeft(8, '0')}';
}

/// Journal held in memory. For tests, and for a session that has explicitly
/// chosen not to persist a queue across restarts.
final class WebworkMemoryAnnotationJournal implements WebworkAnnotationJournal {
  final List<WebworkAnnotationJournalEntry> _entries = [];
  late final _KeyMinter _keys = _KeyMinter(clock);

  final DateTime Function() clock;

  WebworkMemoryAnnotationJournal({DateTime Function()? clock})
      : clock = clock ?? (() => DateTime.now().toUtc());

  @override
  Future<WebworkAnnotationJournalEntry> append({
    required String sectionId,
    required WebworkAnnotationKind kind,
    required WebworkAnnotationChangeKind change,
    required String id,
    Map<String, Object?>? payload,
  }) async {
    final queuedAt = clock();
    final entry = WebworkAnnotationJournalEntry(
      key: _keys.next(queuedAt),
      sectionId: sectionId,
      kind: kind,
      change: change,
      id: id,
      queuedAt: queuedAt,
      payload: payload,
    );
    _entries.add(entry);
    return entry;
  }

  @override
  Future<List<WebworkAnnotationJournalEntry>> pending() async =>
      List.unmodifiable(_entries);

  @override
  Future<void> complete(String key) async =>
      _entries.removeWhere((e) => e.key == key);

  @override
  Future<void> clear() async => _entries.clear();
}

/// Journal persisted as a **directory of one YAML file per entry** in a
/// [TomBundleMedium].
///
/// Over the medium rather than `dart:io` for the same reason the sidecar is:
/// the journal must work over a real folder, an in-memory one, and a remote
/// one, and none of that is the journal's business. One file per entry
/// rather than one file per queue because the queue has more than one
/// writer by construction (see the library comment): an append is then one
/// write of one new file, and no writer ever rewrites another's entry.
final class WebworkMediumAnnotationJournal implements WebworkAnnotationJournal {
  /// Deliberately dot-prefixed and outside the section-file naming scheme, so
  /// a bundle load never mistakes a queue for a document part.
  @visibleForTesting
  static const defaultPath = '.webwork/annotation-journal';

  static const formatVersion = '2';

  final TomBundleMedium medium;

  /// The directory in [medium] this queue lives under — [pathFor] when one
  /// medium serves more than one folder.
  final String path;

  final DateTime Function() clock;

  late final _KeyMinter _keys = _KeyMinter(clock);

  WebworkMediumAnnotationJournal({
    required this.medium,
    this.path = defaultPath,
    DateTime Function()? clock,
  }) : clock = clock ?? (() => DateTime.now().toUtc());

  String _fileFor(String key) => '$path/$key.yaml';

  /// The queue file for [scope] under a medium shared by every folder.
  ///
  /// **One queue per folder is a correctness requirement, not tidiness.** A
  /// journal entry names a section and nothing else, so a shared file cannot
  /// say whose entry an entry is — and [WebworkGitHubIssueAnnotationStore]'s
  /// replay upserts into `bucketFor`, which *creates* a bucket it does not
  /// find. One shared queue across two open GitHub folders would therefore end
  /// with folder A pushing folder B's annotations into A's repository.
  ///
  /// Keyed by a digest of the locator rather than by the locator: a folder
  /// locator carries `/`, `:` and whatever else a user typed, none of which is
  /// a filename on every platform this ships to. The readable tail is there so
  /// a person looking at the directory can tell which queue is which.
  ///
  /// A hand-rolled digest rather than a cryptographic one, and above all rather
  /// than `String.hashCode`. There is no adversary picking folder names, so the
  /// only requirement is that the *same* folder resolves to the *same* file
  /// after a restart — which is exactly what `hashCode` does not promise across
  /// VM versions, and a queue nobody can find again is a queue that lost the
  /// writes it existed to keep.
  ///
  /// Two 30-bit accumulators rather than one 64-bit one because this compiles
  /// to JavaScript, where an integer is a double: a 64-bit FNV-1a is not merely
  /// inexact there, its literals do not compile at all. Each step stays under
  /// 2^35 and is therefore exact on both platforms, and the pair gives 60 bits.
  ///
  /// [queue] tells two queues of one folder apart: the §7.3 queue of requests
  /// that never landed, and the §7.4 queue of mutations a sync unit has not
  /// pushed. A folder has one backend at a time, but it may change backend,
  /// and the queue of the one it left is not the other's to replay.
  static String pathFor(
    WebworkAnnotationScope scope, {
    WebworkAnnotationQueue queue = WebworkAnnotationQueue.undelivered,
  }) {
    var a = 0;
    var b = 0;
    for (final unit in scope.folder.codeUnits) {
      a = (a * 31 + unit) & 0x3fffffff;
      b = (b * 131 + unit + 7) & 0x3fffffff;
    }
    final tail = scope.folder
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final readable = tail.length <= 40 ? tail : tail.substring(tail.length - 40);
    return '.webwork/${queue.prefix}-'
        '${a.toRadixString(16).padLeft(8, '0')}'
        '${b.toRadixString(16).padLeft(8, '0')}'
        '${readable.isEmpty ? '' : '-$readable'}';
  }

  @override
  Future<WebworkAnnotationJournalEntry> append({
    required String sectionId,
    required WebworkAnnotationKind kind,
    required WebworkAnnotationChangeKind change,
    required String id,
    Map<String, Object?>? payload,
  }) async {
    // One new file, nothing read, nothing rewritten: a second writer's
    // append lands beside this one rather than under it.
    final queuedAt = clock();
    final entry = WebworkAnnotationJournalEntry(
      key: _keys.next(queuedAt),
      sectionId: sectionId,
      kind: kind,
      change: change,
      id: id,
      queuedAt: queuedAt,
      payload: payload,
    );
    await medium.writeString(
      _fileFor(entry.key),
      tomEmitYamlDocument({
        'journal': {'version': formatVersion, 'entry': entry.toMap()},
      }),
    );
    return entry;
  }

  @override
  Future<List<WebworkAnnotationJournalEntry>> pending() async {
    final entries = <WebworkAnnotationJournalEntry>[];
    for (final file in await _files()) {
      final root = yaml.loadYaml(await medium.readString(file));
      if (root is! Map) continue;
      final journal = root['journal'];
      if (journal is! Map) continue;
      final raw = journal['entry'];
      if (raw is! Map) continue;
      entries.add(WebworkAnnotationJournalEntry.fromMap(raw));
    }
    // Oldest first: the key is the time, and the file name is the key.
    return entries..sort((a, b) => a.key.compareTo(b.key));
  }

  @override
  Future<void> complete(String key) => medium.delete(_fileFor(key));

  @override
  Future<void> clear() async {
    for (final file in await _files()) {
      await medium.delete(file);
    }
  }

  /// The entry files under [path]. A drained queue is an empty listing, so it
  /// leaves no artifact behind for a reader to wonder about.
  Future<List<String>> _files() async {
    final prefix = '$path/';
    return [
      for (final file in await medium.listFiles())
        if (file.startsWith(prefix) &&
            file.endsWith('.yaml') &&
            !file.substring(prefix.length).contains('/'))
          file,
    ];
  }
}
