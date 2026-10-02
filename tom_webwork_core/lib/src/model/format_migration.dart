/// One-way migration of an older-major container (format spec §10).
///
/// A major increment may change structure incompatibly, so a reader that
/// meets an older major cannot build sections from its fragments as they
/// stand. It applies the registered chain — one [WebworkFormatMigration] per
/// major step — to every fragment it decodes from that container, before the
/// codec turns it into a section. The load writes nothing; the first save is
/// the migrating write, and the ordinary save snapshots every part whose bytes
/// the migration changed to history before rewriting it.
library;

import 'document.dart';
import 'errors.dart';
import 'format_version.dart';

/// Rewrites a section fragment from major [fromMajor] to `fromMajor + 1`.
///
/// Works on the decoded mapping rather than on text, so one migration serves
/// both serializations: a bundle file and a KDBX `webwork.content` carry the
/// same fragment (§2.4).
abstract class WebworkFormatMigration {
  const WebworkFormatMigration();

  /// The major this migration reads.
  int get fromMajor;

  /// [fragment] rewritten into the next major's shape. May return [fragment]
  /// itself when it needs no change.
  Map<String, Object?> migrateSection(Map<String, Object?> fragment);
}

/// The migrations a store applies on load, keyed by the major they read.
///
/// Format 1.0 is the first major, so [none] — the stores' default — is the
/// shipped registry. A test (or a later build) passes its own.
final class WebworkFormatMigrations {
  final List<WebworkFormatMigration> migrations;

  const WebworkFormatMigrations([this.migrations = const []]);

  /// The empty registry.
  static const none = WebworkFormatMigrations();

  WebworkFormatMigration? _step(int major) {
    for (final migration in migrations) {
      if (migration.fromMajor == major) return migration;
    }
    return null;
  }

  /// The plan for a container stored in [stored], or null when it is already
  /// in the current major and needs nothing.
  ///
  /// A missing step refuses the load with a [WebworkFormatException] naming
  /// both versions and [location]: a reader that cannot migrate a major
  /// cannot claim to understand it. A newer major never reaches here — the
  /// woneqr24 gate ([WebworkFormatVersion.checkReadable]) refuses it first.
  WebworkMigrationPlan? planFor(String stored, {String? location}) {
    final from = WebworkFormatVersion.parse(stored, location: location).major;
    final to = WebworkFormatVersion.current.major;
    if (from >= to) return null;
    final steps = <WebworkFormatMigration>[];
    for (var major = from; major < to; major++) {
      final step = _step(major);
      if (step == null) {
        throw WebworkFormatException(
          'formatVersion $stored is an older major than '
          '${WebworkDocument.currentFormatVersion}, and no migration from '
          'major $major is registered',
          location: location,
        );
      }
      steps.add(step);
    }
    return WebworkMigrationPlan._(stored, steps);
  }
}

/// The chain one container's fragments go through on load.
final class WebworkMigrationPlan {
  /// The `formatVersion` the container declared.
  final String from;
  final List<WebworkFormatMigration> _steps;

  const WebworkMigrationPlan._(this.from, this._steps);

  /// [fragment] carried through every step, oldest first.
  Map<String, Object?> migrate(Map<String, Object?> fragment) {
    var current = fragment;
    for (final step in _steps) {
      current = step.migrateSection(current);
    }
    return current;
  }
}
