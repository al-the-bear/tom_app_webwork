/// D36 §11.2–§11.4: which file each quest-view sub-tab shows.
///
/// The catalogue is the VS Code extension's @WS Logs panel's — the same
/// sub-tabs in the same order, with the same end each file's newest content is
/// at — plus Todos. Every name is relative to the quest folder the user
/// opened; the one path that reaches outside it is the trail bucket (§11.4),
/// `../../trail/anthropic/<q>/`, a pattern rather than a named folder.
///
/// Pure, so the mapping is pinned down by tests without a file system.
library;

import 'package:path/path.dart' as p;
import 'package:tom_forge_core/io.dart';


/// How a sub-tab presents its file.
enum WebworkQuestLogPresentation {
  /// Through the Markdown renderer.
  rendered,

  /// As highlighted Markdown source.
  source,

  /// The §7 todo aggregate, not a file.
  todos,
}

/// One quest-view sub-tab.
enum WebworkQuestLogTab {
  mdTrail('MD Trail', WebworkQuestLogPresentation.rendered, newestAtEnd: true),
  trail('Trail', WebworkQuestLogPresentation.source, newestAtEnd: true),
  prompts('Prompts', WebworkQuestLogPresentation.source),
  answers('Answers', WebworkQuestLogPresentation.source),
  progress('Progress', WebworkQuestLogPresentation.source),
  overview('Overview', WebworkQuestLogPresentation.source),
  notes('Notes', WebworkQuestLogPresentation.source),
  refresh('Refresh', WebworkQuestLogPresentation.source),
  docUpdate('DocUpdate', WebworkQuestLogPresentation.source),
  deferred('Deferred', WebworkQuestLogPresentation.source, newestAtEnd: true),
  questions('Questions', WebworkQuestLogPresentation.source,
      newestAtEnd: true),
  decisions('Decisions', WebworkQuestLogPresentation.source,
      newestAtEnd: true),
  currentPrompt('Current Prompt', WebworkQuestLogPresentation.source),
  todos('Todos', WebworkQuestLogPresentation.todos);

  /// The label in the sub-tab strip.
  final String label;

  final WebworkQuestLogPresentation presentation;

  /// Whether the file grows at its end — the trail and the three journals —
  /// rather than being rewritten or prepended to. A sub-tab reads its slice
  /// from that end and opens scrolled to it.
  final bool newestAtEnd;

  const WebworkQuestLogTab(
    this.label,
    this.presentation, {
    this.newestAtEnd = false,
  });

  /// Whether the session selector applies (§11.3).
  bool get isSessionScoped =>
      this == mdTrail || this == trail || this == prompts || this == answers;
}

/// How much of a file a sub-tab reads (§11.2).
const int webworkQuestLogMaxBytes = 256 * 1024;

/// The session the extension's single-file shape is offered as (§11.3).
const String webworkQuestExtensionSession = '(extension)';

/// The sessions every quest view offers, whether or not they have files yet.
const List<String> webworkQuestBuiltInSessions = ['chat', 'default'];

/// Which running prompt a Current Prompt file belongs to — the extension's
/// `PromptSource`.
enum WebworkCurrentPromptSource { chat, queue }

/// Which of a prompt's three texts.
enum WebworkCurrentPromptPart { literal, user, system }

/// One Current Prompt choice: a source crossed with a part.
class WebworkCurrentPromptVariant {
  final WebworkCurrentPromptSource source;
  final WebworkCurrentPromptPart part;

  const WebworkCurrentPromptVariant(this.source, this.part);

  /// "Chat Literal Prompt", as the extension labels it.
  String get label {
    String cap(String s) => '${s[0].toUpperCase()}${s.substring(1)}';
    return '${cap(source.name)} ${cap(part.name)} Prompt';
  }

  /// The file in the trail bucket.
  String get fileName => 'current_prompt.${source.name}.${part.name}.md';

  @override
  bool operator ==(Object other) =>
      other is WebworkCurrentPromptVariant &&
      other.source == source &&
      other.part == part;

  @override
  int get hashCode => Object.hash(source, part);
}

/// The six choices, in the extension's order.
final List<WebworkCurrentPromptVariant> webworkCurrentPromptVariants = [
  for (final source in WebworkCurrentPromptSource.values)
    for (final part in WebworkCurrentPromptPart.values)
      WebworkCurrentPromptVariant(source, part),
];

/// Where a sub-tab's file is: a folder (absolute) and a name in it.
class WebworkQuestLogFile {
  final String directory;
  final String name;

  const WebworkQuestLogFile(this.directory, this.name);

  /// The file's absolute path.
  String get path => p.join(directory, name);

  @override
  bool operator ==(Object other) =>
      other is WebworkQuestLogFile &&
      other.directory == directory &&
      other.name == name;

  @override
  int get hashCode => Object.hash(directory, name);

  @override
  String toString() => path;
}

/// The quest's trail bucket (§11.4): `../../trail/anthropic/<q>/` from the
/// quest folder [quest] (absolute).
String webworkQuestTrailBucket(String quest) =>
    p.normalize(p.join(quest, '..', '..', 'trail', 'anthropic', p.basename(quest)));

/// The file [tab] shows for the quest folder [quest] (absolute), in [session]
/// for a session-scoped sub-tab and [variant] for Current Prompt; null for
/// Todos, which shows no one file.
WebworkQuestLogFile? webworkQuestLogFile(
  String quest,
  WebworkQuestLogTab tab, {
  String session = 'default',
  WebworkCurrentPromptVariant variant = const WebworkCurrentPromptVariant(
    WebworkCurrentPromptSource.chat,
    WebworkCurrentPromptPart.literal,
  ),
}) {
  final q = p.basename(quest);
  final history = p.join(quest, 'history');
  final extension = session == webworkQuestExtensionSession;
  // The extension's summary pair is its Anthropic subsystem's.
  final historySession = extension ? 'anthropic' : session;
  return switch (tab) {
    WebworkQuestLogTab.mdTrail || WebworkQuestLogTab.trail =>
      WebworkQuestLogFile(
          quest, extension ? 'live-trail.md' : 'live-trail.$session.md'),
    WebworkQuestLogTab.prompts =>
      WebworkQuestLogFile(history, '$q.$historySession.prompts.md'),
    WebworkQuestLogTab.answers =>
      WebworkQuestLogFile(history, '$q.$historySession.answers.md'),
    WebworkQuestLogTab.progress => WebworkQuestLogFile(quest, 'progress.$q.md'),
    WebworkQuestLogTab.overview => WebworkQuestLogFile(quest, 'overview.$q.md'),
    WebworkQuestLogTab.notes => WebworkQuestLogFile(quest, 'quest-notes.$q.md'),
    WebworkQuestLogTab.refresh =>
      WebworkQuestLogFile(quest, 'quest_refresh.$q.md'),
    WebworkQuestLogTab.docUpdate =>
      WebworkQuestLogFile(quest, 'quest_documentation_update.$q.md'),
    WebworkQuestLogTab.deferred => WebworkQuestLogFile(quest, 'deferred.$q.md'),
    WebworkQuestLogTab.questions =>
      WebworkQuestLogFile(quest, 'questions.$q.md'),
    WebworkQuestLogTab.decisions =>
      WebworkQuestLogFile(quest, 'decisions.$q.md'),
    WebworkQuestLogTab.currentPrompt =>
      WebworkQuestLogFile(webworkQuestTrailBucket(quest), variant.fileName),
    WebworkQuestLogTab.todos => null,
  };
}

final RegExp _liveTrail = RegExp(r'^live-trail\.([A-Za-z0-9_.-]+)\.md$');

/// The sessions the selector lists for the quest [questName], given the names
/// in the quest folder ([folder]) and in its `history/` subfolder
/// ([history]): `chat`, `default`, every other session that has a file, then
/// the extension's when its files exist (§11.3).
List<String> webworkQuestSessions(
  String questName, {
  required Iterable<String> folder,
  required Iterable<String> history,
}) {
  final found = <String>{};
  var extension = false;
  for (final name in folder) {
    if (name == 'live-trail.md') {
      extension = true;
      continue;
    }
    final match = _liveTrail.firstMatch(name);
    if (match != null) found.add(match.group(1)!);
  }
  final prefix = '$questName.';
  for (final name in history) {
    if (!name.startsWith(prefix)) continue;
    for (final suffix in const ['.prompts.md', '.answers.md']) {
      if (!name.endsWith(suffix)) continue;
      final session =
          name.substring(prefix.length, name.length - suffix.length);
      if (session.isEmpty || session.contains('/')) continue;
      if (session == 'anthropic') {
        extension = true;
      } else {
        found.add(session);
      }
    }
  }
  return [
    ...webworkQuestBuiltInSessions,
    ...(found.difference(webworkQuestBuiltInSessions.toSet()).toList()..sort()),
    if (extension) webworkQuestExtensionSession,
  ];
}

/// Folders a walk for quest folders never enters: version control, package
/// and build output, and a quest's own history.
const Set<String> _notQuestHomes = {
  'node_modules',
  'build',
  'history',
  'trail',
};

/// The quest folders (§11.1: a folder holding `overview.<folder>.md`) under
/// each of [roots], as absolute paths — what a D13 §12.8 quest session is
/// bound to. A bounded walk through the file-tree port: at most [maxDepth]
/// folders deep and [maxFolders] folders in all, never into a hidden folder
/// or one of `node_modules`, `build`, `history`, `trail`, and not below a
/// quest folder once found.
Future<List<String>> webworkQuestFoldersUnder(
  Iterable<String> roots, {
  ForgeFileSystem Function(String root) treeFor = ForgeLocalFileSystem.new,
  int maxDepth = 4,
  int maxFolders = 5000,
}) async {
  final found = <String>{};
  var seen = 0;
  for (final root in roots) {
    final tree = treeFor(root);
    if (!await tree.exists(tree.uriOf(''))) continue;
    final queue = <(String, int)>[('', 0)];
    while (queue.isNotEmpty && seen < maxFolders) {
      final (dir, depth) = queue.removeAt(0);
      seen++;
      if (dir.isNotEmpty && await webworkIsQuestShaped(tree, dir)) {
        found.add(p.normalize(p.join(tree.root.toFilePath(), dir)));
        continue;
      }
      if (depth >= maxDepth) continue;
      final List<ForgeFileEntry> entries;
      try {
        entries = await tree.list(tree.uriOf(dir));
      } on Object {
        continue;
      }
      for (final entry in entries) {
        if (!entry.isDirectory || entry.kind == ForgeFileEntryKind.link) {
          continue;
        }
        if (entry.name.startsWith('.') || _notQuestHomes.contains(entry.name)) {
          continue;
        }
        queue.add((entry.path, depth + 1));
      }
    }
  }
  return found.toList()..sort();
}

/// Whether the folder [path] of [tree] is quest-shaped: it holds
/// `overview.<its name>.md` (§11.1).
Future<bool> webworkIsQuestShaped(ForgeFileSystem tree, String path) async {
  final name =
      path.isEmpty ? p.basename(tree.root.toFilePath()) : path.split('/').last;
  final overview = 'overview.$name.md';
  return tree.exists(tree.uriOf(path.isEmpty ? overview : '$path/$overview'));
}
