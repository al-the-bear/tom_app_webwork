/// The D35 §10 `agentTools` settings group — the master switch for the agent
/// surface, the scope an invocation is minted with, the run budgets of a
/// tool-driven script, and how long the §6 audit trail keeps an entry.
///
/// There is **no** `allowScriptExecution` here, and a fragment that carries one
/// is refused rather than ignored: consent is per invocation (§5.2), and a
/// persistent setting would be exactly the standing grant D35 refuses to
/// create. A settings file that believes it holds the grant must not look like
/// one that might.
library;

import 'package:tom_basics/utilities.dart';
import 'package:meta/meta.dart';
import 'package:yaml/yaml.dart' as yaml;

import '../model/errors.dart';
import '../model/password_exclusion.dart';
import '../model/preferences.dart';
import '../model/section.dart';
import '../yaml/section_codec.dart';

/// `agentTools.defaultScope` (D35 §10): what an invocation may do when the
/// user mints one without saying otherwise — the D31 §2.1 scope's
/// `allowedTypes` and `allowWrite`. (`allowedIds` names sections of one
/// document, so it belongs to an invocation, never to a device setting.)
///
/// Both fields are read by a gate: `allowWrite` by D31 gate 2, `allowedTypes`
/// by gate 3. `password` is **not expressible**: the decoder refuses it,
/// because gate 1 excludes a password section before any scope is consulted
/// and a setting that seemed to grant one would be a promise the product does
/// not keep.
class WebworkAgentDefaultScope {
  /// Whether a minted invocation may write. False mints a read-only one, which
  /// every write tool refuses with `E_READ_ONLY` (D31 §2 gate 2).
  final bool allowWrite;

  /// The section types a minted invocation may touch; null is every type
  /// (opaque sections included). A narrowed set names format types, and gate
  /// 3 refuses every other with `E_OUT_OF_SCOPE`.
  final Set<WebworkSectionType>? allowedTypes;

  const WebworkAgentDefaultScope({this.allowWrite = true, this.allowedTypes});

  static const defaults = WebworkAgentDefaultScope();

  /// The types a user may name in the setting: the format's types, less any
  /// whose content is withheld.
  static List<WebworkSectionType> get nameableTypes => [
        for (final type in WebworkSectionType.authorable)
          if (!webworkTypeWithholdsContent(type)) type,
      ];

  static const _keyAllowWrite = 'allowWrite';
  static const _keyAllowedTypes = 'allowedTypes';

  factory WebworkAgentDefaultScope.fromMap(
    Map<String, Object?> raw, {
    String? location,
  }) {
    for (final key in raw.keys) {
      if (key == WebworkPreferences.excludedKey) {
        throw WebworkFormatException(
          'agentTools.defaultScope carries "$key", which is not a scope: '
          'script execution is granted per invocation (D35 §5.2, §10)',
          location: location,
        );
      }
      if (key != _keyAllowWrite && key != _keyAllowedTypes) {
        throw WebworkFormatException(
          'unknown agentTools.defaultScope key "$key"',
          location: location,
        );
      }
    }
    final allowWrite = raw[_keyAllowWrite] ?? true;
    if (allowWrite is! bool) {
      throw WebworkFormatException(
        'agentTools.defaultScope.allowWrite must be true or false, found '
        '$allowWrite',
        location: location,
      );
    }
    final rawTypes = raw[_keyAllowedTypes];
    Set<WebworkSectionType>? allowedTypes;
    if (rawTypes != null) {
      if (rawTypes is! List) {
        throw WebworkFormatException(
          'agentTools.defaultScope.allowedTypes must be a list of section '
          'types, found ${rawTypes.runtimeType}',
          location: location,
        );
      }
      allowedTypes = {};
      for (final name in rawTypes) {
        final type = name is String ? WebworkSectionType.tryParse(name) : null;
        if (type == null || webworkTypeWithholdsContent(type)) {
          throw WebworkFormatException(
            'agentTools.defaultScope.allowedTypes holds "$name", which is not '
            'a section type a scope can name',
            location: location,
          );
        }
        allowedTypes.add(type);
      }
    }
    return WebworkAgentDefaultScope(
      allowWrite: allowWrite,
      allowedTypes: allowedTypes,
    );
  }

  /// Only what narrows the default; the types in the format's order, so the
  /// stored list does not depend on the order a user ticked them.
  Map<String, Object?> toMap() => {
        if (!allowWrite) _keyAllowWrite: allowWrite,
        if (allowedTypes != null)
          _keyAllowedTypes: [
            for (final type in WebworkSectionType.values)
              if (allowedTypes!.contains(type)) type.name,
          ],
      };

  @override
  bool operator ==(Object other) =>
      other is WebworkAgentDefaultScope &&
      other.allowWrite == allowWrite &&
      (other.allowedTypes == null) == (allowedTypes == null) &&
      (allowedTypes == null ||
          (other.allowedTypes!.length == allowedTypes!.length &&
              other.allowedTypes!.containsAll(allowedTypes!)));

  @override
  int get hashCode => Object.hash(
        allowWrite,
        allowedTypes == null
            ? null
            : Object.hashAllUnordered(allowedTypes!),
      );
}

class WebworkAgentToolSettings {
  static const groupName = 'agentTools';

  /// D35 §10 `agentTools.enabled` — the master switch for the agent surface.
  ///
  /// **Default true**, the decision D13 §9 made for `ai.enabled` and for the
  /// same reason: wave 1 configures no provider — both transports are
  /// discovered — so "off until a provider is configured" would mean off for
  /// ever. Nothing is sent without the explicit agent action, and every write
  /// the agent makes is previewed before it is kept.
  ///
  /// Off, it is a conjunct of the effective state (D13 §4 rule 2 extended by
  /// conjunction): the agent action is absent and no transport declares a
  /// tool.
  final bool enabled;

  /// D35 §10 `agentTools.defaultScope`.
  final WebworkAgentDefaultScope defaultScope;

  /// §3.5: the most document mutations one tool-driven run may apply.
  final int scriptStepBudget;

  /// §3.5: the longest one tool-driven run may take.
  final Duration scriptTimeBudget;

  /// §6.1: how long the audit trail keeps an entry. Entries older than this
  /// are deleted, whole days at a time.
  final Duration auditRetention;

  const WebworkAgentToolSettings({
    this.enabled = true,
    this.defaultScope = WebworkAgentDefaultScope.defaults,
    this.scriptStepBudget = defaultStepBudget,
    this.scriptTimeBudget = _defaultTimeBudget,
    this.auditRetention = defaultAuditRetention,
  });

  /// A thousand writes is far past what a document-editing script needs and
  /// far short of what a runaway loop reaches in its first second.
  @visibleForTesting
  static const defaultStepBudget = 1000;

  /// Thirty seconds: a tool call is something an agent waits on.
  static const _defaultTimeBudget = Duration(seconds: 30);

  /// Ninety days: long enough to look back over a quarter's agent activity,
  /// short enough that the trail stays a record rather than an archive.
  @visibleForTesting
  static const defaultAuditRetention = Duration(days: 90);

  static const defaults = WebworkAgentToolSettings();

  static const _keyEnabled = 'enabled';
  static const _keyScope = 'defaultScope';
  static const _keyStep = 'scriptStepBudget';
  static const _keyTime = 'scriptTimeBudgetMs';
  static const _keyRetention = 'auditRetentionDays';
  static const _knownKeys = {
    _keyEnabled,
    _keyScope,
    _keyStep,
    _keyTime,
    _keyRetention,
  };

  factory WebworkAgentToolSettings.decode(String? fragment, {String? location}) {
    if (fragment == null || fragment.trim().isEmpty) return defaults;
    final decoded = webworkToPlain(yaml.loadYaml(fragment));
    if (decoded == null) return defaults;
    if (decoded is! Map) {
      throw WebworkFormatException(
        'the agentTools settings fragment must be a mapping, found '
        '${decoded.runtimeType}',
        location: location,
      );
    }
    return WebworkAgentToolSettings.fromMap(
      decoded.cast<String, Object?>(),
      location: location,
    );
  }

  factory WebworkAgentToolSettings.fromMap(
    Map<String, Object?> raw, {
    String? location,
  }) {
    for (final key in raw.keys) {
      if (key == WebworkPreferences.excludedKey) {
        throw WebworkFormatException(
          'the agentTools group carries "$key", which is not a setting: '
          'script execution is granted per invocation (D35 §5.2, §10)',
          location: location,
        );
      }
      if (!_knownKeys.contains(key)) {
        throw WebworkFormatException(
          'unknown agentTools setting "$key"',
          location: location,
        );
      }
    }
    int positive(String key, int fallback) {
      if (!raw.containsKey(key)) return fallback;
      final value = raw[key];
      if (value is! int || value < 1) {
        throw WebworkFormatException(
          'agentTools setting "$key" must be a positive integer, found $value',
          location: location,
        );
      }
      return value;
    }

    final enabled = raw[_keyEnabled] ?? true;
    if (enabled is! bool) {
      throw WebworkFormatException(
        'agentTools setting "$_keyEnabled" must be true or false, found '
        '$enabled',
        location: location,
      );
    }
    final scope = raw[_keyScope];
    if (scope != null && scope is! Map) {
      throw WebworkFormatException(
        'agentTools setting "$_keyScope" must be a mapping, found '
        '${scope.runtimeType}',
        location: location,
      );
    }

    return WebworkAgentToolSettings(
      enabled: enabled,
      defaultScope: scope == null
          ? WebworkAgentDefaultScope.defaults
          : WebworkAgentDefaultScope.fromMap(
              (scope as Map).cast<String, Object?>(),
              location: location,
            ),
      scriptStepBudget: positive(_keyStep, defaultStepBudget),
      scriptTimeBudget: Duration(
        milliseconds: positive(_keyTime, _defaultTimeBudget.inMilliseconds),
      ),
      auditRetention: Duration(
        days: positive(_keyRetention, defaultAuditRetention.inDays),
      ),
    );
  }

  /// Only what differs from the defaults, so an untouched group is empty.
  Map<String, Object?> toMap() => {
        if (!enabled) _keyEnabled: enabled,
        if (defaultScope != WebworkAgentDefaultScope.defaults)
          _keyScope: defaultScope.toMap(),
        if (scriptStepBudget != defaultStepBudget) _keyStep: scriptStepBudget,
        if (scriptTimeBudget != _defaultTimeBudget)
          _keyTime: scriptTimeBudget.inMilliseconds,
        if (auditRetention != defaultAuditRetention)
          _keyRetention: auditRetention.inDays,
      };

  String encode() => tomEmitYamlDocument(toMap());

  WebworkAgentToolSettings copyWith({
    bool? enabled,
    WebworkAgentDefaultScope? defaultScope,
    int? scriptStepBudget,
    Duration? scriptTimeBudget,
    Duration? auditRetention,
  }) =>
      WebworkAgentToolSettings(
        enabled: enabled ?? this.enabled,
        defaultScope: defaultScope ?? this.defaultScope,
        scriptStepBudget: scriptStepBudget ?? this.scriptStepBudget,
        scriptTimeBudget: scriptTimeBudget ?? this.scriptTimeBudget,
        auditRetention: auditRetention ?? this.auditRetention,
      );

  @override
  bool operator ==(Object other) =>
      other is WebworkAgentToolSettings &&
      other.enabled == enabled &&
      other.defaultScope == defaultScope &&
      other.scriptStepBudget == scriptStepBudget &&
      other.scriptTimeBudget == scriptTimeBudget &&
      other.auditRetention == auditRetention;

  @override
  int get hashCode => Object.hash(
        enabled,
        defaultScope,
        scriptStepBudget,
        scriptTimeBudget,
        auditRetention,
      );
}
