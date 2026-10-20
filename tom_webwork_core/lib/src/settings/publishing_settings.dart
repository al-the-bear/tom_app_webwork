/// The D3 §1.2 `publishing` settings group (D29): which hosts a `web_embed`
/// iframe may show.
///
/// A **consumer** of `WebworkKdbxSettingsStore`, not an extension of it (seam
/// S23) — plain Dart with no `kdbx` import, bound in `settings_groups.dart`
/// like every other group.
///
/// Wave 1 carries one key and no settings UI: there is no authoring surface
/// for a `web_embed` and no publish flow, so nobody needs to change the list
/// yet. What wave 1 needs is the **value** — every render sanitizes against
/// it — and an on-disk shape the wave-4 publish UI (wfourprp15) writes into
/// without a format change.
library;

import 'package:tom_basics/utilities.dart';
import 'package:yaml/yaml.dart' as yaml;

import '../model/errors.dart';
import '../model/web_embed.dart';
import '../yaml/section_codec.dart';

class WebworkPublishingSettings {
  static const groupName = 'publishing';

  /// `publishing.embedHosts` — the **whole** iframe host allowlist, not an
  /// addition to a fixed one.
  ///
  /// Replacing rather than extending is the conservative reading of D29 §9.3:
  /// a user who does not trust one of the built-in providers can take it off,
  /// and an empty list admits no iframe at all. Absent, the list is
  /// [webworkDefaultEmbedHosts]. Exact, lower-case host names; a subdomain is
  /// listed or refused, and no wildcard exists.
  final List<String> embedHosts;

  const WebworkPublishingSettings({this.embedHosts = webworkDefaultEmbedHosts});

  static const defaults = WebworkPublishingSettings();

  static const _keyEmbedHosts = 'embedHosts';

  /// A bare DNS host name: labels of letters, digits and inner hyphens, at
  /// least two of them. No scheme, port, path or `*`.
  static final _host = RegExp(
    r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$',
  );

  /// Parses a `webwork.content` fragment. A null or blank fragment is
  /// [defaults].
  factory WebworkPublishingSettings.decode(
    String? fragment, {
    String? location,
  }) {
    if (fragment == null || fragment.trim().isEmpty) return defaults;
    final decoded = webworkToPlain(yaml.loadYaml(fragment));
    if (decoded == null) return defaults;
    if (decoded is! Map) {
      throw WebworkFormatException(
        'the publishing settings fragment must be a mapping, found '
        '${decoded.runtimeType}',
        location: location,
      );
    }
    return WebworkPublishingSettings.fromMap(
      decoded.cast<String, Object?>(),
      location: location,
    );
  }

  /// Refuses an unknown key and a host that is not a bare host name — a
  /// setting that silently admitted `*.example.com` or `https://x/` as
  /// something else would be an allowlist nobody can read.
  factory WebworkPublishingSettings.fromMap(
    Map<String, Object?> raw, {
    String? location,
  }) {
    for (final key in raw.keys) {
      if (key != _keyEmbedHosts) {
        throw WebworkFormatException(
          'unknown publishing setting "$key"',
          location: location,
        );
      }
    }
    final hosts = raw[_keyEmbedHosts];
    if (hosts == null) return defaults;
    if (hosts is! List) {
      throw WebworkFormatException(
        'publishing.embedHosts must be a list of host names, found '
        '${hosts.runtimeType}',
        location: location,
      );
    }
    final out = <String>[];
    for (final host in hosts) {
      final name = host is String ? host.trim().toLowerCase() : null;
      if (name == null || !_host.hasMatch(name)) {
        throw WebworkFormatException(
          'publishing.embedHosts holds "$host", which is not a host name',
          location: location,
        );
      }
      if (!out.contains(name)) out.add(name);
    }
    return WebworkPublishingSettings(embedHosts: List.unmodifiable(out));
  }

  bool get isDefault => _sameHosts(embedHosts, webworkDefaultEmbedHosts);

  /// Only what differs from the defaults; the defaults are the empty map.
  Map<String, Object?> toMap() => {
    if (!isDefault) _keyEmbedHosts: [...embedHosts],
  };

  /// The fragment; an all-defaults value is the empty string, which the store
  /// keeps as *no entry*.
  String encode() {
    final map = toMap();
    return map.isEmpty ? '' : tomEmitCanonicalFragment(map);
  }

  static bool _sameHosts(List<String> a, List<String> b) =>
      a.length == b.length && a.toSet().containsAll(b);

  @override
  bool operator ==(Object other) =>
      other is WebworkPublishingSettings &&
      _sameHosts(other.embedHosts, embedHosts);

  @override
  int get hashCode => Object.hashAllUnordered(embedHosts);

  @override
  String toString() => 'WebworkPublishingSettings(embedHosts: $embedHosts)';
}
