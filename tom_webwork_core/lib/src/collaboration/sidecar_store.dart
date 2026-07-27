/// The D11 §2.1 sidecar annotation backend: one `collaboration.webwork.yaml`
/// per folder, shared by every document in it.
library;

import '../model/annotation.dart';
import '../model/collaboration.dart';
import '../store/bundle_medium.dart';
import '../store/bundle_store.dart';
import 'annotation_merge.dart';
import 'annotation_store.dart';

/// The canonical file names D11 §4.1 discovers, in precedence order.
class WebworkCollaborationFiles {
  /// The encrypted form (D11 §2.2). Wins discovery when both exist —
  /// encryption is the stronger guarantee.
  static const kdbx = 'collaboration.webwork.kdbx';

  /// The plaintext form (D11 §2.1).
  static const yaml = 'collaboration.webwork.yaml';

  /// Where a replaced sidecar is snapshotted, mirroring the bundle convention
  /// (D1 §5.5).
  static const historyDir = '.history/collaboration';

  const WebworkCollaborationFiles._();
}

/// `WebworkAnnotationStore` over the folder's plaintext collaboration file.
///
/// The folder is reached through [BundleMedium] — the same keyed file
/// abstraction the bundle store and the GitHub document storage already use —
/// so a sidecar works unchanged over a real directory, an in-memory folder, or
/// a remote one, and needs no filesystem knowledge of its own.
final class WebworkSidecarAnnotationStore extends WebworkAnnotationStoreBase {
  static const _codec = WebworkCollaborationCodec();

  final BundleMedium medium;

  @override
  final WebworkAnnotationScope scope;

  /// Clock for `.history/` stamps; injectable so a test can assert the exact
  /// snapshot path rather than glob for it.
  final DateTime Function() clock;

  /// The content as last read from (or written to) the file — the **merge
  /// ancestor**. Without it a concurrent edit by another process could only be
  /// detected, not merged: every item the other process added would look like
  /// one we deleted.
  WebworkCollaboration _base = WebworkCollaboration();
  String? _baseText;

  /// Conflicts auto-resolved by the last [flush] (D11 §7.2). Surfaced rather
  /// than logged: the shell renders them in the section-scoped three-way merge
  /// view, and a silent auto-resolution is exactly the data loss the merge
  /// exists to prevent.
  final List<WebworkAnnotationConflict> conflicts = [];

  WebworkSidecarAnnotationStore({
    required this.medium,
    required this.scope,
    DateTime Function()? clock,
  }) : clock = clock ?? (() => DateTime.now().toUtc());

  /// Whether this folder already holds a plaintext sidecar.
  bool get exists => medium.exists(WebworkCollaborationFiles.yaml);

  @override
  Future<void> loadAll() async {
    final text = exists ? medium.readString(WebworkCollaborationFiles.yaml) : null;
    _baseText = text;
    _base = text == null ? WebworkCollaboration() : _codec.decode(text);
    state.sections
      ..clear()
      ..addAll(_base.copy().sections);
  }

  /// Writes the whole file. [sections] is ignored: the sidecar is one document
  /// with no addressable parts, so a partial write is not a thing it can do.
  ///
  /// Before writing it re-reads the file. If another process changed it since
  /// we loaded, the two versions are merged per `(section, kind, id)` rather
  /// than overwritten — the concurrency guarantee of D11 §7.2, and the reason
  /// [_base] is kept at all.
  @override
  Future<void> persist(Set<String> sections) async {
    conflicts.clear();
    final onDisk =
        exists ? medium.readString(WebworkCollaborationFiles.yaml) : null;

    if (onDisk != _baseText) {
      final theirs =
          onDisk == null ? WebworkCollaboration() : _codec.decode(onDisk);
      final result = mergeAnnotations(state, theirs, base: _base);
      conflicts.addAll(result.conflicts);
      state.sections
        ..clear()
        ..addAll(result.merged.sections);
    }

    final text = _codec.encode(state);
    if (onDisk != null && onDisk != text) {
      _snapshotHistory(onDisk);
    }
    medium.writeString(WebworkCollaborationFiles.yaml, text);
    _baseText = text;
    _base = state.copy();
  }

  void _snapshotHistory(String previous) {
    final stamp = WebworkBundleStore.historyTimestamp(clock());
    var path = '${WebworkCollaborationFiles.historyDir}/$stamp.webwork.yaml';
    var counter = 1;
    while (medium.exists(path)) {
      path = '${WebworkCollaborationFiles.historyDir}/'
          '${stamp}_$counter.webwork.yaml';
      counter++;
    }
    medium.writeString(path, previous);
  }

  /// Prior versions of the sidecar, oldest first — the whole-file history
  /// D11 §2.1 specifies.
  List<String> historyFiles() => medium
      .listFiles()
      .where((f) => f.startsWith('${WebworkCollaborationFiles.historyDir}/'))
      .toList()
    ..sort();
}
