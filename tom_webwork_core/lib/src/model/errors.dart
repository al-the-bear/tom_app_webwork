/// Structural violations found while reading or writing a container
/// (spec_core_model §8.3).
///
/// Distinct from [StateError] and [ArgumentError] on purpose: a format
/// exception says *the artifact is wrong*, which a UI can report against the
/// file, whereas those two say *this program is wrong* — the mutation API
/// throws them for a call it refuses (D2 §8.3), never this.
///
/// Every load-time structural problem is one of these, and each carries the
/// container locator and, where one applies, the section UUID, so a failure
/// ten frames deep still names what was being read.
class WebworkFormatException implements Exception {
  final String message;

  /// The container, file or entry the violation was found in, when known.
  final String? location;

  /// The section the violation belongs to, when it belongs to one.
  final String? sectionId;

  const WebworkFormatException(this.message, {this.location, this.sectionId});

  /// This exception, placed: [location] and [sectionId] fill whichever of the
  /// two it does not already carry.
  ///
  /// A decoder that reads one fragment knows the section and not the
  /// container; the store that called it knows the container. The store adds
  /// what it knows on the way out rather than each decoder being handed a
  /// locator it has no other use for.
  WebworkFormatException at({String? location, String? sectionId}) =>
      WebworkFormatException(
        message,
        location: this.location ?? location,
        sectionId: this.sectionId ?? sectionId,
      );

  @override
  String toString() {
    final where = [
      if (sectionId != null) 'section $sectionId',
      if (location != null) 'in $location',
    ];
    return where.isEmpty
        ? 'WebworkFormatException: $message'
        : 'WebworkFormatException: $message (${where.join(' ')})';
  }
}

/// A container in a Webwork form that is **not a Webwork document** — a
/// KeePass database named `*.webwork.kdbx`, whose meta custom data lacks
/// `webwork.rootEntry` or `webwork.formatVersion` (D12 §2.1).
///
/// A [WebworkFormatException], so every caller that reports a broken
/// container reports this one too, naming the file. Its own type, because a
/// host that claimed the file by its name and bytes — Forge's `openUri` — has
/// to tell "this is somebody else's file" from "this Webwork document is
/// damaged": the first is a decline, said as such, the second a failed open.
/// The markers are inside the encrypted body, so this can only be known once
/// a key has opened the file.
class WebworkForeignContainerException extends WebworkFormatException {
  const WebworkForeignContainerException(
    super.message, {
    super.location,
  });

  /// The same refusal, placed — still a foreign container, so a caller that
  /// adds the locator on the way out does not turn a decline into a failure.
  @override
  WebworkForeignContainerException at({String? location, String? sectionId}) =>
      WebworkForeignContainerException(
        message,
        location: this.location ?? location,
      );
}

/// A container written in a newer **major** `formatVersion` than this build
/// reads (format spec §10, spec_core_model §8.3).
///
/// A major increment may change structure incompatibly, so loading such a
/// document as the current version would misread it and the next save would
/// write it back in the older shape — losing whatever the newer format added.
/// The load is refused instead; a newer *minor* version loads.
class WebworkVersionException implements Exception {
  /// The `formatVersion` the container declares.
  final String found;

  /// The format version this build reads and writes.
  final String supported;

  /// The container the version was read from, when known.
  final String? location;

  const WebworkVersionException({
    required this.found,
    required this.supported,
    this.location,
  });

  /// The sentence for a person: both versions, the container and the remedy.
  String get message =>
      '${location == null ? 'This document' : 'The document at $location'} '
      'is in Webwork format $found, which is newer than format $supported '
      'that this version of Webwork reads. Update Webwork to open it.';

  @override
  String toString() => 'WebworkVersionException: $message';
}

/// Two sections of one bundle would be written to the same file name
/// (format spec §5.2).
///
/// The name is `<slug>--<short-id>.webwork.yaml`, so this happens only when
/// two sections share both their headline slug and the first eight hex digits
/// of their UUID. Writing both would leave one file holding the other's
/// content, so the save fails before it writes anything.
class WebworkNameCollisionException implements Exception {
  /// The file name both sections map to.
  final String fileName;

  /// The two section UUIDs that collide, in document order.
  final String firstSectionId;
  final String secondSectionId;

  /// The container being saved, when known.
  final String? location;

  const WebworkNameCollisionException({
    required this.fileName,
    required this.firstSectionId,
    required this.secondSectionId,
    this.location,
  });

  String get message =>
      'Sections $firstSectionId and $secondSectionId would both be saved as '
      '$fileName${location == null ? '' : ' in $location'}. Rename one of '
      'their headlines and save again.';

  @override
  String toString() => 'WebworkNameCollisionException: $message';
}

/// Merge inputs that are not two copies of one document (format spec §8.3
/// rule 4): their root sections differ, or their `formatVersion`s have
/// different majors.
///
/// Thrown before any section is compared. A per-UUID merge of two unrelated
/// documents would produce a union nobody authored, and one across a major
/// version would classify sections written under different structures as edits
/// of each other.
class WebworkMergeRefusedException implements Exception {
  /// What disagrees, as a sentence naming both values.
  final String reason;

  /// The container being merged into, when known.
  final String? location;

  const WebworkMergeRefusedException(this.reason, {this.location});

  String get message =>
      '${location == null ? 'The two copies' : 'The copy at $location and '
          'the one being merged'} are not the same document: $reason';

  @override
  String toString() => 'WebworkMergeRefusedException: $message';
}

/// A fragment that is not well-formed YAML because a **tab** sits in a block
/// scalar's indentation (D33 §2.5).
///
/// Only hand-editing produces one: Webwork writes spaces only, and normalizes
/// leading tabs away before a source reaches the model (D33 §2.4). Thrown by
/// `WebworkSectionCodec.decode` in place of the parser's generic complaint, so a
/// store can report the specific cause against the part; [line] is 1-based
/// within the fragment.
class WebworkBlockScalarTabException implements Exception {
  /// The 1-based fragment line holding the tab.
  final int line;

  /// What the YAML parser said, kept for diagnosis.
  final String? parserMessage;

  const WebworkBlockScalarTabException(this.line, {this.parserMessage});

  /// D33 §2.5's wording of the cause.
  static const String cause = 'tab character in block-scalar indentation; '
      'Webwork writes spaces only (D33 §2.4)';

  @override
  String toString() => 'WebworkBlockScalarTabException: line $line: $cause';
}

/// One part of a container that could not be loaded — a **per-part** hard
/// load error (D33 §2.5).
///
/// The rest of the document loads: a document is not lost because one part
/// was hand-broken. The part is absent from the model, and the store that read
/// it leaves it **untouched on disk** when the document is saved back into the
/// same container, so the next save does not turn a load error into a
/// deletion. Saving into a different container cannot carry it — the model
/// never understood it — which is why the error stays on the document
/// ([WebworkDocument.partLoadErrors]) for a UI to report. A reference to the
/// section resolves to nothing, and `unresolvedFrom` says why
/// (`WebworkUnresolvedReason.unreadablePart`).
///
/// The one part that cannot be absent is the root: a store meeting this error
/// on the root part refuses the load with [rootRefusal] instead.
class WebworkPartLoadError {
  /// The container's locator, when the store was given one.
  final String? container;

  /// The part as the container names it: the section file name in mode a, the
  /// entry UUID in mode b.
  final String part;

  /// The section id the container binds to the part — the manifest key in mode
  /// a, the entry UUID in mode b.
  final String sectionId;

  /// The 1-based line within the part, when the cause has one.
  final int? line;

  /// The specific cause, as a sentence fragment.
  final String cause;

  const WebworkPartLoadError({
    this.container,
    required this.part,
    required this.sectionId,
    this.line,
    required this.cause,
  });

  /// One line for a person: container, part, line and cause.
  String get message => [
        if (container != null) '$container: ',
        part,
        if (line != null) ', line $line',
        ': $cause',
      ].join();

  /// The part, the line and the cause — [message] without the container, for
  /// a sentence that has already named it.
  String get detail => [
        part,
        if (line != null) ', line $line',
        ': $cause',
      ].join();

  /// The refusal a store throws when this part holds the **root** (D1 §5.3,
  /// D33 §2.5). A document whose root cannot be read has nothing to open, so
  /// the load fails naming the container, the part and the line — rather than
  /// loading a document whose `root` throws later, which no caller can report
  /// against the file.
  WebworkFormatException get rootRefusal => WebworkFormatException(
        'the root section $sectionId could not be read: $detail',
        location: container,
        sectionId: sectionId,
      );

  @override
  String toString() => 'WebworkPartLoadError: $message';
}
