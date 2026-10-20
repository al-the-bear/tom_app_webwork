/// The D3 §1.2 `sync` settings group: what the background loop is allowed to
/// do, how often, and to which documents.
///
/// This is a **consumer** of `WebworkKdbxSettingsStore`, not an extension of
/// it (seam S23). The store is handed a group name and a fragment and knows
/// nothing else; everything that makes `sync` mean something lives here. That
/// is why this file is plain Dart with no `kdbx` import — the settings a
/// plaintext-only workspace uses are the same settings, read from the same
/// fragment, by a build that never links the KDBX seam.
library;

import 'package:tom_basics/utilities.dart';
import 'package:yaml/yaml.dart' as yaml;

import '../model/errors.dart';
import '../storage/backoff_policy.dart';
import '../yaml/section_codec.dart';

/// Which half of the cycle the loop initiates for a document (D3 §1.2,
/// "per-document `direction` (normally two-way)").
///
/// **Read these as what the loop *starts*, not as what the document can
/// receive.** A push under compare-and-swap re-reads and merges the remote
/// when it loses a race — that is D3 §2.3 and it is not optional — so
/// [pushOnly] cannot and does not mean "never take their changes". It means
/// the loop never spends a poll to go looking for them. Spelling that out is
/// the difference between a setting the user can reason about and one that
/// quietly does something else.
enum WebworkSyncDirection {
  /// Pull then push — the default and the normal case.
  twoWay,

  /// Track the remote, never publish. Local edits stay local and the document
  /// stays `dirty`, which is the honest rendering of "you are subscribed to
  /// this document, not collaborating on it".
  pullOnly,

  /// Publish, never poll. Divergence still converges on a contended write,
  /// because the CAS retry has to merge to commit at all.
  pushOnly;

  bool get pulls => this != pushOnly;
  bool get pushes => this != pullOnly;

  static WebworkSyncDirection parse(String name, {String? location}) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    throw WebworkFormatException(
      'unknown sync direction "$name" — expected one of '
      '${values.map((v) => v.name).join(', ')}',
      location: location,
    );
  }
}

/// The `sync` group's decoded payload.
///
/// Every field has a defined meaning when absent, because a settings file is
/// advisory: a workspace with no settings container at all must behave
/// identically to one holding [WebworkSyncSettings.defaults].
class WebworkSyncSettings {
  /// The D3 §1.2 group name. Named here rather than in the store, which is
  /// the whole point of the open registry.
  static const groupName = 'sync';

  /// D3 §1.2: default 300 s.
  static const defaultPollInterval = Duration(seconds: 300);

  /// D3 §1.2: floor 60 s, applied silently.
  static const minPollInterval = Duration(seconds: 60);

  /// Whether the background loop runs at all. A disabled workspace still
  /// saves, opens and merges — it simply never polls, and "Sync now" is the
  /// only thing that starts a cycle.
  final bool enabled;

  /// The cadence **in force**, already clamped to [minPollInterval].
  ///
  /// D3 §1.2 requires the effective value to be readable back so the setting
  /// "never misreports its own effect" — so this getter is the clamped one and
  /// the number the user typed is kept separately in [requestedPollInterval].
  /// A UI that shows only this can never claim a 5-second poll it does not
  /// perform.
  final Duration pollInterval;

  /// The interval as written, before clamping.
  ///
  /// Retained rather than discarded for two reasons: a settings screen can say
  /// *60 s (you asked for 5 s)* instead of silently rewriting the user's
  /// input, and [encode] round-trips the request, so a later build with a
  /// different floor honours what was actually asked for rather than what a
  /// previous build could deliver.
  final Duration requestedPollInterval;

  /// Storage locations (D3 §2.2 locator prefixes) whose documents sync
  /// automatically.
  ///
  /// **Empty means every location**, not none. The alternative — requiring the
  /// list to be enumerated before anything syncs — makes `enabled: true` a
  /// setting that does nothing, which is exactly the sort of quiet no-op the
  /// pollInterval clamp above is written to avoid.
  final Set<String> targets;

  /// Per-document direction overrides, keyed by document locator. Anything
  /// absent is [WebworkSyncDirection.twoWay]. Read through [directionFor].
  final Map<String, WebworkSyncDirection> _directions;

  /// The D28 §7 content-blind relay, named by an `integrations` account id.
  ///
  /// **Wave-3 reservation.** Wave 1 has no relay backend, so this is parsed,
  /// preserved and re-encoded but never acted on. Preserving it matters: a
  /// wave-1 build must not silently strip a wave-3 user's relay account the
  /// first time it writes the settings file back.
  final String? relayAccount;

  /// How long a backend holds off after a rate limit that stated no instant.
  ///
  /// Bound to settings rather than left as constants because the defaults
  /// were measured on one account, and the only other way to correct them for
  /// a different one would be a rebuild. The scheduler delivers it to every
  /// backend it drives ([WebworkStorage.adoptBackoff]).
  final WebworkBackoffPolicy backoff;

  const WebworkSyncSettings._({
    required this.backoff,
    required this.enabled,
    required this.pollInterval,
    required this.requestedPollInterval,
    required this.targets,
    required Map<String, WebworkSyncDirection> directions,
    required this.relayAccount,
  }) : _directions = directions;

  factory WebworkSyncSettings({
    bool enabled = true,
    Duration pollInterval = defaultPollInterval,
    Set<String> targets = const {},
    Map<String, WebworkSyncDirection> directions = const {},
    String? relayAccount,
    WebworkBackoffPolicy backoff = WebworkBackoffPolicy.defaults,
  }) =>
      WebworkSyncSettings._(
        backoff: backoff,
        enabled: enabled,
        pollInterval:
            pollInterval < minPollInterval ? minPollInterval : pollInterval,
        requestedPollInterval: pollInterval,
        targets: Set.unmodifiable(targets),
        directions: Map.unmodifiable(directions),
        relayAccount: relayAccount,
      );

  /// What a workspace with no settings container does.
  static final defaults = WebworkSyncSettings();

  /// Whether [pollInterval] differs from what was asked for.
  bool get pollIntervalWasClamped => requestedPollInterval < pollInterval;

  /// Whether the document at [locator] is in an enabled target location.
  ///
  /// Prefix matching, because a target names a *location* (a repo, a folder)
  /// and a locator names a document inside one; D3 §2.2 gives no other
  /// relationship between the two.
  bool syncsLocator(String locator) =>
      targets.isEmpty || targets.any(locator.startsWith);

  WebworkSyncDirection directionFor(String locator) =>
      _directions[locator] ?? WebworkSyncDirection.twoWay;

  /// This settings object with [locator]'s direction replaced. A [direction]
  /// of [WebworkSyncDirection.twoWay] removes the override, so the default has
  /// one stored representation rather than two.
  WebworkSyncSettings withDirection(
    String locator,
    WebworkSyncDirection direction,
  ) {
    final next = Map<String, WebworkSyncDirection>.from(_directions);
    if (direction == WebworkSyncDirection.twoWay) {
      next.remove(locator);
    } else {
      next[locator] = direction;
    }
    return copyWith(directions: next);
  }

  WebworkSyncSettings copyWith({
    bool? enabled,
    Duration? pollInterval,
    Set<String>? targets,
    Map<String, WebworkSyncDirection>? directions,
    String? relayAccount,
    bool clearRelayAccount = false,
    WebworkBackoffPolicy? backoff,
  }) =>
      WebworkSyncSettings(
        backoff: backoff ?? this.backoff,
        enabled: enabled ?? this.enabled,
        // The *request* is what carries forward — copying the clamped value
        // would let a floor change silently become permanent.
        pollInterval: pollInterval ?? requestedPollInterval,
        targets: targets ?? this.targets,
        directions: directions ?? _directions,
        relayAccount:
            clearRelayAccount ? null : (relayAccount ?? this.relayAccount),
      );

  // ── Codec ───────────────────────────────────────────────────────────────

  static const _keyEnabled = 'enabled';
  static const _keyPollInterval = 'pollInterval';
  static const _keyTargets = 'targets';
  static const _keyDirection = 'direction';
  static const _keyRelayAccount = 'relayAccount';
  static const _keyBackoff = 'backoff';
  static const _keyThrottleFallback = 'throttleFallback';
  static const _keyBlockFallback = 'blockFallback';
  static const _keyJitterPercent = 'jitterPercent';
  static const _backoffKeys = {
    _keyThrottleFallback,
    _keyBlockFallback,
    _keyJitterPercent,
  };

  static const _knownKeys = {
    _keyEnabled,
    _keyPollInterval,
    _keyTargets,
    _keyDirection,
    _keyRelayAccount,
    _keyBackoff,
  };

  /// Parses a `webwork.content` fragment. A null or blank fragment is
  /// [defaults] — "the group states nothing" and "the group states the
  /// defaults" are the same situation and must not diverge.
  factory WebworkSyncSettings.decode(String? fragment, {String? location}) {
    if (fragment == null || fragment.trim().isEmpty) return defaults;
    final decoded = webworkToPlain(yaml.loadYaml(fragment));
    if (decoded == null) return defaults;
    if (decoded is! Map) {
      throw WebworkFormatException(
        'the sync settings fragment must be a mapping, found '
        '${decoded.runtimeType}',
        location: location,
      );
    }
    return WebworkSyncSettings.fromMap(
      decoded.cast<String, Object?>(),
      location: location,
    );
  }

  factory WebworkSyncSettings.fromMap(
    Map<String, Object?> raw, {
    String? location,
  }) {
    for (final key in raw.keys) {
      if (_knownKeys.contains(key)) continue;
      throw WebworkFormatException(
        'unknown sync setting "$key"',
        location: location,
      );
    }

    bool enabled = defaults.enabled;
    if (raw.containsKey(_keyEnabled)) {
      final value = raw[_keyEnabled];
      if (value is! bool) {
        throw WebworkFormatException(
          'sync setting "$_keyEnabled" must be a boolean, found '
          '${value.runtimeType}',
          location: location,
        );
      }
      enabled = value;
    }

    var poll = defaultPollInterval;
    if (raw.containsKey(_keyPollInterval)) {
      final value = raw[_keyPollInterval];
      if (value is! int || value <= 0) {
        throw WebworkFormatException(
          'sync setting "$_keyPollInterval" must be a positive whole number '
          'of seconds, found $value',
          location: location,
        );
      }
      poll = Duration(seconds: value);
    }

    final targets = <String>{};
    if (raw.containsKey(_keyTargets)) {
      final value = raw[_keyTargets];
      if (value is! List) {
        throw WebworkFormatException(
          'sync setting "$_keyTargets" must be a list of storage-location '
          'locators, found ${value.runtimeType}',
          location: location,
        );
      }
      for (final item in value) {
        if (item is! String || item.trim().isEmpty) {
          throw WebworkFormatException(
            'sync setting "$_keyTargets" must hold non-empty locator strings, '
            'found $item',
            location: location,
          );
        }
        targets.add(item);
      }
    }

    final directions = <String, WebworkSyncDirection>{};
    if (raw.containsKey(_keyDirection)) {
      final value = raw[_keyDirection];
      if (value is! Map) {
        throw WebworkFormatException(
          'sync setting "$_keyDirection" must be a mapping of document '
          'locator to direction, found ${value.runtimeType}',
          location: location,
        );
      }
      for (final entry in value.entries) {
        final name = entry.value;
        if (name is! String) {
          throw WebworkFormatException(
            'sync direction for "${entry.key}" must be a string, found '
            '${name.runtimeType}',
            location: location,
          );
        }
        directions[entry.key.toString()] =
            WebworkSyncDirection.parse(name, location: location);
      }
    }

    String? relay;
    if (raw.containsKey(_keyRelayAccount)) {
      final value = raw[_keyRelayAccount];
      if (value is! String || value.trim().isEmpty) {
        throw WebworkFormatException(
          'sync setting "$_keyRelayAccount" must be a non-empty '
          '`integrations` account id, found $value',
          location: location,
        );
      }
      relay = value;
    }

    var backoff = WebworkBackoffPolicy.defaults;
    if (raw.containsKey(_keyBackoff)) {
      backoff = _decodeBackoff(raw[_keyBackoff], location: location);
    }

    return WebworkSyncSettings(
      enabled: enabled,
      pollInterval: poll,
      targets: targets,
      directions: directions,
      relayAccount: relay,
      backoff: backoff,
    );
  }

  static WebworkBackoffPolicy _decodeBackoff(
    Object? value, {
    String? location,
  }) {
    if (value is! Map) {
      throw WebworkFormatException(
        'sync setting "$_keyBackoff" must be a mapping, found '
        '${value.runtimeType}',
        location: location,
      );
    }
    for (final key in value.keys) {
      if (_backoffKeys.contains(key)) continue;
      throw WebworkFormatException(
        'unknown sync setting "$_keyBackoff.$key"',
        location: location,
      );
    }
    int whole(String key, int fallback) {
      if (!value.containsKey(key)) return fallback;
      final v = value[key];
      if (v is! int) {
        throw WebworkFormatException(
          'sync setting "$_keyBackoff.$key" must be a whole number, found $v',
          location: location,
        );
      }
      return v;
    }

    final policy = WebworkBackoffPolicy(
      throttleFallback: Duration(
          seconds: whole(_keyThrottleFallback,
              WebworkBackoffPolicy.defaultThrottleFallback.inSeconds)),
      blockFallback: Duration(
          seconds: whole(_keyBlockFallback,
              WebworkBackoffPolicy.defaultBlockFallback.inSeconds)),
      jitterPercent:
          whole(_keyJitterPercent, WebworkBackoffPolicy.defaultJitterPercent),
    );
    final problem = policy.problem;
    if (problem != null) {
      throw WebworkFormatException(
        'sync setting "$_keyBackoff": $problem',
        location: location,
      );
    }
    return policy;
  }

  /// The plain map form. Only non-default values are emitted, so a settings
  /// file records what the user chose rather than a snapshot of this build's
  /// defaults — which is what lets a default change actually reach an existing
  /// installation.
  Map<String, Object?> toMap() => {
        if (enabled != defaults.enabled) _keyEnabled: enabled,
        if (requestedPollInterval != defaultPollInterval)
          _keyPollInterval: requestedPollInterval.inSeconds,
        if (targets.isNotEmpty) _keyTargets: targets.toList()..sort(),
        if (_directions.isNotEmpty)
          _keyDirection: {
            for (final key in _directions.keys.toList()..sort())
              key: _directions[key]!.name,
          },
        if (relayAccount != null) _keyRelayAccount: relayAccount,
        if (!backoff.isDefault)
          _keyBackoff: {
            if (backoff.throttleFallback !=
                WebworkBackoffPolicy.defaultThrottleFallback)
              _keyThrottleFallback: backoff.throttleFallback.inSeconds,
            if (backoff.blockFallback !=
                WebworkBackoffPolicy.defaultBlockFallback)
              _keyBlockFallback: backoff.blockFallback.inSeconds,
            if (backoff.jitterPercent !=
                WebworkBackoffPolicy.defaultJitterPercent)
              _keyJitterPercent: backoff.jitterPercent,
          },
      };

  /// The canonical fragment (§3.4, sorted keys) — byte-identical wherever it
  /// is stored. All-defaults encodes to the empty string, which the store
  /// writes as "no entry".
  String encode() {
    final map = toMap();
    return map.isEmpty ? '' : tomEmitCanonicalFragment(map);
  }

  @override
  String toString() => 'WebworkSyncSettings(enabled: $enabled, '
      'pollInterval: ${pollInterval.inSeconds}s'
      '${pollIntervalWasClamped ? ' (asked ${requestedPollInterval.inSeconds}s)' : ''}'
      '${targets.isEmpty ? '' : ', targets: ${targets.length}'}'
      '${_directions.isEmpty ? '' : ', directions: ${_directions.length}'}'
      '${relayAccount == null ? '' : ', relay: $relayAccount'}'
      '${backoff.isDefault ? '' : ', $backoff'})';
}
