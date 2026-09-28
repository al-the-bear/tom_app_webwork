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
/// export GITHUB_TEST_TOKEN=…              # any token; only public reads
/// dart test test/wonecodeprpb6_fork_registry_live_test.dart
/// ```
///
/// **Which credential.** Genuinely **any** token — this suite only reads
/// public repositories, so it needs no permission beyond being authenticated
/// at all (unauthenticated requests would work too, at 60/hour). It is the one
/// live suite with nothing to get wrong, and it is named here so that is a
/// stated fact rather than an omission. See `support/github_live_config.dart`.
///
/// The endpoint is public, so the token buys **rate limit**, not access:
/// unauthenticated reads share 60/hour per IP across every tool on the machine,
/// and this suite spends one per fork.
///
/// **Serialised against every other live suite** (woneprpc80). They share one
/// repository, one hourly quota and one 30/minute search budget, so they may
/// not run together.
///
/// The serialisation is the **runner's**: `tool/run_live_tests.dart` passes
/// `--concurrency=1`. It has to be, because a suite that queues inside its own
/// `setUpAll` is charged for the wait against a budget it does not control —
/// measured, a library `@Timeout` does not bound `setUpAll` at all, so the
/// annotation below buys this suite nothing to queue in. It is here for this
/// suite's own long tests and for nothing else.
///
/// [LiveGitHubLock] is still taken, as the guard for every path that is not the
/// runner: a plain `dart test` over the package starts the live suites together
/// whenever a credential is in the environment, and a second machine using the
/// same token starts its own. The lock is a ref in the scratch repository, taken
/// and heartbeated by fast-forward pushes, so it serialises suites **across
/// hosts**, not only within one. Queueing there is correct but can outlast a
/// `setUpAll`; a loud timeout is the acceptable failure, two suites on one
/// repository is not.
@Timeout(Duration(minutes: 30))
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';

import 'support/github_live.dart';
import 'support/workspace_roots.dart';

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

/// Opt-in for the repair: with it set, a detected rename is written back into
/// the registry instead of only being reported.
///
/// Off by default, and that is the property that lets this suite live in a
/// package that does not own the file it reads: a test which edits the working
/// tree on every run cannot be trusted to be read-only, and nobody would run it
/// from a package boundary away. Set it deliberately, review the diff, commit
/// it yourself.
const repairEnvVar = 'WEBWORK_FORK_REGISTRY_REPAIR';

/// Whether [repairEnvVar] says yes. `0` is a no, so it can sit set-but-off in a
/// shell profile — the same shape [githubEarnSecondaryLimitVar] uses next door.
bool get repairRequested {
  final value = Platform.environment[repairEnvVar];
  return value != null && value.isNotEmpty && value != '0';
}

/// The fewest forks the registry may list before the parse is suspect.
///
/// A floor, not a count: forks are added far more often than removed, so this
/// does not drift the way an exact number would. It exists to catch a parser
/// that found *some* rows but not the tables it was aimed at.
const minimumForks = 10;

/// The workspace root, or null when this run is not inside one.
///
/// This is the one place the suite reaches outside its own repository:
/// `app_webwork` is a separate repo, and the registry lives in the `_ai` mount
/// beside it. The reach is treated as possibly-absent rather than assuming the
/// enclosing checkout — and it is found by **landmark** rather than by counting
/// `..`, which is what makes the absence mean what it says. A count is right
/// only at the depth it was written at: move this package and `../..` addresses
/// some unrelated directory, the registry is not under it, and the suite
/// reports the benign skip below for a reason that is not benign at all.
Directory? get workspaceRoot => findWorkspaceRoot();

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

/// Rewrites the fork cells named in [corrections] (recorded name → live name),
/// leaving every other byte of [markdown] alone.
///
/// The constraint that shapes this is that a repair nobody trusts is a repair
/// nobody runs: it edits the one cell it has a correction for, keeps that
/// cell's existing spelling — bare `owner/name` or `[label](url)` — and
/// preserves the row's padding, so the diff is one token wide and a reviewer
/// can see at a glance that nothing else moved.
///
/// Returns the rewritten markdown and how many cells changed. A name that
/// appears in no fork cell changes nothing rather than being an error: the
/// caller's job is to report, and a correction for a row somebody deleted in
/// the meantime is not a failure of the repair.
({String markdown, int repaired}) repairForkRegistry(
  String markdown,
  Map<String, String> corrections,
) {
  if (corrections.isEmpty) return (markdown: markdown, repaired: 0);

  final lines = markdown.split('\n');
  var forkColumn = -1;
  var repaired = 0;

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (!line.trim().startsWith('|')) {
      forkColumn = -1;
      continue;
    }
    // Raw cells, padding and all — the parser strips, this one must not.
    final cells = line.split('|');
    // A leading `|` makes cells[0] empty; the fork index counts from there.
    final trimmed = [for (final c in cells) c.trim()];
    final body = trimmed.sublist(1, trimmed.length - (trimmed.last.isEmpty ? 1 : 0));
    if (body.isEmpty) continue;

    if (forkColumn < 0) {
      forkColumn = body.indexWhere((c) => c.toLowerCase() == 'fork');
      continue;
    }
    if (body.every((c) => RegExp(r'^:?-{3,}:?$').hasMatch(c))) continue;
    if (forkColumn >= body.length) continue;

    // +1 for the empty cell the leading `|` produced.
    final at = forkColumn + 1;
    final recorded = _repoName(cells[at]);
    final live = recorded == null ? null : corrections[recorded];
    if (live == null) continue;

    cells[at] = _repairCell(cells[at], recorded!, live);
    lines[i] = cells.join('|');
    repaired++;
  }
  return (markdown: lines.join('\n'), repaired: repaired);
}

/// One fork cell with [from] replaced by [to], in whichever spelling it uses.
///
/// Both spellings fall out of replacing the whole `owner/name` token, which is
/// worth saying because it looks like an accident otherwise:
///
/// * a bare cell *is* the token, so it is rewritten;
/// * a link's URL ends in the token, so it is rewritten — and it is the half
///   the parser treats as authoritative;
/// * a link's label is rewritten only if the label is itself the full
///   `owner/name`. A label reading `tom_x` or `the kdbx fork` is prose somebody
///   chose, and a repair that rewrote it would be editing a sentence it was not
///   asked about.
///
/// The match is bounded on the right so a name that is a prefix of another —
/// `a/b` inside `a/bc` — is not rewritten through. There is no such pair in the
/// registry today, and there does not need to be for this to be the wrong thing
/// to leave to luck.
String _repairCell(String cell, String from, String to) => cell.replaceAllMapped(
      RegExp('${RegExp.escape(from)}(?![\\w.-])'),
      (_) => to,
    );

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

  // The repair runs offline and against markdown written here, for the reason
  // the parser's own group gives: the registry is the one input that cannot
  // show a repair doing the wrong thing, because today every correction it
  // would make is empty.
  group('WONECODEPRPC15 the fork-registry repair', () {
    const registryShaped = '''
# Open Source Forks

| Project | Upstream | Fork | License |
|---------|----------|------|---------|
| KDBX | [authpass/kdbx.dart](https://github.com/authpass/kdbx.dart) | al-the-bear/tom_kdbx.dart | GPL-3.0 |
| Mailer | [dart-mailer/mailer](https://github.com/dart-mailer/mailer) | al-the-bear/tom_mailer | MIT |

## Workspace Paths

| Project | Path |
|---------|------|
| tom_kdbx.dart | `opensource/tom_kdbx.dart/` |
''';

    test('WONECODEPRPC15-01: rewrites the fork cell it has a correction for '
        'and nothing else [0802]', () {
      final repair = repairForkRegistry(
        registryShaped,
        {'al-the-bear/tom_kdbx.dart': 'al-the-bear/tom_kdbx'},
      );

      expect(repair.repaired, 1);
      expect(parseForkRegistry(repair.markdown).map((f) => f.name),
          ['al-the-bear/tom_kdbx', 'al-the-bear/tom_mailer']);

      // The diff is one token wide. Everything the correction did not name is
      // byte-identical — including the Workspace Paths row that happens to
      // contain the same string, because it is not a fork cell and rewriting
      // it would be this repair editing a table it does not understand.
      final before = registryShaped.split('\n');
      final after = repair.markdown.split('\n');
      expect(after.length, before.length);
      final changed = [
        for (var i = 0; i < before.length; i++)
          if (before[i] != after[i]) before[i],
      ];
      expect(changed, hasLength(1));
      expect(changed.single, contains('KDBX'));
      expect(repair.markdown, contains('| tom_kdbx.dart | `opensource/tom_kdbx.dart/` |'),
          reason: 'the paths table is not a fork column');
    });

    test('WONECODEPRPC15-02: keeps the cell\'s spelling — a link stays a link, '
        'and its label is only touched when the label IS the name [0802]', () {
      final repair = repairForkRegistry('''
| Project | Fork |
|---------|------|
| Labelled | [tom_x](https://github.com/al-the-bear/tom_x) |
| Named | [al-the-bear/tom_y](https://github.com/al-the-bear/tom_y) |
| Bare | al-the-bear/tom_z |
''', {
        'al-the-bear/tom_x': 'al-the-bear/tom_x2',
        'al-the-bear/tom_y': 'al-the-bear/tom_y2',
        'al-the-bear/tom_z': 'al-the-bear/tom_z2',
      });

      expect(repair.repaired, 3);
      expect(repair.markdown,
          contains('[tom_x](https://github.com/al-the-bear/tom_x2)'),
          reason: 'free-text label left alone, URL corrected');
      expect(
          repair.markdown,
          contains('[al-the-bear/tom_y2]'
              '(https://github.com/al-the-bear/tom_y2)'),
          reason: 'a label that IS the name is a second recording of it');
      expect(repair.markdown, contains('| Bare | al-the-bear/tom_z2 |'));
    });

    test('WONECODEPRPC15-03: preserves the row\'s padding, so the diff is the '
        'name and not the whitespace [0802]', () {
      final repair = repairForkRegistry('''
| Project  | Fork                 |
|----------|----------------------|
| Spaced   | al-the-bear/tom_a    |
''', {'al-the-bear/tom_a': 'al-the-bear/tom_b'});

      expect(repair.markdown, contains('| Spaced   | al-the-bear/tom_b    |'),
          reason: 'a repair that reformatted rows is a repair nobody runs');
    });

    test('WONECODEPRPC15-04: a correction for a name the registry no longer '
        'lists changes nothing [0802]', () {
      final repair = repairForkRegistry(
        registryShaped,
        {'al-the-bear/tom_deleted': 'al-the-bear/tom_whatever'},
      );
      expect(repair.repaired, 0);
      expect(repair.markdown, registryShaped,
          reason: 'a row somebody removed in the meantime is not a failure of '
              'the repair');
    });

    test('WONECODEPRPC15-05: no corrections is a no-op, byte for byte [0802]',
        () {
      final repair = repairForkRegistry(registryShaped, const {});
      expect(repair.repaired, 0);
      expect(identical(repair.markdown, registryShaped), isTrue,
          reason: 'the green path must not rewrite the file at all');
    });

    test('WONECODEPRPC15-06: the repair is off unless asked for [0802]', () {
      // The property that lets this suite read a file it does not own. Asserted
      // rather than assumed, because the default is the whole safety argument.
      expect(Platform.environment[repairEnvVar] ?? '', anyOf('', '0'),
          reason: 'this run has $repairEnvVar set, so the suite below may '
              'write to the registry — which is fine deliberately and not by '
              'accident');
      expect(repairRequested, isFalse);
    }, skip: repairRequested ? 'repair deliberately enabled' : null);
  });

  final config = GitHubLiveConfig.fromEnvironment();
  final root = workspaceRoot;
  final registry =
      root == null ? null : File(p.join(root.path, registryPath));
  final owner =
      root == null ? null : Directory(p.join(root.path, registryOwnerDir));

  group('WONECODEPRPB6 the fork registry', () {
    // THREE states, not two, and each gets its own sentence. A skip that
    // covered more than one of them would be the defect this suite is built
    // against, in the suite itself.
    //
    // 1. No workspace root above us at all — `app_webwork` cloned on its own.
    //    There is no `_ai` mount to reach and nothing is wrong. Skip.
    // 2. A workspace, but no opensource quest in it. Also a skip, and a
    //    different sentence, because it says the quest is absent rather than
    //    the checkout.
    // 3. The quest is there and the registry is not: a *finding*. The file
    //    this suite exists to check moved or was renamed, and skipping would
    //    hide exactly that.
    final questPresent = owner?.existsSync() ?? false;
    final absent = root == null
        ? 'no workspace root above ${Directory.current.path} — standalone '
            'checkout'
        : 'no $registryOwnerDir under ${root.path} — workspace without the '
            'opensource quest';

    test('WONECODEPRPB6-01: is present wherever the opensource quest is', () {
      expect(
        registry!.existsSync(),
        isTrue,
        reason: 'Found $registryOwnerDir but not $registryPath. The registry '
            'moved or was renamed — point this suite at its new home rather '
            'than letting it skip.',
      );
    }, skip: questPresent ? null : absent);

    if (!questPresent || !registry!.existsSync()) {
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
    late LiveGitHubLock lock;
    setUpAll(() async {
      lock = await LiveGitHubLock.acquire('wonecodeprpb6-fork-registry');
      client = GitHubApiClient(token: config.token);
    });
    tearDownAll(() async {
      client.close();
      await lock.release();
    });

    test('WONECODEPRPB6-03: every recorded name is the repository\'s own name',
        () async {
      final problems = <String>[];
      // Recorded name → the name GitHub answers with. Structured beside the
      // messages rather than parsed back out of them, because this is what the
      // repair consumes and a repair that scraped its own error text would be
      // one format change away from silently correcting nothing.
      final corrections = <String, String>{};
      for (final fork in forks) {
        try {
          final repo = await client.getRepository(repoSlug: fork.name);
          if (repo.fullName != fork.name) {
            corrections[fork.name] = repo.fullName;
            problems.add(
              '${fork.project}: recorded as ${fork.name}, actually '
              '${repo.fullName} — ${fork.name} survives only as a rename '
              'redirect, and stops resolving the day a new repository takes '
              'the freed-up name.',
            );
          }
        } on GitHubNotFoundException {
          // Deliberately NOT a correction. A name that resolves to nothing
          // gives no replacement to write, and guessing one is the opposite of
          // what makes the rename case safe to automate.
          problems.add(
            '${fork.project}: ${fork.name} does not exist (or the token '
            'cannot see it).',
          );
        }
      }

      if (corrections.isNotEmpty && repairRequested) {
        final repair =
            repairForkRegistry(registry.readAsStringSync(), corrections);
        registry.writeAsStringSync(repair.markdown);
        problems.add(
          'Rewrote ${repair.repaired} fork cell(s) in $registryPath because '
          '$repairEnvVar is set. Review the diff and re-run without it.',
        );
      } else if (corrections.isNotEmpty) {
        problems.add(
          'Set $repairEnvVar=1 to have this suite write the corrections above '
          'into $registryPath.',
        );
      }

      // Still a failure when the repair ran, on purpose. The flag means "fix
      // it for me", not "ignore it": a run that mutated the working tree and
      // then reported green is a run whose result nobody can act on, and in CI
      // it would be a silent edit.
      expect(problems, isEmpty, reason: problems.join('\n'));
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
