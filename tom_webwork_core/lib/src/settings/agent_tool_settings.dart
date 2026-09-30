/// The D35 §10 `agentTools` settings group — the run budgets of a tool-driven
/// script.
///
/// There is **no** `allowScriptExecution` here, and a fragment that carries one
/// is refused rather than ignored: consent is per invocation (§5.2), and a
/// persistent setting would be exactly the standing grant D35 refuses to
/// create. A settings file that believes it holds the grant must not look like
/// one that might.
library;

import 'package:yaml/yaml.dart' as yaml;

import '../model/errors.dart';
import '../model/preferences.dart';
import '../yaml/section_codec.dart';
import '../yaml/yaml_writer.dart';

class WebworkAgentToolSettings {
  static const groupName = 'agentTools';

  /// §3.5: the most document mutations one tool-driven run may apply.
  final int scriptStepBudget;

  /// §3.5: the longest one tool-driven run may take.
  final Duration scriptTimeBudget;

  const WebworkAgentToolSettings({
    this.scriptStepBudget = defaultStepBudget,
    this.scriptTimeBudget = defaultTimeBudget,
  });

  /// A thousand writes is far past what a document-editing script needs and
  /// far short of what a runaway loop reaches in its first second.
  static const defaultStepBudget = 1000;

  /// Thirty seconds: a tool call is something an agent waits on.
  static const defaultTimeBudget = Duration(seconds: 30);

  static const defaults = WebworkAgentToolSettings();

  static const _keyStep = 'scriptStepBudget';
  static const _keyTime = 'scriptTimeBudgetMs';
  static const _knownKeys = {_keyStep, _keyTime};

  factory WebworkAgentToolSettings.decode(String? fragment, {String? location}) {
    if (fragment == null || fragment.trim().isEmpty) return defaults;
    final decoded = toPlain(yaml.loadYaml(fragment));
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

    return WebworkAgentToolSettings(
      scriptStepBudget: positive(_keyStep, defaultStepBudget),
      scriptTimeBudget: Duration(
        milliseconds: positive(_keyTime, defaultTimeBudget.inMilliseconds),
      ),
    );
  }

  /// Only what differs from the defaults, so an untouched group is empty.
  Map<String, Object?> toMap() => {
        if (scriptStepBudget != defaultStepBudget) _keyStep: scriptStepBudget,
        if (scriptTimeBudget != defaultTimeBudget)
          _keyTime: scriptTimeBudget.inMilliseconds,
      };

  String encode() => emitYamlDocument(toMap());

  WebworkAgentToolSettings copyWith({
    int? scriptStepBudget,
    Duration? scriptTimeBudget,
  }) =>
      WebworkAgentToolSettings(
        scriptStepBudget: scriptStepBudget ?? this.scriptStepBudget,
        scriptTimeBudget: scriptTimeBudget ?? this.scriptTimeBudget,
      );

  @override
  bool operator ==(Object other) =>
      other is WebworkAgentToolSettings &&
      other.scriptStepBudget == scriptStepBudget &&
      other.scriptTimeBudget == scriptTimeBudget;

  @override
  int get hashCode => Object.hash(scriptStepBudget, scriptTimeBudget);
}
