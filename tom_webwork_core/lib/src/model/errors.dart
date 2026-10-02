/// Structural violations found while reading or writing a container
/// (spec_core_model §8.3).
///
/// Distinct from [StateError] on purpose: a format exception says *the artifact
/// is wrong*, which a UI can report against the file, whereas a state error says
/// *this program is wrong*.
class WebworkFormatException implements Exception {
  final String message;

  /// The container, file or entry the violation was found in, when known.
  final String? location;

  const WebworkFormatException(this.message, {this.location});

  @override
  String toString() => location == null
      ? 'WebworkFormatException: $message'
      : 'WebworkFormatException: $message (in $location)';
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
