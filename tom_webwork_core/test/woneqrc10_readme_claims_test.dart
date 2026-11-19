/// woneqrc10 — the READMEs' claims, checked rather than their shape.
///
/// `wonecodeprpb4_package_readme_test.dart` holds every package README to a
/// contract of **presence**: a README, the mandatory headings, a compiled
/// example, a checked version. Four consecutive quest refreshes then found
/// README drift by hand — a README naming a method that had been renamed or
/// deleted, or a design the last batch replaced — and that suite stayed green
/// every time, because a heading that is there says nothing about whether the
/// names under it still exist. This file checks the names (qr27, qr31, qr15),
/// and the one README the per-package contract never reads, the repository
/// root's packages table (qr23).
///
/// **The name rule.** Every API-shaped name a `tom_webwork_*` README puts in
/// backticks must be code that package can reach: its own `lib/`, or the
/// `lib/` of a package it depends on (`dependencies:` entries with a `path:`,
/// followed transitively — so Forge and `tom_github_api` count where a
/// package builds on them). API-shaped is the rule the container's
/// `_bin/check_spec_api_references.py` uses for the specifications, so a name
/// means the same thing in a spec, a README and the overview
/// (`_bin/check_overview_packages.py`):
///
///  * a `Webwork…` / `webwork…` CamelCase identifier — the product's own;
///  * `name()` — a call;
///  * `Webwork….member` — both halves.
///
/// File names, YAML keys and setting names (`webwork_id`,
/// `clipboardClearSeconds`) are not API-shaped and never findings.
///
/// **A cross-package claim says whose it is.** A README legitimately names a
/// neighbour's type — core's README explaining which binding of its port the
/// shell supplies. Such a name is accepted when the paragraph it stands in
/// names that package (`tom_webwork_desktop`'s `WebworkAppSettings`), and
/// it is then checked against **that** package's code, so a rename on either
/// side is caught. A name that exists only in a package the paragraph neither
/// is, depends on, nor names is a finding (ELSEWHERE), because the reader has
/// no way to know where to look.
///
/// **Usage, not declaration**, as in the spec check: a name the code uses
/// exists. A name the code has only as `_name` is reported PRIVATE — the
/// `markEdited` shape, which a plain grep for the name passes. Comments are
/// stripped first; a name only a doc comment mentions is not API.
///
/// **What is not read.** Fenced blocks: the `## Example` fence is the compiled
/// `example/readme_example.dart` byte for byte (wonecodeprpb4), so the
/// analyzer already holds it to the API, and the other fences are shell
/// commands and YAML. Behaviour claims — "the save refuses …" — are outside
/// any name check; those are the woneqrc11 item-4 rule's.
///
/// **Why in core.** The same reason as the presence contract: the repo has no
/// repo-level test package, and core's suite always runs. It reads only the
/// repository — nothing under the AI-state folder (the AI-STATE seam); the
/// overview's half of the check is the workspace script.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';
import 'package:tom_test_support/roots.dart';

// ---------------------------------------------------------------------------
// The name rule
// ---------------------------------------------------------------------------

final _span = RegExp(r'`([^`]+)`');
final _own = RegExp(r'\b([Ww]ebwork[A-Z]\w*)');
final _call = RegExp(r'\b([A-Za-z_]\w*)\(\)');
final _member = RegExp(r'\b([Ww]ebwork[A-Z]\w*)\.([A-Za-z_]\w*)');
final _packageName = RegExp(r'\b(tom_\w+)\b');
final _fence = RegExp(r'^```.*?^```[^\n]*$', multiLine: true, dotAll: true);

/// Every API-shaped name in the backticked spans of [text].
Set<String> apiNamesIn(String text) {
  final names = <String>{};
  for (final span in _span.allMatches(text)) {
    final body = span.group(1)!;
    names
      ..addAll(_own.allMatches(body).map((m) => m.group(1)!))
      ..addAll(_call.allMatches(body).map((m) => m.group(1)!));
    for (final m in _member.allMatches(body)) {
      names
        ..add(m.group(1)!)
        ..add(m.group(2)!);
    }
  }
  return names;
}

/// A README's prose paragraphs, fenced blocks removed (a removed fence keeps
/// its line breaks, so [ReadmeParagraph.line] still points at the file).
List<ReadmeParagraph> readmeParagraphs(String readme) {
  final prose = readme.replaceAllMapped(
    _fence,
    (m) => '\n' * '\n'.allMatches(m.group(0)!).length,
  );
  final paragraphs = <ReadmeParagraph>[];
  final lines = prose.split('\n');
  var start = -1;
  for (var i = 0; i <= lines.length; i++) {
    final blank = i == lines.length || lines[i].trim().isEmpty;
    if (!blank && start < 0) start = i;
    if (blank && start >= 0) {
      paragraphs.add(
        ReadmeParagraph(start + 1, lines.sublist(start, i).join('\n')),
      );
      start = -1;
    }
  }
  return paragraphs;
}

class ReadmeParagraph {
  const ReadmeParagraph(this.line, this.text);

  /// 1-based line of the paragraph's first line.
  final int line;
  final String text;
}

/// `present`, `private` or `absent` for [name] in [code].
String classifyName(String name, String code) {
  final escaped = RegExp.escape(name);
  if (RegExp('(?<![\\w\$])$escaped(?!\\w)').hasMatch(code)) return 'present';
  if (RegExp('(?<![\\w\$])_$escaped(?!\\w)').hasMatch(code)) return 'private';
  return 'absent';
}

/// One name a README uses that its package cannot reach.
class ReadmeFinding {
  const ReadmeFinding(this.package, this.line, this.name, this.verdict);

  final String package;
  final int line;
  final String name;

  /// `PRIVATE`, `ABSENT`, or `ELSEWHERE (in …)`.
  final String verdict;

  @override
  String toString() => '$package/README.md:$line  $verdict  $name';
}

/// The packages reachable from the Webwork packages by runtime path
/// dependency, with each one's comment-stripped `lib/` code read once.
class PackageGraph {
  PackageGraph._(this._dirs, this._deps);

  /// Reads every package under [roots] and everything they reach.
  factory PackageGraph.read(Iterable<String> roots) {
    final dirs = <String, String>{};
    final deps = <String, List<String>>{};
    final pending = [...roots];
    final seen = <String>{};
    while (pending.isNotEmpty) {
      final dir = p.normalize(pending.removeLast());
      if (!seen.add(dir)) continue;
      final pubspec = Pubspec.read(dir);
      if (pubspec == null) continue;
      dirs[pubspec.name] = dir;
      // `dependencies:` only: a dev dependency is not part of what the
      // package is, and its README describes what the package is.
      final runtime = {
        for (final e in pubspec.pathDependencies.entries)
          if (pubspec.runtimeDependencies.contains(e.key)) e.key: e.value,
      };
      deps[pubspec.name] = runtime.keys.toList();
      pending.addAll(runtime.values);
    }
    return PackageGraph._(dirs, deps);
  }

  /// A graph over code given directly — for the tests of the rule itself.
  factory PackageGraph.of(
    Map<String, String> code, {
    Map<String, List<String>> deps = const {},
  }) {
    final graph = PackageGraph._(
      {for (final name in code.keys) name: ''},
      {for (final name in code.keys) name: deps[name] ?? const []},
    );
    graph._code.addAll({
      for (final e in code.entries) e.key: stripDartComments(e.value),
    });
    return graph;
  }

  final Map<String, String> _dirs;
  final Map<String, List<String>> _deps;
  final Map<String, String> _code = {};

  Iterable<String> get names => _dirs.keys;

  bool contains(String name) => _dirs.containsKey(name);

  String code(String name) => _code.putIfAbsent(name, () {
    final lib = Directory(p.join(_dirs[name]!, 'lib'));
    if (!lib.existsSync()) return '';
    return [
      for (final f in lib.listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart')) stripDartComments(f.readAsStringSync()),
    ].join('\n');
  });

  /// [name] and every package it reaches through runtime path dependencies.
  List<String> closure(String name) {
    final out = <String>[];
    final pending = [name];
    while (pending.isNotEmpty) {
      final next = pending.removeLast();
      if (out.contains(next) || !contains(next)) continue;
      out.add(next);
      pending.addAll(_deps[next] ?? const []);
    }
    return out;
  }
}

/// Every name in [readme] that [package] cannot reach, under the rule above.
List<ReadmeFinding> readmeFindings(
  String package,
  String readme,
  PackageGraph graph,
) {
  final findings = <ReadmeFinding>[];
  for (final paragraph in readmeParagraphs(readme)) {
    final names = apiNamesIn(paragraph.text);
    if (names.isEmpty) continue;
    final allowed = {
      ...graph.closure(package),
      for (final m in _packageName.allMatches(paragraph.text))
        if (graph.contains(m.group(1)!)) ...graph.closure(m.group(1)!),
    };
    final code = allowed.map(graph.code).join('\n');
    for (final name in names.toList()..sort()) {
      final verdict = classifyName(name, code);
      if (verdict == 'present') continue;
      final homes = [
        for (final other in graph.names)
          if (!allowed.contains(other) &&
              classifyName(name, graph.code(other)) == 'present')
            other,
      ]..sort();
      findings.add(
        ReadmeFinding(
          package,
          paragraph.line,
          name,
          homes.isNotEmpty
              ? 'ELSEWHERE (in ${homes.join(", ")}; the paragraph does not '
                    'name it)'
              : verdict.toUpperCase(),
        ),
      );
    }
  }
  return findings;
}

// ---------------------------------------------------------------------------
// The root README
// ---------------------------------------------------------------------------

/// The package names in the root README's `## Packages` table, as linked.
List<(String, String)> packagesTableRows(String readme) {
  final section = RegExp(
    r'\n## Packages\n(.*?)(?=\n## |$)',
    dotAll: true,
  ).firstMatch(readme)?.group(1);
  if (section == null) return const [];
  return [
    for (final m in RegExp(
      r'^\| \[`([\w]+)`\]\(([^)]*)\) \|',
      multiLine: true,
    ).allMatches(section))
      (m.group(1)!, m.group(2)!),
  ];
}

/// The package names the root README's "Still to be built" paragraph lists.
Set<String> stillToBeBuilt(String readme) {
  final paragraph = readmeParagraphs(readme)
      .where((para) => para.text.startsWith('Still to be built:'))
      .map((para) => para.text)
      .firstOrNull;
  if (paragraph == null) return const {};
  return {
    for (final m in RegExp(r'`(tom_\w+)`').allMatches(paragraph)) m.group(1)!,
  };
}

void main() {
  final repoRoot = tomFindRepositoryRoot();

  final packageDirs = [
    for (final entity in repoRoot.listSync().whereType<Directory>())
      if (!p.basename(entity.path).startsWith('.') &&
          File(p.join(entity.path, 'pubspec.yaml')).existsSync() &&
          // A probe (`buildkit_skip.yaml`) is no package of the product.
          !File(p.join(entity.path, 'buildkit_skip.yaml')).existsSync())
        entity.path,
  ]..sort();

  group('WONEQRC10 the name rule itself', () {
    test('WONEQRC10-1: only API-shaped spans yield names', () {
      expect(
        apiNamesIn(
          '`WebworkModel.open`, `webworkRender()`, `save()`; not '
          '`webwork_id`, `clipboardClearSeconds`, `storage.local`, '
          '`lib/src/model.dart`, nor unquoted WebworkProse.',
        ),
        {'WebworkModel', 'open', 'webworkRender', 'save'},
      );
    });

    test('WONEQRC10-2: fences are not read, and line numbers survive them', () {
      final paragraphs = readmeParagraphs(
        '# T\n\n```dart\n`WebworkInFence`\n```\n\nSee `WebworkAfter`.\n',
      );
      expect(paragraphs.map((x) => x.line), [1, 7]);
      expect(paragraphs.expand((x) => apiNamesIn(x.text)), ['WebworkAfter']);
    });

    final graph = PackageGraph.of(
      {
        'tom_webwork_core':
            'class WebworkModel { void open() {} '
            'void _markEdited() {} }',
        'tom_webwork_ui': 'class WebworkShell { WebworkModel? m; }',
      },
      deps: {
        'tom_webwork_ui': ['tom_webwork_core'],
      },
    );

    test('WONEQRC10-3: own and dependency names are present', () {
      expect(
        readmeFindings(
          'tom_webwork_ui',
          'The `WebworkShell` holds a `WebworkModel` and calls `open()`.',
          graph,
        ),
        isEmpty,
      );
    });

    test('WONEQRC10-4: a private name is reported as private, not present', () {
      expect(
        readmeFindings(
          'tom_webwork_core',
          'Edits go through `markEdited()`.',
          graph,
        ).map((f) => f.verdict),
        ['PRIVATE'],
      );
    });

    test('WONEQRC10-5: a name the code does not have is absent', () {
      // A comment does not count: the scan strips them before it looks.
      final withComment = PackageGraph.of({
        'tom_webwork_core': '// WebworkGone was renamed\nclass A {}',
      });
      expect(
        readmeFindings(
          'tom_webwork_core',
          'Use `WebworkGone`.',
          withComment,
        ).map((f) => f.verdict),
        ['ABSENT'],
      );
    });

    test('WONEQRC10-6: a neighbour\'s name is accepted only where the '
        'paragraph names the neighbour', () {
      final unqualified = readmeFindings(
        'tom_webwork_core',
        'The binding is `WebworkShell`.',
        graph,
      );
      expect(
        unqualified.single.verdict,
        startsWith('ELSEWHERE (in tom_webwork_ui'),
      );
      expect(
        readmeFindings(
          'tom_webwork_core',
          "The binding is `tom_webwork_ui`'s `WebworkShell`.",
          graph,
        ),
        isEmpty,
      );
    });
  });

  group('WONEQRC10 package READMEs name code that exists', () {
    final graph = PackageGraph.read(packageDirs);
    final webwork = [
      for (final dir in packageDirs)
        if (p.basename(dir).startsWith('tom_webwork_')) dir,
    ];
    var namesChecked = 0;

    for (final dir in webwork) {
      final package = p.basename(dir);
      test('WONEQRC10-7: $package README', () {
        final readme = File(p.join(dir, 'README.md')).readAsStringSync();
        namesChecked += readmeParagraphs(
          readme,
        ).fold(0, (n, para) => n + apiNamesIn(para.text).length);
        final findings = readmeFindings(package, readme, graph);
        expect(
          findings,
          isEmpty,
          reason:
              "$package's README names code its package cannot reach:\n"
              '${findings.join("\n")}\n'
              'Fix the README — the code is the source of truth. A name '
              "from another package stays, with that package's name in the "
              'same paragraph.',
        );
      });
    }

    test(
      'WONEQRC10-8: the scan read the READMEs it claims to have checked',
      () {
        // Anti-vacuity: a rule that resolved no names would pass every package.
        expect(webwork.length, greaterThanOrEqualTo(15));
        expect(
          namesChecked,
          greaterThan(500),
          reason:
              'the READMEs name far more API than that; the span or name '
              'patterns are not matching',
        );
        expect(
          graph.contains('tom_forge_core'),
          isTrue,
          reason:
              'the dependency walk should reach Forge through '
              'tom_webwork_forge; it is not following path dependencies',
        );
      },
    );
  });

  group('WONEQRC10 the repository README', () {
    final readme = File(p.join(repoRoot.path, 'README.md')).readAsStringSync();
    final directories = packageDirs.map(p.basename).toSet();

    test('WONEQRC10-9: the packages table lists exactly the package '
        'directories', () {
      final rows = packagesTableRows(readme);
      final listed = rows.map((r) => r.$1).toList();
      expect(
        listed.toSet(),
        hasLength(listed.length),
        reason: 'a package is listed twice',
      );
      expect(
        listed.toSet(),
        directories,
        reason:
            'the root table and the package directories differ — '
            'missing: ${directories.difference(listed.toSet())}, '
            'listed but not there: ${listed.toSet().difference(directories)}',
      );
      for (final (name, link) in rows) {
        expect(link, '$name/', reason: 'the $name row links elsewhere');
      }
    });

    test('WONEQRC10-10: "Still to be built" names only packages that do not '
        'exist', () {
      final pending = stillToBeBuilt(readme);
      expect(
        pending,
        isNotEmpty,
        reason:
            'the paragraph is gone or reworded; if nothing is left to '
            'build, remove this assertion with it',
      );
      expect(
        pending.intersection(directories),
        isEmpty,
        reason:
            'the root README says these are still to be built, and '
            'they are package directories: '
            '${pending.intersection(directories)}',
      );
    });
  });
}
