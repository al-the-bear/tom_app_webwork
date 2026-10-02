/// The `"<major>.<minor>"` format version of a Webwork container (format
/// spec §10) — parsed in one place, for both serializations and the merge.
library;

import 'document.dart';
import 'errors.dart';

/// A parsed `formatVersion`.
final class WebworkFormatVersion {
  final int major;
  final int minor;

  const WebworkFormatVersion(this.major, this.minor);

  /// The version this build reads and writes
  /// ([WebworkDocument.currentFormatVersion]).
  static final WebworkFormatVersion current = WebworkFormatVersion.parse(
    WebworkDocument.currentFormatVersion,
  );

  /// Parses `"<major>.<minor>"`; a bare `"<major>"` reads as minor 0.
  ///
  /// Anything else is a [WebworkFormatException] naming [location]: a
  /// container whose version cannot be read cannot be judged compatible.
  factory WebworkFormatVersion.parse(String raw, {String? location}) {
    final match = RegExp(r'^\s*(\d+)(?:\.(\d+))?\s*$').firstMatch(raw);
    if (match == null) {
      throw WebworkFormatException(
        'formatVersion "$raw" is not "<major>.<minor>"',
        location: location,
      );
    }
    return WebworkFormatVersion(
      int.parse(match.group(1)!),
      int.parse(match.group(2) ?? '0'),
    );
  }

  /// Refuses a container whose [stored] version has a newer major than
  /// [current] (§10): throws [WebworkVersionException] naming both versions
  /// and [location]. A newer minor is read-compatible and passes.
  static void checkReadable(String stored, {String? location}) {
    final found = WebworkFormatVersion.parse(stored, location: location);
    if (found.major > current.major) {
      throw WebworkVersionException(
        found: stored,
        supported: WebworkDocument.currentFormatVersion,
        location: location,
      );
    }
  }

  @override
  String toString() => '$major.$minor';
}
