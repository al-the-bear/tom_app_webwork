/// Every recorded fork name resolves **to itself**, not merely resolves.
///
/// `wonecodeprp5` was filed on the belief that `al-the-bear/tom_kdbx` and
/// `al-the-bear/tom_kdbx.dart` were two forks of `authpass/kdbx.dart` drifting
/// apart. They are one repository (id 1155216085) reachable under two names,
/// because GitHub keeps a **redirect** from the pre-rename name. Answering that
/// took several network round-trips, and nothing in the tree could have
/// contradicted the belief beforehand.
///
/// A redirect is not a synonym. It works until somebody creates a new
/// repository under the freed-up name, at which point every recorded reference
/// silently retargets — to a repository under someone else's control. So the
/// property worth checking is not "this name resolves" but "this name resolves
/// to **itself**": the `full_name` GitHub answers with equals the name we
/// recorded. A request for a stale name still returns 200, so only the
/// comparison distinguishes the two.
///
/// The registry is the fork column of
/// `_ai/quests/opensource/references.opensource.md`.
///
/// ## Why this suite lives in `tom_webwork_core`
///
/// The registry belongs to the `opensource` quest, but nothing there is a Dart
/// package, and the invariant this protects is the supply-chain form of arc
/// obligation 7 — the same one
/// `wonecodeprp5_kdbx_supply_chain_test.dart` enforces offline, next door.
/// That suite already asserts the *declaration* half (the pubspec spells
/// `tom_kdbx`, not the redirect); this asserts the half that needs a network.
/// Splitting them across packages would put one invariant in two places.
/// Move both if the `opensource` quest ever grows a package of its own.
///
/// ## Running it
///
/// Gated on the same credential as every other live suite, so a normal
/// `dart test` neither touches the network nor needs a token:
///
/// ```bash
/// export GITHUB_TEST_TOKEN=github_pat_…   # any token; only public reads
/// dart test test/wonecodeprpb6_fork_registry_live_test.dart
/// ```
///
/// The endpoint is public, so the token buys **rate limit**, not access:
/// unauthenticated reads share 60/hour per IP across every tool on the machine,
/// and this suite spends one per fork.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';

import 'support/github_live.dart';

/// Workspace-relative path of the registry, from the workspace root.
const registryPath = '_ai/quests/opensource/references.opensource.md';

/// The quest folder that owns the registry.
const registryOwnerDir = '_ai/quests/opensource';

/// A fork the registry must know about, whatever else it lists.
///
/// Without an anchor, a parser that silently matches nothing makes this whole
/// suite vacuously green — and this exact fork is the one the rename redirect
/// was found on, so it is also the case worth pinning.
const anchorFork = 'al-the-bear/tom_kdbx';

/// The fewest forks the registry may list before the parse is suspect.
///
/// A floor, not a count: forks are added far more often than removed, so this
/// does not drift the way an exact number would. It exists to catch a parser
/// that found *some* rows but not the tables it was aimed at.
const minimumForks = 10;

/// The workspace root — two levels above this package, which `dart test` runs
/// from (`…/tom_agent_container/app_webwork/tom_webwork_core`).
///
/// This is the one place the suite reaches outside its own repository:
/// `app_webwork` is a separate repo, and the registry lives in the `_ai` mount
/// beside it. [main] treats that reach as possibly-absent rather than assuming
/// the enclosing checkout.
Directory get workspaceRoot => Directory(
      p.normalize(p.join(Directory.current.path, '..', '..')),
    );

/// One row of the registry's fork column.
class ForkEntry {
  /// The project name in the first column, for the failure message.
  final String project;

  /// `owner/name` exactly as recorded.
  final String name;

  const ForkEntry(this.project, this.name);

  @override
  String toString() => '$name ($project)';
}

/// The fork column of every table in [markdown].
///
/// Accepts both spellings the file uses — a bare `owner/name` and a
/// `[text](url)` link — because which one a row uses is an editing accident,
/// not a meaningful distinction.
List<ForkEntry> parseForkRegistry(String markdown) {
  final entries = <ForkEntry>[];
  var forkColumn = -1;

  for (final raw in markdown.split('\n')) {
    final line = raw.trim();
    if (!line.startsWith('|')) {
      // Any non-table line ends the current table, so a `Fork` column index is
      // never carried from one table into the next.
      forkColumn = -1;
      continue;
    }
    final cells = line
        .split('|')
        .map((c) => c.trim())
        .toList()
      // A leading and trailing `|` produce empty outer cells.
      ..removeAt(0);
    if (cells.isNotEmpty && cells.last.isEmpty) cells.removeLast();
    if (cells.isEmpty) continue;

    if (forkColumn < 0) {
      forkColumn = cells.indexWhere((c) => c.toLowerCase() == 'fork');
      continue;
    }
    // The `|---|---|` separator row.
    if (cells.every((c) => RegExp(r'^:?-{3,}:?$').hasMatch(c))) continue;
    if (forkColumn >= cells.length) continue;

    final name = _repoName(cells[forkColumn]);
    if (name == null) continue;
    entries.add(ForkEntry(cells.first, name));
  }
  return entries;
}

/// `owner/name` out of one fork cell, or null when the cell records no fork.
String? _repoName(String cell) {
  // `[label](https://github.com/owner/name)` — the URL is authoritative, since
  // the label is free text.
  final link = RegExp(r'\]\((?:https?://github\.com/)?([^)\s]+)\)').firstMatch(cell);
  final text = (link?.group(1) ?? cell)
      .replaceAll('`', '')
      .replaceFirst(RegExp(r'^https?://github\.com/'), '')
      .replaceFirst(RegExp(r'\.git$'), '')
      .trim();
  if (!RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(text)) return null;
  return text;
}

void main() {
  // The parser runs offline, against markdown written here rather than against
  // the registry, because the registry is the one input that cannot show the
  // parser *failing*: a cell it does not understand is a fork it silently does
  // not check, which looks exactly like a fork that is fine.
  group('WONECODEPRPB6-00 the fork-column parser', () {
    test('reads bare names and links, and skips rows that record no fork', () {
      final entries = parseForkRegistry('''
# Heading

| Project | Upstream | Fork | License |
|---------|----------|------|---------|
| KDBX | [authpass/kdbx.dart](https://github.com/authpass/kdbx.dart) | al-the-bear/tom_kdbx | GPL-3.0 |
| Flow Compose | — | al-the-bear/tom_flow_compose | TBD |
| Linked | — | [tom_x](https://github.com/al-the-bear/tom_x) | MIT |
| Unforked | upstream/only | — | MIT |
''');

      expect(
        entries.map((e) => e.name),
        ['al-the-bear/tom_kdbx', 'al-the-bear/tom_flow_compose', 'al-the-bear/tom_x'],
        reason: 'The upstream column must never be read as a fork, and an em '
            'dash records the absence of one.',
      );
      expect(entries.first.project, 'KDBX');
    });

    test('does not carry one table\'s column index into the next', () {
      // The two tables in the real registry happen to share a shape. A third
      // with the Fork column elsewhere would otherwise be read off the wrong
      // column and quietly yield upstream names.
      final entries = parseForkRegistry('''
| Project | Fork |
|---------|------|
| A | al-the-bear/tom_a |

Some prose between the tables.

| Project | Path | Fork |
|---------|------|------|
| B | opensource/tom_b/ | al-the-bear/tom_b |
''');

      expect(
        entries.map((e) => e.name),
        ['al-the-bear/tom_a', 'al-the-bear/tom_b'],
      );
    });

    test('ignores tables with no fork column at all', () {
      // The registry's "Workspace Paths" table is exactly this shape, and its
      // path cells (`opensource/tom_authpass/`) would otherwise parse as
      // `owner/repo`.
      expect(
        parseForkRegistry('''
| Project | Path |
|---------|------|
| tom_authpass | opensource/tom_authpass/ |
'''),
        isEmpty,
      );
    });
  });

  final config = GitHubLiveConfig.fromEnvironment();
  final registry = File(p.join(workspaceRoot.path, registryPath));
  final owner = Directory(p.join(workspaceRoot.path, registryOwnerDir));

  group('WONECODEPRPB6 the fork registry', () {
    // Two absences that mean different things, and only one is benign. A
    // standalone `tom_app_webwork` checkout has no `_ai` mount at all and
    // cannot run this — that is a skip. An `_ai` mount whose opensource quest
    // has lost its registry is a *finding*: the file this suite exists to
    // check has moved or been renamed, and silently skipping would hide it.
    final questPresent = owner.existsSync();

    test('WONECODEPRPB6-01: is present wherever the opensource quest is', () {
      expect(
        registry.existsSync(),
        isTrue,
        reason: 'Found $registryOwnerDir but not $registryPath. The registry '
            'moved or was renamed — point this suite at its new home rather '
            'than letting it skip.',
      );
    }, skip: questPresent ? null : 'no _ai mount — standalone checkout');

    if (!questPresent || !registry.existsSync()) {
      registerLiveSkip('WONECODEPRPB6-02', 'the fork-name resolution check');
      return;
    }

    final forks = parseForkRegistry(registry.readAsStringSync());

    test('WONECODEPRPB6-02: parses to a plausible set of forks', () {
      // Guards the suite against itself: every assertion below is a loop over
      // `forks`, so an empty parse would report success without asking GitHub
      // anything at all.
      expect(
        forks.map((f) => f.name),
        contains(anchorFork),
        reason: 'The parse did not reach the Dart/Flutter table.',
      );
      expect(forks.length, greaterThanOrEqualTo(minimumForks));
      expect(
        forks.map((f) => f.name).toSet(),
        hasLength(forks.length),
        reason: 'The same fork is recorded twice.',
      );
    });

    if (config == null) {
      registerLiveSkip('WONECODEPRPB6-03', 'the fork-name resolution check');
      return;
    }

    late GitHubApiClient client;
    setUpAll(() => client = GitHubApiClient(token: config.token));
    tearDownAll(() => client.close());

    test('WONECODEPRPB6-03: every recorded name is the repository\'s own name',
        () async {
      final problems = <String>[];
      for (final fork in forks) {
        try {
          final repo = await client.getRepository(repoSlug: fork.name);
          if (repo.fullName != fork.name) {
            problems.add(
              '${fork.project}: recorded as ${fork.name}, actually '
              '${repo.fullName} — ${fork.name} survives only as a rename '
              'redirect, and stops resolving the day a new repository takes '
              'the freed-up name.',
            );
          }
        } on GitHubNotFoundException {
          problems.add(
            '${fork.project}: ${fork.name} does not exist (or the token '
            'cannot see it).',
          );
        }
      }
      expect(problems, isEmpty, reason: problems.join('\n'));
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
