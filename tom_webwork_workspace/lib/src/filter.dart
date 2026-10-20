/// D36 §4: what the Workspace tree shows — ordered rules, the last match
/// deciding, and named presets.
library;

import 'package:tom_basics/utilities.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:tom_webwork_ui/tom_webwork_ui.dart';


/// What the filter knows about one entry when it decides.
class WebworkFilterSubject {
  /// The path relative to the root, `/`-separated.
  final String path;

  /// The entry's own name.
  final String name;

  final bool isDirectory;

  /// Whether a `.gitignore` in the root or below ignores it.
  final bool gitignored;

  const WebworkFilterSubject({
    required this.path,
    required this.name,
    required this.isDirectory,
    this.gitignored = false,
  });

  /// The final extension, lower case, without the dot: `md` for `a.md`, `env`
  /// for `.env` and for `x.env`, empty when there is none.
  String get extension {
    final lower = name.toLowerCase();
    final dot = lower.lastIndexOf('.');
    if (dot == -1) return '';
    return lower.substring(dot + 1);
  }
}

/// One D36 §4.1 rule. A rule that **matches** an entry says show or hide;
/// the last matching rule decides, and an entry no rule matches is shown.
sealed class WebworkFilterRule {
  const WebworkFilterRule();

  /// Whether this rule speaks to [subject].
  bool matches(WebworkFilterSubject subject);

  /// Whether, when it speaks, it shows.
  bool get shows;

  /// The rule as one line — what the hidden list says hid an entry.
  String describe();

  /// The persisted form (D36 §4.5).
  Map<String, Object?> encode();

  /// Reads a persisted rule, or null for one this build does not know.
  static WebworkFilterRule? decode(Object? value) {
    if (value is! Map) return null;
    bool flag(Object? v) => v == true || v == 'show';
    switch (value['rule']) {
      case 'glob':
        final glob = value['glob'];
        if (glob is! String || glob.isEmpty) return null;
        return WebworkGlobRule(glob, include: flag(value['include']));
      case 'extensions':
        final list = value['extensions'];
        if (list is! List) return null;
        return WebworkExtensionRule(
          [for (final e in list) if (e is String && e.isNotEmpty) e],
          include: flag(value['include']),
        );
      case 'hidden':
        return WebworkHiddenRule(show: flag(value['show']));
      case 'gitignored':
        return WebworkGitignoredRule(show: flag(value['show']));
      case 'todoSiblings':
        return WebworkTodoSiblingsRule(show: flag(value['show']));
    }
    return null;
  }
}

/// `include: <glob>` / `exclude: <glob>` over the path relative to the root.
class WebworkGlobRule extends WebworkFilterRule {
  final TomGlob glob;
  final bool include;

  WebworkGlobRule(String pattern, {required this.include})
      : glob = TomGlob(pattern);

  @override
  bool matches(WebworkFilterSubject subject) => glob.matches(subject.path);

  @override
  bool get shows => include;

  @override
  String describe() => '${include ? 'include' : 'exclude'}: ${glob.pattern}';

  @override
  Map<String, Object?> encode() =>
      {'rule': 'glob', 'glob': glob.pattern, 'include': include};
}

/// `extensions: [...]`, include or exclude; folders never match.
class WebworkExtensionRule extends WebworkFilterRule {
  final List<String> extensions;
  final bool include;

  WebworkExtensionRule(Iterable<String> extensions, {required this.include})
      : extensions = [
          for (final e in extensions) e.toLowerCase().replaceFirst('.', ''),
        ];

  @override
  bool matches(WebworkFilterSubject subject) =>
      !subject.isDirectory && extensions.contains(subject.extension);

  @override
  bool get shows => include;

  @override
  String describe() =>
      '${include ? 'include' : 'exclude'} extensions: ${extensions.join(', ')}';

  @override
  Map<String, Object?> encode() =>
      {'rule': 'extensions', 'extensions': extensions, 'include': include};
}

/// `hidden: show | hide` — entries whose name starts with `.`.
class WebworkHiddenRule extends WebworkFilterRule {
  final bool show;

  const WebworkHiddenRule({required this.show});

  @override
  bool matches(WebworkFilterSubject subject) => subject.name.startsWith('.');

  @override
  bool get shows => show;

  @override
  String describe() => 'hidden entries: ${show ? 'show' : 'hide'}';

  @override
  Map<String, Object?> encode() => {'rule': 'hidden', 'show': show};
}

/// `gitignored: show | hide`.
class WebworkGitignoredRule extends WebworkFilterRule {
  final bool show;

  const WebworkGitignoredRule({required this.show});

  @override
  bool matches(WebworkFilterSubject subject) => subject.gitignored;

  @override
  bool get shows => show;

  @override
  String describe() => 'gitignored entries: ${show ? 'show' : 'hide'}';

  @override
  Map<String, Object?> encode() => {'rule': 'gitignored', 'show': show};
}

/// `todoSiblings: show | hide` — the `-archived` and `-deleted` siblings of
/// todo files (D36 §5.1).
class WebworkTodoSiblingsRule extends WebworkFilterRule {
  final bool show;

  const WebworkTodoSiblingsRule({required this.show});

  @override
  bool matches(WebworkFilterSubject subject) {
    if (subject.isDirectory) return false;
    final todo = WebworkTodoFileName.parse(subject.name);
    return todo != null && todo.sibling != WebworkTodoFileSibling.live;
  }

  @override
  bool get shows => show;

  @override
  String describe() =>
      'archived and deleted todo files: ${show ? 'show' : 'hide'}';

  @override
  Map<String, Object?> encode() => {'rule': 'todoSiblings', 'show': show};
}

/// A filter's verdict on one entry.
class WebworkFilterVerdict {
  final bool shown;

  /// The rule that decided, or null when none matched (shown by default).
  final WebworkFilterRule? rule;

  const WebworkFilterVerdict(this.shown, this.rule);
}

/// An ordered list of rules (D36 §4.1).
class WebworkFilter {
  final List<WebworkFilterRule> rules;

  const WebworkFilter(this.rules);

  /// The last matching rule decides; no match shows.
  WebworkFilterVerdict evaluate(WebworkFilterSubject subject) {
    for (final rule in rules.reversed) {
      if (rule.matches(subject)) return WebworkFilterVerdict(rule.shows, rule);
    }
    return const WebworkFilterVerdict(true, null);
  }

  /// Whether a rule hides [subject] **with everything below it** — a hidden or
  /// gitignored folder is not descended into, the way git does not descend
  /// into an ignored folder; any other hiding of a folder still lets what is
  /// inside it show (D36 §4.1).
  bool hidesSubtree(WebworkFilterSubject subject, WebworkFilterVerdict verdict) {
    if (!subject.isDirectory || verdict.shown) return false;
    final rule = verdict.rule;
    return rule is WebworkHiddenRule || rule is WebworkGitignoredRule;
  }

  List<Map<String, Object?>> encode() => [for (final r in rules) r.encode()];

  static WebworkFilter decode(Object? value) => WebworkFilter([
        if (value is List)
          for (final r in value)
            ?WebworkFilterRule.decode(r),
      ]);
}

/// A named filter (D36 §4.3).
class WebworkFilterPreset {
  final String name;
  final WebworkFilter filter;

  /// Whether it is one of the three that cannot be deleted.
  final bool builtIn;

  const WebworkFilterPreset(this.name, this.filter, {this.builtIn = false});

  Map<String, Object?> encode() => {'name': name, 'rules': filter.encode()};

  static WebworkFilterPreset? decode(Object? value) {
    if (value is! Map) return null;
    final name = value['name'];
    if (name is! String || name.isEmpty) return null;
    return WebworkFilterPreset(name, WebworkFilter.decode(value['rules']));
  }
}

/// The D36 §4.3 built-in presets, in the order the dropdown lists them.
abstract final class WebworkBuiltInPresets {
  static const allFilesName = 'All files';
  @visibleForTesting
  static const textFilesName = 'Text files';
  @visibleForTesting
  static const questFolderName = 'Tom quest folder';

  static const _allFilesRules = <WebworkFilterRule>[
    WebworkHiddenRule(show: false),
    WebworkGitignoredRule(show: false),
    WebworkTodoSiblingsRule(show: true),
  ];

  /// The extensions **Text files** shows.
  static const _textExtensions = [
    'md', 'txt', 'yaml', 'yml', 'json', 'env', 'dart', 'ts', 'js', 'sh', //
    'py', 'toml', 'ini', 'csv',
  ];

  static final allFiles = WebworkFilterPreset(
    allFilesName,
    const WebworkFilter(_allFilesRules),
    builtIn: true,
  );

  /// **All files**'s three rules come **last**: with the last match
  /// deciding, a hiding rule placed before `exclude: **` would be overridden
  /// by it, and the browser would descend into `.git`.
  @visibleForTesting
  static final textFiles = WebworkFilterPreset(
    textFilesName,
    WebworkFilter([
      WebworkGlobRule('**', include: false),
      WebworkExtensionRule(_textExtensions, include: true),
      ..._allFilesRules,
    ]),
    builtIn: true,
  );

  /// D36 §4.4 — patterns only: no folder of the workspace is named, so the
  /// preset applies to whatever root is open. The hiding rules close the list
  /// (wonetesta10 amendment of §4.4): the last match decides, so a later
  /// `include: **/*.yaml` would otherwise show the archived todo siblings
  /// again, and `exclude: **` would undo the hidden-folder rule.
  @visibleForTesting
  static final questFolder = WebworkFilterPreset(
    questFolderName,
    WebworkFilter([
      WebworkGlobRule('**', include: false),
      for (final glob in const [
        '**/overview.*.md',
        '**/quest-notes.*.md',
        '**/progress.*.md',
        '**/deferred.*.md',
        '**/open_topics.*.md',
        '**/references.*.md',
        '**/decisions.*.md',
        '**/questions.*.md',
        '**/quest_refresh.*.md',
        '**/quest_documentation_update.*.md',
        '**/*.md',
        '**/*.todo.yaml',
        '**/live-trail*.md',
        '**/*.yaml',
        '**/*.yml',
        '**/*.env',
      ])
        WebworkGlobRule(glob, include: true),
      WebworkGlobRule('**/history/**', include: false),
      const WebworkTodoSiblingsRule(show: false),
      const WebworkHiddenRule(show: false),
      const WebworkGitignoredRule(show: false),
    ]),
    builtIn: true,
  );

  static List<WebworkFilterPreset> get all => [allFiles, textFiles, questFolder];
}
