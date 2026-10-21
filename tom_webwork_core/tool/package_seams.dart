/// The package-boundary audit (woneprpb16).
///
/// The arc states four package boundaries in prose (`specification.webwork.md`
/// §5 and obligation S26; `wave1.spec_forge_integration.webwork.md` §8). Prose
/// is how the first one was lost: the GitHub backend was exported from the
/// default core barrel as well as its own entry point, which linked
/// `tom_github_api` and an HTTP stack into every consumer of a package that is
/// required to be network-free. Nothing failed, because nothing was watching.
///
/// So they are checked here, by one mechanism, against the source — the table
/// names the ones this header introduces; [seamAudits] is the full list:
///
/// | Seam | Rule | Source |
/// | --- | --- | --- |
/// | [auditEntryPoints] | An entry point reaches only what its role permits | §5 + S26 |
/// | [auditContentTypeIndependence] | Content types depend on core, never on each other | §5 |
/// | [auditInterpreterConfinement] | `tom_d4rt` is reachable from exactly one package | §5 rule 4 |
/// | [auditAgentSdkConfinement] | `tom_core_agent_sdk` is reached through `tom_webwork_ai` and the roots | D13 §2, S26 |
/// | [auditLicenceDirection] | No `tom_forge_*` → `tom_webwork_*` edge | D12 §8 |
/// | [auditWritePath] | Only the mutation API writes a section field | S8, D2 §2.3 |
/// | [auditReversalPath] | Only the document's recorder receives an inverse | S8, D2 §7 |
/// | [auditFramingVocabulary] | No scripting message claims containment | D32 §4.3.2 |
/// | [auditAnnotationBackendChoice] | Only a composition root builds a store or a container codec | D11 §5, §4.2, §2 |
/// | [auditSingleWalk] | Only the §7 visitor's own directory starts a serialize walk | S10, D5 §7 |
/// | [auditFormulaCatalogDispatch] | No second dispatch on a catalog name | S28, D34 §5 |
/// | [auditScriptToolSet] | A script's tool set is derived, not listed | D35 §2, D32 §4.3.1 |
/// | [auditToolRegistryClosure] | The D35 registry is constructed once and only narrowed | D35 §3.1, §7.1 |
/// | [auditDomReach] | The scripting tree imports no store or codec and uses no model-internal member | S27 |
/// | [auditScriptConsent] | Consent is read from the invocation and minted only by the grant dialog | D35 §5.2, §6.7, S30 |
///
/// The last one is the odd member of the set — it guards a *sentence* rather
/// than an import — and it is here rather than in a test for the same reason
/// the others are: it now spans four packages, and it began life as a
/// three-file list inside one package's test suite (W9-19), which is the shape
/// a rule takes just before it stops covering the place the temptation moved to.
///
/// **Why source-level and not a package-graph check.** A `pubspec.yaml` cannot
/// say "this dependency is reachable from one entry point only" — the whole
/// point of the core seams is that `kdbx` and `tom_github_api` *are* legitimate
/// dependencies of `tom_webwork_core`, just not of its default barrel. The
/// constraint is a property of the import graph, so it has to be checked there.
/// The pubspec is still read where the rule genuinely is about declarations
/// (the licence direction, the interpreter confinement), because a declared
/// edge is a licence fact whether or not any file imports it yet.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// One boundary crossing, named by the seam it belongs to.
class SeamViolation {
  const SeamViolation(this.seam, this.message);

  /// The seam identifier used in test names and CI output (`S26`, `ARC5-CT`,
  /// `ARC5-R4`, `D12-CI-1`…).
  final String seam;
  final String message;

  @override
  String toString() => '[$seam] $message';
}

/// The six content-type packages of the arc §5 row. Listed rather than
/// discovered, so that a package added under a *new* name is a spec decision
/// (it changes this list) instead of silently escaping the rule.
const contentTypePackages = <String>{
  'tom_webwork_documents',
  'tom_webwork_spreadsheets',
  'tom_webwork_calendars',
  'tom_webwork_todos',
  'tom_webwork_passwords',
  'tom_webwork_scripts',
};

/// The packages that are **composition roots**: the ones whose job is to
/// decide which concrete implementations a build has.
///
/// Listed rather than discovered for the reason [contentTypePackages] is — a
/// new root is a deployment decision, and one that appeared by accident would
/// escape every rule that is stated as "everywhere except a root".
///
/// `tom_webwork_desktop` is deliberately **not** one. It holds the host
/// capabilities both desktop roots bind — the settings container, the secret
/// store, the print path, the clipboard, the D3 §5 storage-tier builder both
/// call — and decides nothing a root decides on its own: which backends,
/// codecs and transports a build has is still each root's own statement
/// (each root calls the tier builder and hands the set on). It is named
/// separately, in [storeBuildingPackages], for the things it does build.
const compositionRootPackages = <String>{
  'tom_webwork_app',
  'tom_webwork_web',
  'tom_webwork_forge',
};

/// The packages that may name a concrete annotation store or container codec
/// (D11-5): the composition roots, and `tom_webwork_desktop`.
///
/// The desktop package is here because the two desktop roots hand their
/// annotation controller the **same** three builders — the store factory,
/// the §4.2 converter, the D28 §9 sync-unit factory — and one builder with two
/// callers is the shape that keeps the Forge module and the standalone root
/// from drifting into two factories with two refusal policies (woneqrb1). It
/// still *chooses* nothing: the factory builds the backend the controller
/// resolved from the settings pin, and refuses what it cannot build. The
/// package is not a composition root and stays off [compositionRootPackages];
/// a rule stated as "everywhere except a root" still reaches it.
const storeBuildingPackages = <String>{
  ...compositionRootPackages,
  'tom_webwork_desktop',
};

/// The one package permitted to depend on an interpreter (arc §5 rule 4).
const interpreterHostPackage = 'tom_webwork_scripts';

/// Packages that *are* the interpreter — an implementation, never a contract.
const interpreterPackages = <String>{'tom_d4rt', 'tom_d4rt_dcli', 'dcli'};

/// The whole D35 registry, and the set a script presentation is filtered down
/// to (D35 §2). Named here rather than inside the audit so the two spellings
/// sit side by side: they differ by one word, which is exactly why a bridge can
/// reach for the wrong one without anybody noticing.
const fullToolSetSymbol = 'webworkAgentTools';
const scriptToolSetSymbol = 'webworkScriptAgentTools';

/// The one file that constructs an `AgentToolRegistry` — the closed D35 §3
/// set — relative to the Webwork root. `tom_core_agent_tools` lets anyone
/// construct a registry; Webwork's surface is closed because nothing but this
/// file does, and every other set is derived from it with `where`.
const toolRegistryHome = 'tom_webwork_core/lib/src/agents/agent_tool_set.dart';

/// The GPL/AGPL dependencies that must stay on the Webwork side of the licence
/// boundary (D12 §8 check CI-3): the two upstream ones, and `tom_kdbx_store`,
/// the GPL-3 package over `kdbx` the extraction created.
const copyleftPackages = <String>{'kdbx', 'appflowy_editor', 'tom_kdbx_store'};

/// The workspace folders whose packages are BSD-3 shared homes (wave-1
/// reusable components C.1): none of them may depend on, or import, a copyleft
/// package or a Webwork one.
const sharedBsdTrees = <String>[
  'tom_ai/basics',
  'tom_ai/core',
  'tom_ai/devops',
];

/// The adapter symbols that may only exist inside `tom_webwork_forge`
/// (D12 §8 check CI-2).
const forgeAdapterSymbols = <String>{
  'ForgeWebworkEditor',
  'WebworkForgeModule',
};

/// The `@internal` write hand of [WebworkSection] — the setters that put a
/// value into a section field without emitting, stamping or capturing anything
/// (seam S8, D2 §2.3).
const sectionApplySetters = <String>{
  'applyOwner',
  'applyHeadline',
  'applyType',
  'applyCategories',
  'applyContent',
  'applyChildren',
  'applyModified',
  'applyPresentation',
  'applyTemplate',
};

/// The only two files permitted to name a member of [sectionApplySetters],
/// relative to `tom_webwork_core`.
///
/// `section.dart` declares them; `document.dart` is the mutation API and the
/// draft path — the one place that decides whether a write goes through the
/// owning document or onto a bare section. Two files, not one, because a draft
/// has no document to route through; two and not three, because a third would
/// be a second write path by definition.
const sectionApplyAllowList = <String>{
  'lib/src/model/section.dart',
  'lib/src/model/document.dart',
};

/// The document's `@internal` **non-recording** writes, each with the only
/// files permitted to name it, relative to `tom_webwork_core` (S8, D2 §2.3).
///
/// Every one of them changes the document and records nothing, so a call on a
/// document somebody is editing is an edit no undo reaches — the same hole the
/// apply-hand ban closes, one layer up. Each has a legitimate caller, and only
/// that one:
///
/// * the `adopt*` family is the **load** path — a store building a document
///   before anybody holds it — and `adoptSection` is also how the merge
///   assembles its result as a value;
/// * the `restore*` family is the body of an inverse, reached through
///   `WebworkMutation.undo`, so it belongs to `mutation.dart`;
/// * `applyMerged` is the merge applied to the open document, reached through
///   `webworkMergeInto`.
///
/// `document.dart` declares all of them and is on every list. A test builds a
/// document with `WebworkDocument.of` and writes through the mutation API —
/// the same rule the apply-hand ban puts on `test/` — with one named
/// exception: core's `test/support/section_fixtures.dart` restates a section
/// with a **pinned `modified` stamp** through the restore path, because a merge
/// or sync fixture describes a document as another device stored it and §8.3
/// orders on that stamp, which no mutation lets a caller choose. A test that
/// needs it imports that file; nothing else in `test/` may reach the path.
const nonRecordingWriteAllowList = <String, Set<String>>{
  'adoptSection': {
    'lib/src/model/document.dart',
    'lib/src/store/bundle_store.dart',
    'lib/src/kdbx/kdbx_store.dart',
    'lib/src/store/merge.dart',
    // The test that pins the refusal of an id the document already holds —
    // which no store and no merge can reach, so it is called directly.
    'test/woneqr34_d2_model_integrity_test.dart',
  },
  'adoptConflicts': {
    'lib/src/model/document.dart',
    'lib/src/store/bundle_store.dart',
    'lib/src/kdbx/kdbx_store.dart',
  },
  'adoptPreferences': {
    'lib/src/model/document.dart',
    'lib/src/kdbx/kdbx_store.dart',
  },
  'adoptPartLoadError': {
    'lib/src/model/document.dart',
    'lib/src/store/bundle_store.dart',
    'lib/src/kdbx/kdbx_store.dart',
  },
  'restoreSectionFields': {
    'lib/src/model/document.dart',
    'lib/src/model/mutation.dart',
    'test/support/section_fixtures.dart',
  },
  'restoreChildren': {
    'lib/src/model/document.dart',
    'lib/src/model/mutation.dart',
    'test/support/section_fixtures.dart',
  },
  'restorePreferenceGroup': {
    'lib/src/model/document.dart',
    'lib/src/model/mutation.dart',
  },
  'applyMerged': {'lib/src/model/document.dart', 'lib/src/store/merge.dart'},
};

// ---------------------------------------------------------------------------
// Primitives
// ---------------------------------------------------------------------------

final _directive = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''');

/// Every `import` / `export` URI in [source], directives only.
///
/// Comment-aware, and it stops at the first real declaration — a `dart:io`
/// named in a doc comment or a string literal is not a dependency, and a rule
/// that counted one would be unfixable without rewording prose.
///
/// It deliberately stops at the URI itself: `show` / `hide` clauses and the
/// trailing `as` alias are irrelevant to every question asked here, and a
/// stricter pattern that silently matched nothing would make each caller pass
/// for the wrong reason.
Iterable<String> directiveUris(String source) sync* {
  var inBlockComment = false;
  for (final rawLine in const LineSplitter().convert(source)) {
    var line = rawLine;
    if (inBlockComment) {
      final end = line.indexOf('*/');
      if (end < 0) continue;
      inBlockComment = false;
      line = line.substring(end + 2);
    }
    final blockStart = line.indexOf('/*');
    if (blockStart >= 0 && !line.substring(blockStart).contains('*/')) {
      inBlockComment = true;
      line = line.substring(0, blockStart);
    }
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('//')) continue;
    final match = _directive.firstMatch(line);
    if (match != null) {
      yield match.group(1)!;
      continue;
    }
    if (trimmed.startsWith('library') ||
        trimmed.startsWith('part') ||
        trimmed.startsWith('@')) {
      continue;
    }
    // The continuation lines of a directive. A conditional import puts its
    // alternative on a line of its own — `if (dart.library.io) 'x.dart'` — and
    // that alternative is linked on the platform it names, so it is a
    // dependency like any other. Treating the line as "the first declaration"
    // ended the scan there and dropped every directive after it.
    final conditional = _conditionalUri.firstMatch(trimmed);
    if (conditional != null) {
      yield conditional.group(1)!;
      continue;
    }
    if (_directiveContinuation.hasMatch(trimmed)) continue;
    return; // first real declaration — directives are done
  }
}

final _conditionalUri = RegExp(r"""^if\s*\([^)]*\)\s*['"]([^'"]+)['"]""");
final _directiveContinuation = RegExp(
  r'^(?:show|hide|as|deferred)\b|^[A-Za-z_$][\w$]*\s*[,;]',
);

/// The import closure of [entryPoint] **across the Webwork packages**: every
/// file reached, mapped to the URIs it names that the walk did not follow.
///
/// [importClosureOf] stops at its own package, which is the right question for
/// an entry point's own seams. This one answers the question a composition
/// root poses — *what does this build link?* — so a `package:tom_webwork_*`
/// URI is followed into the sibling package under [webworkRoot], and only
/// `dart:` URIs and packages outside the product are leaves.
Map<String, Set<String>> workspaceImportClosureOf(
  String entryPoint,
  String webworkRoot,
) {
  final closure = <String, Set<String>>{};
  final queue = <String>[p.normalize(p.absolute(entryPoint))];
  while (queue.isNotEmpty) {
    final file = queue.removeLast();
    if (closure.containsKey(file)) continue;
    final handle = File(file);
    if (!handle.existsSync()) continue;
    final leaves = <String>{};
    for (final uri in directiveUris(handle.readAsStringSync())) {
      if (uri.startsWith('package:tom_webwork_')) {
        final slash = uri.indexOf('/');
        final package = uri.substring('package:'.length, slash);
        queue.add(
          p.normalize(
            p.join(webworkRoot, package, 'lib', uri.substring(slash + 1)),
          ),
        );
      } else if (uri.startsWith('dart:') || uri.startsWith('package:')) {
        leaves.add(uri);
      } else if (!uri.contains(':')) {
        queue.add(p.normalize(p.join(p.dirname(file), uri)));
      }
    }
    closure[file] = leaves;
  }
  return closure;
}

/// The import closure of [entryPoint] **within its own package**: every file
/// reached, mapped to the `dart:` and `package:` URIs it directly names.
///
/// This is the one walk the whole audit is built on, and the reason it is here
/// rather than in a test: it had already been written three times — once for
/// the woneprp5 entry-point seams, once for the wonecodeprpb3 web-safety guard,
/// and once more for this audit — and three copies of a boundary check drift
/// exactly the way the boundaries they check do.
///
/// Traversal follows relative directives **and** self-referential
/// `package:<own package>/…` ones, so a barrel that imports itself by package
/// URI does not silently end the walk. Every other `package:` URI is a leaf:
/// what a package pulls in from outside itself is precisely the boundary in
/// question. A third-party package's own transitive `dart:io` is a dependency
/// decision rather than a slip, and is caught by a real compile instead.
Map<String, Set<String>> importClosureOf(String entryPoint) {
  final context = _PackageContext.of(entryPoint);
  final closure = <String, Set<String>>{};
  final queue = <String>[p.normalize(p.absolute(entryPoint))];
  while (queue.isNotEmpty) {
    final file = queue.removeLast();
    if (closure.containsKey(file)) continue;
    final handle = File(file);
    if (!handle.existsSync()) continue;
    final external = <String>{};
    for (final uri in directiveUris(handle.readAsStringSync())) {
      final selfPrefix = context == null ? null : 'package:${context.name}/';
      if (selfPrefix != null && uri.startsWith(selfPrefix)) {
        queue.add(
          p.normalize(
            p.join(context!.libDirectory, uri.substring(selfPrefix.length)),
          ),
        );
      } else if (uri.startsWith('dart:') || uri.startsWith('package:')) {
        external.add(uri);
      } else if (!uri.contains(':')) {
        queue.add(p.normalize(p.join(p.dirname(file), uri)));
      }
    }
    closure[file] = external;
  }
  return closure;
}

/// The union of [importClosureOf] — what [entryPoint] links, in one set.
Set<String> externalImportsOf(String entryPoint) =>
    importClosureOf(entryPoint).values.expand((uris) => uris).toSet();

/// The package a source file belongs to, found by the nearest `pubspec.yaml`.
class _PackageContext {
  const _PackageContext(this.name, this.root);

  final String name;
  final String root;

  String get libDirectory => p.join(root, 'lib');

  static _PackageContext? of(String file) {
    var dir = p.dirname(p.normalize(p.absolute(file)));
    while (true) {
      final pubspec = File(p.join(dir, 'pubspec.yaml'));
      if (pubspec.existsSync()) {
        final doc = loadYaml(pubspec.readAsStringSync());
        if (doc is YamlMap && doc['name'] != null) {
          return _PackageContext(doc['name'].toString(), dir);
        }
        return null;
      }
      final parent = p.dirname(dir);
      if (parent == dir) return null;
      dir = parent;
    }
  }
}

/// The package name of a `package:` URI (`package:kdbx/kdbx.dart` → `kdbx`).
String packageOf(String uri) => uri.substring('package:'.length).split('/')[0];

/// What [entryPoint] links, named the way a rule names it: a package name for
/// `package:` URIs, the bare library for `dart:` ones (`dart:io`).
///
/// The two live in one set because a seam rule does not care which kind of
/// boundary it is guarding — `dart:io` and `tom_github_api` are both "something
/// this entry point must not reach", and splitting them would mean two rule
/// fields that are always written together.
Set<String> reachableNamesOf(String entryPoint) => {
  for (final uri in externalImportsOf(entryPoint))
    uri.startsWith('dart:') ? uri.split('/')[0] : packageOf(uri),
};

/// Every `package:` import appearing anywhere under [directory], mapped to the
/// files that carry it.
///
/// Unlike [externalImportsOf] this walks files rather than the reachable
/// closure — which is the stricter question, and the one that matters for a
/// rule about what a *package* may touch. woneprp5 learnt the difference the
/// expensive way: a barrel walk only proves that nothing exported today
/// reaches the banned dependency, and says nothing about a file that is clean
/// by accident because no one has exported it yet.
Map<String, List<String>> packageImportsUnder(String directory) {
  final byPackage = <String, List<String>>{};
  final dir = Directory(directory);
  if (!dir.existsSync()) return byPackage;
  for (final entity in dir.listSync(recursive: true).whereType<File>()) {
    if (!entity.path.endsWith('.dart')) continue;
    for (final line in const LineSplitter().convert(
      entity.readAsStringSync(),
    )) {
      final match = _directive.firstMatch(line);
      if (match == null) continue;
      final uri = match.group(1)!;
      if (!uri.startsWith('package:')) continue;
      byPackage.putIfAbsent(packageOf(uri), () => []).add(entity.path);
    }
  }
  return byPackage;
}

/// A parsed `pubspec.yaml`: the package name plus every declared dependency,
/// across all three blocks.
class Pubspec {
  Pubspec._(
    this.name,
    this.directory,
    this.dependencies,
    this.pathDependencies,
    this.runtimeDependencies,
    this.sdkDependencies,
  );

  final String name;
  final String directory;

  /// Names declared under `dependencies`, `dev_dependencies` **and**
  /// `dependency_overrides`. D12 §8 names all three: an override is as much a
  /// licence edge as a dependency.
  final Set<String> dependencies;

  /// The subset declared with a `path:`, mapped to the absolute directory —
  /// the edges a transitive walk can actually follow without a resolved
  /// package graph.
  final Map<String, String> pathDependencies;

  /// Names declared under `dependencies` alone: the edges a package brings
  /// into somebody *else's* resolved graph. A hosted package's dev
  /// dependencies are never resolved for its consumers, so a walk through a
  /// hosted package follows only these.
  final Set<String> runtimeDependencies;

  /// The subset declared with an `sdk:` (`flutter`, `flutter_test`, …) —
  /// resolved by the SDK rather than by pub, and so never "unresolved".
  final Set<String> sdkDependencies;

  static Pubspec? read(String packageDir) {
    final file = File(p.join(packageDir, 'pubspec.yaml'));
    if (!file.existsSync()) return null;
    final doc = loadYaml(file.readAsStringSync());
    if (doc is! YamlMap) return null;
    final names = <String>{};
    final runtime = <String>{};
    final sdk = <String>{};
    final paths = <String, String>{};
    for (final block in const [
      'dependencies',
      'dev_dependencies',
      'dependency_overrides',
    ]) {
      final section = doc[block];
      if (section is! YamlMap) continue;
      for (final entry in section.entries) {
        final name = entry.key.toString();
        names.add(name);
        if (block == 'dependencies') runtime.add(name);
        final spec = entry.value;
        if (spec is YamlMap && spec['path'] != null) {
          paths[name] = p.normalize(
            p.join(packageDir, spec['path'].toString()),
          );
        }
        if (spec is YamlMap && spec['sdk'] != null) sdk.add(name);
      }
    }
    return Pubspec._(
      doc['name'].toString(),
      packageDir,
      names,
      paths,
      runtime,
      sdk,
    );
  }
}

/// Every package directory directly under [root] that carries a `pubspec.yaml`.
List<Pubspec> packagesIn(String root) {
  final dir = Directory(root);
  if (!dir.existsSync()) return const [];
  final found = <Pubspec>[];
  for (final entity in dir.listSync().whereType<Directory>()) {
    final pubspec = Pubspec.read(entity.path);
    if (pubspec != null) found.add(pubspec);
  }
  found.sort((a, b) => a.name.compareTo(b.name));
  return found;
}

// ---------------------------------------------------------------------------
// Seam 1 — entry-point confinement (arc §5, obligation S26)
// ---------------------------------------------------------------------------

/// What a single entry point may **not** reach.
class EntryPointRule {
  const EntryPointRule({
    required this.package,
    required this.entryPoint,
    required this.banned,
    this.bannedUris = const {},
    this.required = const {},
  });

  final String package;

  /// Path of the entry point relative to the package directory.
  final String entryPoint;

  /// Packages the closure must not contain.
  final Set<String> banned;

  /// Individual library URIs the closure must not contain, where the *package*
  /// is legitimate but one of its entry points is not.
  ///
  /// [banned] cannot express this, because it collapses a URI to its package
  /// name. `tom_forge_core` is the case that needed it: D2 §7 makes core reuse
  /// Forge's undo contract, so the package is a required dependency — but
  /// Forge's default barrel exports three libraries that import `dart:io`, and
  /// the closure walk stops at the package boundary, so the resulting web
  /// breakage would be invisible to the `dart:io` ban one line above.
  ///
  /// Nothing else would catch it either. dart2js **accepts** `dart:io`,
  /// linking web stubs that throw when called, so the breakage arrives as a
  /// runtime crash in a browser rather than a failed build. This check is the
  /// only place it surfaces early.
  final Set<String> bannedUris;

  /// Packages the closure **must** contain.
  ///
  /// This half is not decoration. Deleting the GitHub backend outright would
  /// satisfy every ban perfectly, so a rule that only bans is a rule that
  /// passes hardest when the feature is gone.
  final Set<String> required;
}

/// The declared entry-point confinements of the arc §5 table.
///
/// Core's default barrel is the operative one: it is the entry point every
/// consumer gets by writing the package name, so anything it reaches is
/// something the whole product links. `kdbx` is GPL and app-only, the GitHub
/// tier is network, and `dart:io` is what a web build cannot honour — the last
/// is why the web platform survives this audit rather than a compile. dart2js
/// links `dart:io` against stubs that throw when called, so the failure would
/// otherwise be a browser crash on a code path nobody exercised in CI.
const entryPointRules = <EntryPointRule>[
  EntryPointRule(
    package: 'tom_webwork_core',
    entryPoint: 'lib/tom_webwork_core.dart',
    banned: {
      'kdbx',
      'tom_github_api',
      'http',
      'tom_d4rt',
      'dcli',
      'flutter',
      'dart:io',
      // D3 §3.2's cipher is optional, so its implementation is too.
      'pointycastle',
    },
    bannedUris: {
      // D2 §7's reuse is the undo contract, not the Forge shell: the default
      // barrel exports `forge_file_system`, `memory_file_system` and
      // `gitignore_matcher`, all of which import `dart:io`. Only
      // `tom_forge_undo.dart` may be reached from here.
      'package:tom_forge_core/tom_forge_core.dart',
      // The structured diagnostics port is `tom_basics`' import-free
      // `diagnostics.dart`. Its barrel reaches `http` and its io entry point
      // `dart:io`, so only the port may be reached from here.
      'package:tom_basics/tom_basics.dart',
      'package:tom_basics/diagnostics_io.dart',
      // The storage port, media, cache and journal are tom_core_storage's
      // platform-neutral entry point; its local filesystem, browser, cipher
      // and GitHub halves are not for the default barrel.
      'package:tom_core_storage/io.dart',
      'package:tom_core_storage/web.dart',
      'package:tom_core_storage/cipher.dart',
      'package:tom_core_storage/github.dart',
      // The protected value is tom_crypto's own entry point; the barrel
      // brings the JWT and RSA libraries, which the default barrel has no use
      // for.
      'package:tom_crypto/tom_crypto.dart',
    },
  ),
  EntryPointRule(
    package: 'tom_webwork_core',
    entryPoint: 'lib/tom_webwork_kdbx.dart',
    banned: {'tom_github_api', 'http'},
    required: {'kdbx'},
  ),
  EntryPointRule(
    package: 'tom_webwork_core',
    entryPoint: 'lib/tom_webwork_github.dart',
    banned: {'kdbx'},
    required: {'tom_github_api'},
  ),
  EntryPointRule(
    package: 'tom_webwork_core',
    entryPoint: 'lib/tom_webwork_io.dart',
    banned: {'kdbx', 'tom_github_api'},
    required: {'dart:io'},
  ),
];

/// Checks every rule in [entryPointRules] against the tree at [webworkRoot].
List<SeamViolation> auditEntryPoints(String webworkRoot) {
  final violations = <SeamViolation>[];
  for (final rule in entryPointRules) {
    final file = p.join(webworkRoot, rule.package, rule.entryPoint);
    if (!File(file).existsSync()) {
      // A renamed or deleted entry point must fail here rather than pass by
      // having nothing to walk.
      violations.add(
        SeamViolation(
          'S26',
          '${rule.package}: declared entry point ${rule.entryPoint} does not '
              'exist — the rule cannot be checked, so it is a violation.',
        ),
      );
      continue;
    }
    final uris = externalImportsOf(file);
    for (final banned in rule.bannedUris) {
      if (uris.contains(banned)) {
        violations.add(
          SeamViolation(
            'S26',
            '${rule.package}/${rule.entryPoint} reaches "$banned". The package '
                'is permitted; that entry point of it is not.',
          ),
        );
      }
    }
    final names = reachableNamesOf(file);
    for (final banned in rule.banned) {
      if (names.contains(banned)) {
        violations.add(
          SeamViolation(
            'S26',
            '${rule.package}/${rule.entryPoint} reaches "$banned", which that '
                'entry point must not link.',
          ),
        );
      }
    }
    for (final needed in rule.required) {
      if (!names.contains(needed)) {
        violations.add(
          SeamViolation(
            'S26',
            '${rule.package}/${rule.entryPoint} no longer reaches "$needed" — '
                'the seam it exists to expose is gone, so the matching ban '
                'elsewhere now passes vacuously.',
          ),
        );
      }
    }
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 2 — content types depend on core, never on each other (arc §5)
// ---------------------------------------------------------------------------

/// Checks that no content-type package declares or imports another.
///
/// The §3.7 scope-aware renderer is why this rule needed a check: it dispatches
/// over every section type, so it belongs to none of them, but it was born in
/// `tom_webwork_documents` next to the first block that called it. Three
/// sibling content packages then imported a content-type package to draw an
/// embed — and each of them pulled `appflowy_editor` in to do it.
List<SeamViolation> auditContentTypeIndependence(String webworkRoot) {
  final violations = <SeamViolation>[];
  var checked = 0;
  for (final name in contentTypePackages) {
    final dir = p.join(webworkRoot, name);
    final pubspec = Pubspec.read(dir);
    if (pubspec == null) continue; // Not built yet — later waves add these.
    checked++;
    for (final other in contentTypePackages) {
      if (other == name) continue;
      if (pubspec.dependencies.contains(other)) {
        violations.add(
          SeamViolation(
            'ARC5-CT',
            '$name declares a dependency on $other; content types depend on '
                'tom_webwork_core, never on each other.',
          ),
        );
      }
      for (final sub in const ['lib', 'test']) {
        final importers = packageImportsUnder(p.join(dir, sub))[other];
        if (importers == null) continue;
        violations.add(
          SeamViolation(
            'ARC5-CT',
            '$name/$sub imports package:$other in '
                '${importers.toSet().map(p.basename).join(', ')}.',
          ),
        );
      }
    }
  }
  if (checked == 0) {
    violations.add(
      const SeamViolation(
        'ARC5-CT',
        'no content-type package was found — the rule cannot pass vacuously.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 3 — an interpreter is an implementation, never a contract (§5 rule 4)
// ---------------------------------------------------------------------------

/// Checks that `tom_d4rt` / `dcli` are reachable from at most one package, and
/// that the one package is [interpreterHostPackage].
///
/// `tom_webwork_scripts` is that package: it declares `tom_d4rt`,
/// `tom_d4rt_dcli` and `dcli`, and every other package — `tom_webwork_core`
/// included, which declares the `ScriptHost` and `FormulaEvaluationBackend`
/// ports — reaches an interpreter only through those ports. The seam is
/// non-vacuous on the real tree: removing the exemption below reports the
/// scripts package. The synthetic fixture in the test suite covers the other
/// direction, a second package that declares an interpreter.
List<SeamViolation> auditInterpreterConfinement(String webworkRoot) {
  final violations = <SeamViolation>[];
  for (final pubspec in packagesIn(webworkRoot)) {
    final offending =
        pubspec.dependencies.intersection(interpreterPackages).toList()..sort();
    if (offending.isEmpty) continue;
    if (pubspec.name == interpreterHostPackage) continue;
    violations.add(
      SeamViolation(
        'ARC5-R4',
        '${pubspec.name} declares ${offending.join(', ')}; only '
            '$interpreterHostPackage may depend on an interpreter. Everything '
            'else names the ScriptHost / FormulaEvaluationBackend port.',
      ),
    );
  }
  // The port declarer is held to the stricter, source-level form of the rule:
  // core must not so much as import the interpreter from a file no one exports.
  final coreImports = packageImportsUnder(
    p.join(webworkRoot, 'tom_webwork_core', 'lib'),
  );
  for (final banned in interpreterPackages) {
    final importers = coreImports[banned];
    if (importers == null) continue;
    violations.add(
      SeamViolation(
        'ARC5-R4',
        'tom_webwork_core imports package:$banned in '
            '${importers.toSet().map(p.basename).join(', ')}; core declares the '
            'port, it never reaches the interpreter.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam — one condition grammar, lowered in one place (S6)
// ---------------------------------------------------------------------------

/// The file that lowers the D8 §5.2 `match:` grammar onto the
/// `tom_core_query` evaluator, relative to the `app_webwork` root.
const conditionLoweringFile = 'tom_webwork_core/lib/src/model/board.dart';

/// S6: a condition is decided by one evaluator, reached through one grammar.
///
/// The evaluator — `TomPropertyQuery` over a property lookup — is
/// `tom_core_query`'s, and Webwork reaches it only through
/// `WebworkMatchCondition.lower` in [conditionLoweringFile]. So no other
/// `tom_webwork_*` library constructs a `TomPropertyQuery` or a
/// `TomQueryTerm`, and none declares a predicate of its own (a class extending
/// or implementing `TomPropertyPredicate`). A query built elsewhere is a second
/// reading of the grammar: the board, the indexes and a script would then
/// answer `due: this-week` differently. The rule is on construction and
/// declaration, so a consumer naming the types — taking a lowered query,
/// sorting with `TomPropertySorter` — is the design. Comments are stripped.
List<SeamViolation> auditConditionLowering(String webworkRoot) {
  final violations = <SeamViolation>[];
  final construction = RegExp(r'\b(TomPropertyQuery|TomQueryTerm)\s*\(');
  final predicate = RegExp(
    r'\bclass\s+(\w+)[^{]*\b(?:extends|implements|with)\b[^{]*'
    r'\bTomPropertyPredicate\b',
  );
  var lowered = false;
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final relative = p
          .relative(file.path, from: webworkRoot)
          .replaceAll(r'\', '/');
      final source = stripDartComments(file.readAsStringSync());
      if (relative == conditionLoweringFile) {
        lowered = construction.hasMatch(source);
        continue;
      }
      for (final match in construction.allMatches(source)) {
        violations.add(
          SeamViolation(
            'S6',
            '$relative constructs ${match.group(1)}. A condition is written '
                'in the D8 §5.2 grammar and lowered by '
                '`WebworkMatchCondition.lower`, so there is one reading of it.',
          ),
        );
      }
      for (final match in predicate.allMatches(source)) {
        violations.add(
          SeamViolation(
            'S6',
            '$relative declares ${match.group(1)}, a predicate of its own. '
                'The predicates are tom_core_query\'s; a facet the grammar '
                'lacks is added to the grammar.',
          ),
        );
      }
    }
  }
  if (!lowered) {
    violations.add(
      const SeamViolation(
        'S6',
        '$conditionLoweringFile builds no TomPropertyQuery — the lowering '
            'moved, so the rule confines nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam — the AI transports are reached through Webwork's wiring (AGENT-SDK)
// ---------------------------------------------------------------------------

/// The package that holds the Agent SDK transports, sessions and server
/// install (`tom_ai/core/tom_core_agent_sdk`).
const agentSdkPackage = 'tom_core_agent_sdk';

/// The Webwork package that configures [agentSdkPackage] for Webwork: the
/// tool-server name, the scrubbed environment, the workspace-candidate
/// mapping.
const agentSdkWiringPackage = 'tom_webwork_ai';

/// AGENT-SDK: only [agentSdkWiringPackage] and the composition roots declare
/// or import [agentSdkPackage].
///
/// The transports start processes, scan ports and read credentials, and the
/// D13 §2 provider port in `tom_core_llm` is what every other package talks
/// to. A shell or content package that named the transports would hold a
/// second route to the server beside the provider, and the S26 rule that the
/// shell names no AI implementation would stop at Webwork's own package while
/// the implementation sat one package further. Declarations are read from
/// `dependencies:` only — a test may drive a transport double — and imports
/// from `lib/`.
List<SeamViolation> auditAgentSdkConfinement(String webworkRoot) {
  final violations = <SeamViolation>[];
  const permitted = {agentSdkWiringPackage, ...compositionRootPackages};
  var wiringDeclares = false;
  for (final pubspec in packagesIn(webworkRoot)) {
    final declares = pubspec.runtimeDependencies.contains(agentSdkPackage);
    if (pubspec.name == agentSdkWiringPackage) wiringDeclares = declares;
    if (permitted.contains(pubspec.name)) continue;
    if (declares) {
      violations.add(
        SeamViolation(
          'AGENT-SDK',
          '${pubspec.name} declares $agentSdkPackage; only '
              '$agentSdkWiringPackage and a composition root reach the AI '
              'transports. Everything else talks to the tom_core_llm provider '
              'port.',
        ),
      );
    }
    final importers = packageImportsUnder(
      p.join(webworkRoot, pubspec.name, 'lib'),
    )[agentSdkPackage];
    if (importers != null) {
      violations.add(
        SeamViolation(
          'AGENT-SDK',
          '${pubspec.name}/lib imports package:$agentSdkPackage in '
              '${importers.toSet().map(p.basename).join(', ')}.',
        ),
      );
    }
  }
  if (!wiringDeclares) {
    violations.add(
      const SeamViolation(
        'AGENT-SDK',
        '$agentSdkWiringPackage does not declare $agentSdkPackage — the AI '
            'transports moved, so the rule confines nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 4 — the licence direction (D12 §8, quest constraint 3)
// ---------------------------------------------------------------------------

/// Every package named [prefix]`*` under [workspaceRoot], searched to a
/// shallow depth so a moved repository is found without walking the whole
/// workspace.
List<Pubspec> _prefixedPackagesIn(
  String workspaceRoot,
  String prefix, {
  int maxDepth = 3,
}) {
  final found = <Pubspec>[];
  void walk(Directory dir, int depth) {
    if (depth > maxDepth) return;
    List<FileSystemEntity> children;
    try {
      children = dir.listSync();
    } on FileSystemException {
      return;
    }
    for (final entity in children.whereType<Directory>()) {
      final name = p.basename(entity.path);
      if (name.startsWith('.') || name == 'node_modules') continue;
      if (name.startsWith(prefix)) {
        final pubspec = Pubspec.read(entity.path);
        if (pubspec != null) {
          found.add(pubspec);
          continue;
        }
      }
      walk(entity, depth + 1);
    }
  }

  walk(Directory(workspaceRoot), 0);
  found.sort((a, b) => a.name.compareTo(b.name));
  return found;
}

/// Every `tom_forge_*` package under [workspaceRoot].
List<Pubspec> forgePackagesIn(String workspaceRoot, {int maxDepth = 3}) =>
    _prefixedPackagesIn(workspaceRoot, 'tom_forge_', maxDepth: maxDepth);

/// Every **Forge root package**: each package directly inside a directory
/// that holds a `tom_forge_*` package — the Forge repository's root, whatever
/// its packages are called.
///
/// The Forge repository is BSD-3-Clause as a whole, not only its
/// `tom_forge_*`-named members: `tom_editors_shared`, `tom_md_editor`,
/// `tom_yaml_editor` and the rest ship in it and under its licence, and a
/// Webwork edge from any of them relicenses that package exactly as one from
/// `tom_forge_ui` would. Checking only the prefix left them unwatched (D12 §8,
/// woneqr50 item 5).
List<Pubspec> forgeRootPackagesIn(String workspaceRoot) {
  final repositories = {
    for (final pubspec in forgePackagesIn(workspaceRoot))
      p.dirname(pubspec.directory),
  };
  final byDirectory = <String, Pubspec>{
    for (final repository in repositories)
      for (final pubspec in packagesIn(repository)) pubspec.directory: pubspec,
  };
  return byDirectory.values.toList()..sort((a, b) => a.name.compareTo(b.name));
}

/// Package name → its root directory in the graph `pub get` resolved for the
/// package at [packageDir], read from `.dart_tool/package_config.json`. Null
/// when the package has not been resolved.
///
/// This is how D12-CI-3 follows **hosted** dependencies: a pubspec names a
/// hosted package by version constraint only, and only the resolution says
/// which copy — in the pub cache — is the one a build links, so it is that
/// copy's pubspec the walk reads.
Map<String, String>? resolvedPackagesOf(String packageDir) {
  final config = File(p.join(packageDir, '.dart_tool', 'package_config.json'));
  if (!config.existsSync()) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(config.readAsStringSync());
  } on FormatException {
    return null;
  }
  if (decoded is! Map || decoded['packages'] is! List) return null;
  final base = Uri.file(config.path);
  return {
    for (final entry in decoded['packages'] as List)
      if (entry is Map && entry['name'] is String && entry['rootUri'] is String)
        entry['name'] as String: p.normalize(
          base.resolve(entry['rootUri'] as String).toFilePath(),
        ),
  };
}

/// D12 §8 checks CI-1, CI-2 and CI-3, in one pass over the Forge packages.
///
/// This is the one seam that is a licence boundary rather than an architectural
/// preference: Forge is BSD-3-Clause and every `tom_webwork_*` package is
/// GPL/AGPL, so a single edge in the wrong direction relicenses Forge. It is
/// therefore also the one that fails when it finds **nothing** to check — a
/// silent pass on a missing checkout is exactly how a licence guard stops
/// guarding.
///
/// - **CI-1** walks every Forge root package ([forgeRootPackagesIn]), not only
///   the `tom_forge_*`-named ones.
/// - **CI-2** holds both halves of "only inside `tom_webwork_forge`": no Forge
///   package and no other Webwork package declares an adapter symbol, **and**
///   `tom_webwork_forge` declares every one — a rule that only bans passes
///   hardest when the adapter is gone.
/// - **CI-3** follows path dependencies as declared and hosted ones through
///   each root's resolved graph ([resolvedPackagesOf]); a root with hosted
///   dependencies and no resolution cannot be verified, which is a failure.
List<SeamViolation> auditLicenceDirection(String workspaceRoot) {
  final violations = <SeamViolation>[];
  final forge = forgeRootPackagesIn(workspaceRoot);
  if (forge.isEmpty) {
    return [
      SeamViolation(
        'D12-CI-1',
        'no tom_forge_* package found under $workspaceRoot; the licence '
            'direction cannot be verified, and an unverified licence boundary '
            'is a failure, not a skip.',
      ),
    ];
  }
  final pubspecs = <String, Pubspec?>{};
  for (final pubspec in forge) {
    // CI-1 — no declared Forge → Webwork edge, in any of the three blocks.
    for (final dependency in pubspec.dependencies) {
      if (dependency.startsWith('tom_webwork_')) {
        violations.add(
          SeamViolation(
            'D12-CI-1',
            '${pubspec.name} declares $dependency. Every tom_webwork_* package '
                'is GPL/AGPL; Forge is BSD-3-Clause. The arrow runs '
                'Webwork -> Forge only.',
          ),
        );
      }
    }
    // CI-1 (source form) — a declared edge is the usual way in, but an import
    // without a declaration is the same licence fact and a resolvable build.
    final imports = packageImportsUnder(p.join(pubspec.directory, 'lib'));
    for (final imported in imports.keys) {
      if (imported.startsWith('tom_webwork_')) {
        violations.add(
          SeamViolation(
            'D12-CI-1',
            '${pubspec.name}/lib imports package:$imported in '
                '${imports[imported]!.toSet().map(p.basename).join(', ')}.',
          ),
        );
      }
    }
    // CI-2 — no Forge package declares an adapter symbol.
    for (final symbol in _declaredSymbolsUnder(
      p.join(pubspec.directory, 'lib'),
    ).intersection(forgeAdapterSymbols)) {
      violations.add(
        SeamViolation(
          'D12-CI-2',
          '${pubspec.name} declares $symbol; the Webwork adapter lives in '
              'tom_webwork_forge, on the Webwork side of the boundary.',
        ),
      );
    }
    // CI-3 — neither copyleft dependency is transitively reachable, through
    // path dependencies or hosted ones.
    final reach = _copyleftReachableFrom(pubspec, pubspecs);
    for (final entry in reach.reached.entries) {
      violations.add(
        SeamViolation(
          'D12-CI-3',
          '${pubspec.name} transitively reaches ${entry.key} via '
              '${entry.value.join(' -> ')}.',
        ),
      );
    }
    if (reach.unresolved.isNotEmpty) {
      violations.add(
        SeamViolation(
          'D12-CI-3',
          '${pubspec.name} has not been resolved (no .dart_tool/'
              'package_config.json), so its hosted dependencies '
              '${(reach.unresolved.toList()..sort()).join(', ')} cannot be '
              'followed. Run `pub get` in ${pubspec.directory}; an unfollowed '
              'dependency is an unverified licence boundary.',
        ),
      );
    }
  }
  violations.addAll(_auditAdapterPlacement(workspaceRoot));
  violations.addAll(auditSharedBsdPackages(workspaceRoot));
  return violations;
}

/// The licence direction for the shared BSD-3 packages under [sharedBsdTrees]:
/// no pubspec there names a copyleft package or a `tom_webwork_*` one, and no
/// library under a package's `lib/` imports one. `tom_kdbx_store` is GPL-3
/// because it imports `kdbx`; a BSD package that used it would be GPL-3 too.
///
/// It fails when it finds no package to check, for the reason the Forge half
/// does: a silent pass on a missing checkout is how a licence guard stops
/// guarding.
List<SeamViolation> auditSharedBsdPackages(String workspaceRoot) {
  bool banned(String name) =>
      copyleftPackages.contains(name) || name.startsWith('tom_webwork_');
  final violations = <SeamViolation>[];
  var checked = 0;
  for (final tree in sharedBsdTrees) {
    final root = p.join(workspaceRoot, tree);
    if (!Directory(root).existsSync()) continue;
    for (final pubspec in packagesIn(root)) {
      checked++;
      for (final dependency in pubspec.dependencies) {
        if (!banned(dependency)) continue;
        violations.add(
          SeamViolation(
            'D12-BSD',
            '$tree: ${pubspec.name} declares $dependency, which is GPL/AGPL; '
                'a shared BSD-3 package never depends on it.',
          ),
        );
      }
      final imports = packageImportsUnder(p.join(pubspec.directory, 'lib'));
      for (final imported in imports.keys.where(banned)) {
        violations.add(
          SeamViolation(
            'D12-BSD',
            '$tree: ${pubspec.name}/lib imports package:$imported in '
                '${imports[imported]!.toSet().map(p.basename).join(', ')}.',
          ),
        );
      }
    }
  }
  if (checked == 0) {
    violations.add(
      SeamViolation(
        'D12-BSD',
        'no shared BSD package found under ${sharedBsdTrees.join(', ')} — the '
            'walk found nothing, so it proved nothing.',
      ),
    );
  }
  return violations;
}

/// CI-2's Webwork half: `tom_webwork_forge` declares every adapter symbol,
/// and no other `tom_webwork_*` package declares one.
List<SeamViolation> _auditAdapterPlacement(String workspaceRoot) {
  final violations = <SeamViolation>[];
  final webwork = _prefixedPackagesIn(workspaceRoot, 'tom_webwork_');
  final adapter = webwork.where((w) => w.name == 'tom_webwork_forge').toList();
  if (adapter.isEmpty) {
    return [
      SeamViolation(
        'D12-CI-2',
        'no tom_webwork_forge package found under $workspaceRoot, so '
            '${(forgeAdapterSymbols.toList()..sort()).join(' and ')} are '
            'declared nowhere the adapter placement allows.',
      ),
    ];
  }
  final declared = _declaredSymbolsUnder(
    p.join(adapter.single.directory, 'lib'),
  );
  for (final symbol in (forgeAdapterSymbols.toList()..sort())) {
    if (!declared.contains(symbol)) {
      violations.add(
        SeamViolation(
          'D12-CI-2',
          'tom_webwork_forge does not declare $symbol; the adapter must exist, '
              'and exist there.',
        ),
      );
    }
  }
  for (final pubspec in webwork) {
    if (pubspec.name == 'tom_webwork_forge') continue;
    for (final symbol in _declaredSymbolsUnder(
      p.join(pubspec.directory, 'lib'),
    ).intersection(forgeAdapterSymbols)) {
      violations.add(
        SeamViolation(
          'D12-CI-2',
          '${pubspec.name} declares $symbol; the adapter is declared in '
              'tom_webwork_forge and nowhere else.',
        ),
      );
    }
  }
  return violations;
}

Set<String> _declaredSymbolsUnder(String directory) {
  final declaration = RegExp(
    r'^\s*(?:abstract\s+|base\s+|final\s+|sealed\s+|mixin\s+)*'
    r'(?:class|mixin|enum|extension|typedef)\s+(\w+)',
  );
  final symbols = <String>{};
  final dir = Directory(directory);
  if (!dir.existsSync()) return symbols;
  for (final entity in dir.listSync(recursive: true).whereType<File>()) {
    if (!entity.path.endsWith('.dart')) continue;
    for (final line in const LineSplitter().convert(
      entity.readAsStringSync(),
    )) {
      final match = declaration.firstMatch(line);
      if (match != null) symbols.add(match.group(1)!);
    }
  }
  return symbols;
}

/// The copyleft packages [root] reaches — each with the dependency chain that
/// reaches it — and the hosted dependencies the walk could not follow
/// because [root] was never resolved.
///
/// [root] and every path package are followed through all three declared
/// blocks, as before; a hosted package through its runtime `dependencies`
/// only, read from the copy [root]'s resolution names. [pubspecs] caches the
/// reads across roots, which share most of their graph.
({Map<String, List<String>> reached, Set<String> unresolved})
_copyleftReachableFrom(Pubspec root, Map<String, Pubspec?> pubspecs) {
  final reached = <String, List<String>>{};
  final unresolved = <String>{};
  final resolved = resolvedPackagesOf(root.directory);
  final seen = <String>{};
  void walk(Pubspec node, List<String> chain, {required bool declared}) {
    if (!seen.add(node.directory)) return;
    final edges = declared ? node.dependencies : node.runtimeDependencies;
    for (final dependency in edges) {
      if (copyleftPackages.contains(dependency)) {
        reached.putIfAbsent(dependency, () => [...chain, node.name]);
        continue;
      }
      final path = node.pathDependencies[dependency];
      final directory = path ?? resolved?[dependency];
      if (directory == null) {
        // Unresolved: an SDK package answers for itself, and a name missing
        // from a resolution that exists is a dev dependency of a non-root
        // package — never part of the graph.
        if (resolved == null && !node.sdkDependencies.contains(dependency)) {
          unresolved.add(dependency);
        }
        continue;
      }
      final next = pubspecs.putIfAbsent(
        directory,
        () => Pubspec.read(directory),
      );
      if (next != null) {
        walk(next, [...chain, node.name], declared: path != null);
      }
    }
  }

  walk(root, const [], declared: true);
  return (reached: reached, unresolved: unresolved);
}

// ---------------------------------------------------------------------------
// Seam 5 — one write path (obligation S8, D2 §2.3)
// ---------------------------------------------------------------------------

/// Checks that nothing outside [sectionApplyAllowList] names a member of
/// [sectionApplySetters].
///
/// **Why this is not left to `@internal`.** `package:meta`'s `@internal` warns
/// at *package* granularity, so it says nothing at all about the eleven other
/// files inside `tom_webwork_core` that used to write a section field directly —
/// which is exactly where the second write path grew. It is also only a lint:
/// a downstream package that writes `section.applyContent = …` gets an info,
/// and the build succeeds.
///
/// The rule is a whole-tree text search rather than an import check, because
/// the boundary being guarded is not "who depends on what" but "who performs a
/// write". A file that reaches the setter has crossed the seam whether or not
/// it declared anything to get there.
///
/// Like the licence seam it fails on finding **nothing**, and it does so
/// **per setter**: a hand in which one member has been renamed away leaves the
/// ban on that member satisfied by a tree in which it is entirely unguarded.
/// Checking the list wholesale would notice only a total rename.
List<SeamViolation> auditWritePath(String webworkRoot) {
  final violations = <SeamViolation>[
    ..._auditInverseConstruction(webworkRoot),
    ..._auditNonRecordingWrites(webworkRoot),
  ];
  final use = RegExp(r'\.(' + sectionApplySetters.join('|') + r')\b');
  final allowed = {
    for (final relative in sectionApplyAllowList)
      p.normalize(p.join(webworkRoot, 'tom_webwork_core', relative)),
  };

  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    for (final sub in const ['lib', 'test', 'tool', 'example']) {
      final dir = Directory(p.join(pubspec.directory, sub));
      if (!dir.existsSync()) continue;
      for (final file in dir.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final path = p.normalize(file.path);
        if (allowed.contains(path)) continue;
        final offenders = <String>{};
        var lineNumber = 0;
        for (final line in const LineSplitter().convert(
          file.readAsStringSync(),
        )) {
          lineNumber++;
          // A doc comment naming the setter is documentation, not a write —
          // and the mutation API's own prose has to be able to name what it
          // wraps.
          if (line.trimLeft().startsWith('//')) continue;
          final match = use.firstMatch(line);
          if (match != null) offenders.add('$lineNumber: ${match.group(1)}');
        }
        if (offenders.isEmpty) continue;
        violations.add(
          SeamViolation(
            'S8',
            '${pubspec.name}/${p.relative(path, from: pubspec.directory)} writes '
                'a section field directly (${offenders.join(', ')}). Every write '
                'goes through the D2 §2.3 mutation API, which is what makes the '
                '§8.2 event, the `modified` stamp and the §7 inverse properties '
                'of the write rather than of each call site.',
          ),
        );
      }
    }
  }

  // Anti-vacuity: the declarer still declares the whole hand. `applyOwner` is
  // a method and the rest are setters, so both forms are accepted — the fact
  // being checked is "this name still exists here", not how it is spelled.
  final declarer = File(
    p.join(webworkRoot, 'tom_webwork_core', 'lib/src/model/section.dart'),
  );
  final source = declarer.existsSync() ? declarer.readAsStringSync() : '';
  for (final setter in sectionApplySetters) {
    if (RegExp('(?:set|void)\\s+$setter\\s*\\(').hasMatch(source)) continue;
    violations.add(
      SeamViolation(
        'S8',
        'section.dart no longer declares "$setter"; the write hand has been '
            'renamed or removed, so the ban above now passes vacuously.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 6 — one reversal path (obligation S8, D2 §7)
// ---------------------------------------------------------------------------

/// Checks that no `tom_webwork_*` type declares a callback that hands a
/// [WebworkMutation] out.
///
/// **The companion to [auditWritePath], and it guards the other half of the
/// same property.** S8 makes the document the only thing that *writes*; D2 §7
/// makes its `recorder` the only thing that *keeps* what a write reversed. The
/// two are one rule seen from two ends, and between `woneprpb3` and
/// `woneprpc8` the second end was open: six editors each declared an `onEdit`
/// sink carrying the inverse of every write, so an inverse the document had
/// already recorded was also handed to a caller. No production host supplied
/// one, which is why nothing failed — and is exactly why a guard is worth
/// having, because the defect that arrangement *did* produce was invisible:
/// the board's two-body drop assembled a group nobody could see while its two
/// writes reached the undo stack as two separate entries.
///
/// The rule is stated as "no declaration", not "no use", because a sink is
/// only a second path once something can be bound to it. A file that *applies*
/// an inverse (`mutation.undo(document)`) is performing a §2.3 write like any
/// other and is not what this looks for.
///
/// `tom_webwork_core/lib/src/model/` is exempt: `WebworkMutationRecorder`,
/// `WebworkMutationGroup` and the undo stack are the mechanism, and a rule
/// that forbade the mechanism from naming its own shape would forbid it from
/// existing.
List<SeamViolation> auditReversalPath(String webworkRoot) {
  final violations = <SeamViolation>[];
  // A declaration, not a call: `Function(WebworkMutation` as a *type* — the
  // shape of a sink — rather than an argument that happens to be one.
  final sink = RegExp(r'\bFunction\s*\(\s*WebworkMutation\w*\s');
  final exempt = p.normalize(
    p.join(webworkRoot, 'tom_webwork_core', 'lib', 'src', 'model'),
  );

  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final path = p.normalize(file.path);
      if (p.isWithin(exempt, path)) continue;
      final stripped = stripDartComments(file.readAsStringSync());
      var lineNumber = 0;
      final offenders = <String>[];
      for (final line in const LineSplitter().convert(stripped)) {
        lineNumber++;
        if (sink.hasMatch(line)) offenders.add('$lineNumber');
      }
      if (offenders.isEmpty) continue;
      violations.add(
        SeamViolation(
          'S8-R',
          '${pubspec.name}/${p.relative(path, from: pubspec.directory)} declares '
              'a callback that hands a mutation out (line(s) '
              '${offenders.join(', ')}). The inverse of a §2.3 write reaches the '
              "document's recorder on its own; a second handle on the same "
              'reversal is the parallel bookkeeping D2 §7 assigns to one place. '
              'A gesture spanning two writes needs a *group* on the document, '
              'not a collector in the caller.',
        ),
      );
    }
  }

  // Anti-vacuity: the one legitimate receiver still exists and still takes a
  // mutation. Without this, deleting the recorder would make the ban above
  // pass over a tree in which nothing records at all.
  final declarer = File(
    p.join(webworkRoot, 'tom_webwork_core', 'lib/src/model/mutation.dart'),
  );
  final source = declarer.existsSync()
      ? stripDartComments(declarer.readAsStringSync())
      : '';
  if (!RegExp(
        r'abstract\s+interface\s+class\s+WebworkMutationRecorder',
      ).hasMatch(source) ||
      !RegExp(r'void\s+record\s*\(\s*WebworkMutation\s').hasMatch(source)) {
    violations.add(
      SeamViolation(
        'S8-R',
        'mutation.dart no longer declares WebworkMutationRecorder.record(...); '
            'the one legitimate receiver has been renamed or removed, so the ban '
            'above now passes vacuously.',
      ),
    );
  }
  return violations;
}

/// S8 one layer up from the apply-hand: **only the load path, the merge and
/// the inverses call a write that records nothing** ([nonRecordingWriteAllowList]).
///
/// The apply-hand ban keeps the section *fields* behind the document. These
/// members are the document's own, and each writes without an event of origin
/// `user`, without a §7 inverse, or without setting `dirty` — correct for a
/// store reading a container nobody holds yet, for the body of an undo, and
/// for a merge applied as one group, and a silent second write path anywhere
/// else. `@internal` covers a downstream `lib/` only as an info, and core's own
/// files and tests not at all, so the rule is checked here, over `lib/`,
/// `test/`, `tool/` and `example/` alike, as the setter ban is.
///
/// Two more facts are checked because the same hole has a second shape:
///
/// * `WebworkOpenDocument.document` is **final**. A merge that replaced the
///   handle's document instead of editing it was a write on no change stream
///   at all; a reassignable field is the invitation to do it again.
/// * Anti-vacuity, gated on `document.dart` existing (as the inverse ban's
///   is): each member is still declared there and still `@internal`, so a
///   rename cannot leave the ban passing over nothing.
List<SeamViolation> _auditNonRecordingWrites(String webworkRoot) {
  final violations = <SeamViolation>[];
  final core = p.join(webworkRoot, 'tom_webwork_core');
  // A reference, not only a call: a tear-off (`final adopt = doc.adopt…;`)
  // hands the same write out without a parenthesis in sight.
  final use = RegExp(
    r'\.(' + nonRecordingWriteAllowList.keys.join('|') + r')\b',
  );

  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    for (final sub in const ['lib', 'test', 'tool', 'example']) {
      final dir = Directory(p.join(pubspec.directory, sub));
      if (!dir.existsSync()) continue;
      for (final file in dir.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final path = p.normalize(file.path);
        final offenders = <String>[];
        var lineNumber = 0;
        for (final line in const LineSplitter().convert(
          stripDartComments(file.readAsStringSync()),
        )) {
          lineNumber++;
          for (final match in use.allMatches(line)) {
            final member = match.group(1)!;
            final allowed = {
              for (final relative in nonRecordingWriteAllowList[member]!)
                p.normalize(p.join(core, relative)),
            };
            if (!allowed.contains(path)) offenders.add('$lineNumber: $member');
          }
        }
        if (offenders.isEmpty) continue;
        violations.add(
          SeamViolation(
            'S8',
            '${pubspec.name}/${p.relative(path, from: pubspec.directory)} calls '
                'a write that records nothing (${offenders.join(', ')}). Those '
                'are the load path, the merge and the body of an undo; anything '
                'else builds a document with WebworkDocument.of or writes through '
                'the D2 §2.3 mutation API, so the write emits, dirties and can '
                'be undone.',
          ),
        );
      }
    }
  }

  final store = File(p.join(core, 'lib/src/storage/document_store.dart'));
  if (store.existsSync()) {
    final source = stripDartComments(store.readAsStringSync());
    final handle = RegExp(
      r'class\s+WebworkOpenDocument\b[^{]*\{([\s\S]*?)\n\}',
    ).firstMatch(source);
    final body = handle?.group(1) ?? '';
    if (!RegExp(r'\bfinal\s+WebworkDocument\s+document\s*;').hasMatch(body)) {
      violations.add(
        const SeamViolation(
          'S8',
          'WebworkOpenDocument.document is not a final field. A merge edits the '
              'open document in place (D2 §7, webworkMergeInto); a handle whose document '
              'can be swapped is a write on no change stream.',
        ),
      );
    }
  }

  final api = File(p.join(core, 'lib/src/model/document.dart'));
  if (!api.existsSync()) return violations;
  final source = stripDartComments(api.readAsStringSync());
  for (final member in nonRecordingWriteAllowList.keys) {
    if (RegExp('@internal\\s+[\\w<>?, ]*\\b$member\\s*\\(').hasMatch(source)) {
      continue;
    }
    violations.add(
      SeamViolation(
        'S8',
        'document.dart no longer declares "$member" as @internal; the member has '
            'been renamed, removed or published, so the ban on it now passes '
            'vacuously or guards a public door.',
      ),
    );
  }
  return violations;
}

/// S8's other half: **the document computes inverses, and nothing else mints
/// one.**
///
/// The apply-hand ban above keeps a section's *fields* behind the §2.3 API. This
/// keeps the §7 *inverse* behind it too, and the two are one property seen from
/// either end — a mutation constructed outside `document.dart` is an undo entry
/// for a write that API never performed.
///
/// It is not hypothetical. `WebworkTodoIndex` synthesised a
/// `WebworkSectionEdit.capture` for the no-op case until `woneprpc19`, purely to
/// satisfy a non-null return type, and the object it produced described a write
/// nobody made. Removing it is the kind of fix that quietly comes back, because
/// the next non-null return type wants the same shortcut.
///
/// Scoped to `lib/` and `example/`, unlike the setter ban, which also covers
/// `test/`. A test that constructs a mutation is testing the mutation type,
/// which is a legitimate thing to do and is what `woneprpb4` does; a *library*
/// that constructs one is asserting an inverse the recorder never saw, and an
/// *example* that does is teaching the reader to. `tool/` stays out — it is
/// build machinery rather than product code, and it is where this audit itself
/// lives.
List<SeamViolation> _auditInverseConstruction(String webworkRoot) {
  final violations = <SeamViolation>[];
  // Named construction (`WebworkSectionEdit.capture(`) and bare construction
  // (`WebworkSectionEdit(`) alike, for every variant the sealed family has.
  final construction = RegExp(
    r'\bWebwork(?:SectionEdit|SectionAdded|SectionRemoved|'
    r'ChildrenEdit|PreferencesEdit|ConflictEdit|MutationGroup)\s*(?:\.\w+\s*)?\(',
  );
  final declarer = p.normalize(
    p.join(webworkRoot, 'tom_webwork_core', 'lib/src/model/mutation.dart'),
  );
  final api = p.normalize(
    p.join(webworkRoot, 'tom_webwork_core', 'lib/src/model/document.dart'),
  );

  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    for (final scope in const ['lib', 'example']) {
      final dir = Directory(p.join(pubspec.directory, scope));
      if (!dir.existsSync()) continue;
      for (final file in dir.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final path = p.normalize(file.path);
        if (path == declarer || path == api) continue;
        final offenders = <String>[];
        var lineNumber = 0;
        for (final line in const LineSplitter().convert(
          stripDartComments(file.readAsStringSync()),
        )) {
          lineNumber++;
          if (construction.hasMatch(line)) offenders.add('$lineNumber');
        }
        if (offenders.isEmpty) continue;
        violations.add(
          SeamViolation(
            'S8',
            '${pubspec.name}/${p.relative(path, from: pubspec.directory)} '
                'constructs a WebworkMutation (line(s) ${offenders.join(', ')}). '
                'The §2.3 API computes the inverse of a write at the moment it '
                'has the information; one minted anywhere else is an undo entry '
                'for a write the document never performed. A call that changed '
                'nothing returns **null** — pass that on rather than '
                'synthesising an edge to fill a non-null return type.',
          ),
        );
      }
    }
  }

  // Anti-vacuity: the API still mints them, so the ban is over a tree in which
  // construction is a thing that happens. A renamed family would otherwise
  // leave this passing perfectly over code it no longer reads.
  //
  // Gated on the file existing, and that is not a convenience. The two ways
  // this could go quiet are not alike. A *renamed family* is silent — nothing
  // else notices — so it needs the guard. A *moved* mutation API is loud
  // without one: whichever file hosts it next is not on the exemption list, so
  // it trips the ban above on its first line. Firing here as well would only
  // mean that every fixture exercising the ban had to carry a document.dart it
  // has no use for.
  if (!File(api).existsSync()) return violations;
  final source = stripDartComments(File(api).readAsStringSync());
  if (!construction.hasMatch(source)) {
    violations.add(
      SeamViolation(
        'S8',
        'document.dart constructs no WebworkMutation at all; the inverse family '
            'has been renamed or the mutation API has moved, so the ban above '
            'now passes vacuously.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 6 — a preference is not a sandbox (D32 §4.3.2, D-D32-5)
// ---------------------------------------------------------------------------

/// Words that claim a script was *prevented* from doing something.
///
/// D-D32-5: withholding `dcliBridges` removes an ergonomic path, not a
/// capability — a script under any resolved set still reaches `dart:io`. So
/// every word here would name a mechanism that does not exist, and a user shown
/// one would draw a security conclusion the product cannot support.
///
/// Matched case-insensitively, and matched on the stem so that the inflections
/// come free: `sandbox` covers `sandboxed` and `Sandboxing`.
const containmentVocabulary = <String>{
  'sandbox',
  'restrict',
  'contained',
  'containment',
  'confine',
  'prohibit',
};

/// The one file where the product MUST say, plainly, that a script is not
/// contained: the D35 §5.4 residual-risk statement.
///
/// D32 §4.3.2 forbids describing a *preference* as containing a script; D35
/// §5.4 requires the product to say the opposite of that claim in so many
/// words. The two rules meet here, so the meeting is written down rather than
/// left to where the file happens to live: this file is never scanned for the
/// ban, and the audit instead **requires** it to keep saying the plain words
/// ([residualRiskPhrases]) — a softened statement fails as surely as a
/// boastful one elsewhere.
const residualRiskHolder =
    'tom_webwork_core/lib/src/agents/agent_invocation.dart';

/// What the §5.4 statement must go on saying.
const residualRiskPhrases = <String>[
  'unsandboxed code running with your full',
  'not backed by',
  'containment',
  'deliberately not a guarantee',
];

/// Files exempt from the scripting-path discovery, because they are about
/// scripting without saying so in their path.
const framingScopeExtras = <String>{
  'tom_webwork_core/lib/src/model/preferences.dart',
};

/// [source] with comments removed and line breaks preserved.
///
/// The distinction between prose and product is the whole rule here. Every
/// legitimate use of [containmentVocabulary] in this tree is an explanation of
/// why the mechanism is *not* containment — the seam names above talk about
/// confining *packages*, and the D32 doc comments quote the banned words in
/// order to ban them. A scan that could not tell a doc comment from a message
/// would be unfixable without rewording the design notes that justify it.
///
/// The scanner tracks string literals rather than cutting at the first `//`,
/// because `'https://…'` is not a comment.
String stripDartComments(String source) {
  final out = StringBuffer();
  var i = 0;
  while (i < source.length) {
    final c = source[i];

    if (c == '/' && i + 1 < source.length) {
      final next = source[i + 1];
      if (next == '/') {
        while (i < source.length && source[i] != '\n') {
          i++;
        }
        continue;
      }
      if (next == '*') {
        i += 2;
        while (i < source.length &&
            !(source[i] == '*' &&
                i + 1 < source.length &&
                source[i + 1] == '/')) {
          // Newlines survive, so a violation's line number still points at the
          // line it is on.
          if (source[i] == '\n') out.write('\n');
          i++;
        }
        i += 2;
        continue;
      }
    }

    if (c == "'" || c == '"') {
      final triple = source.startsWith(c * 3, i);
      final terminator = triple ? c * 3 : c;
      // A raw string has no escapes, so a trailing backslash must not swallow
      // its closing quote.
      final raw = i > 0 && (source[i - 1] == 'r' || source[i - 1] == 'R');
      out.write(terminator);
      i += terminator.length;
      while (i < source.length && !source.startsWith(terminator, i)) {
        if (!raw && source[i] == r'\' && i + 1 < source.length) {
          out.write(source[i]);
          i++;
        }
        out.write(source[i]);
        i++;
      }
      if (i < source.length) {
        out.write(terminator);
        i += terminator.length;
      }
      continue;
    }

    out.write(c);
    i++;
  }
  return out.toString();
}

/// Checks that no scripting **code or string** describes a preference as
/// containment (D32 §4.3.2, D-D32-5).
///
/// Scoped to the scripting surface rather than the whole product, because the
/// rule is about scripts: "restricted" is a perfectly good word for a password
/// field, and a product-wide ban would make an unrelated feature's honest
/// sentence a seam failure. The scope is *discovered* — any `.dart` file under
/// a `tom_webwork_*` package's `lib/` with `script` in its path — so a new
/// scripting surface is covered by existing, not by remembering to list it.
///
/// This subsumes the W9-19 file list that used to live in the core test suite.
/// It lives here for the reason every other seam does: it now spans four
/// packages, and a banned-word list that exists in two places is two lists.
List<SeamViolation> auditFramingVocabulary(String webworkRoot) {
  final violations = <SeamViolation>[];
  final files = <String>[];

  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      if (!p.relative(file.path, from: lib.path).contains('script')) continue;
      files.add(p.normalize(file.path));
    }
  }
  for (final extra in framingScopeExtras) {
    final file = p.normalize(p.join(webworkRoot, extra));
    if (File(file).existsSync()) files.add(file);
  }
  files.sort();

  final holder = p.normalize(p.join(webworkRoot, residualRiskHolder));
  for (final path in files) {
    if (path == holder) continue;
    final stripped = stripDartComments(File(path).readAsStringSync());
    var lineNumber = 0;
    for (final line in const LineSplitter().convert(stripped)) {
      lineNumber++;
      for (final banned in containmentVocabulary) {
        // "not a sandbox" is the one legitimate use — it denies the claim
        // rather than making it.
        if (RegExp(
          '(?<!not a )(?<!not )$banned',
          caseSensitive: false,
        ).hasMatch(line)) {
          violations.add(
            SeamViolation(
              'D32-4.3.2',
              '${p.relative(path, from: webworkRoot)}:$lineNumber claims '
                  'containment via "$banned". A preference set is not a sandbox '
                  '(D-D32-5): say which paths were not registered, never that '
                  'the script was prevented from anything.',
            ),
          );
        }
      }
    }
  }

  // D35 §5.4: the one place the plain words are required.
  final holderFile = File(holder);
  if (!holderFile.existsSync()) {
    violations.add(
      SeamViolation(
        'D32-4.3.2',
        '$residualRiskHolder is missing: the D35 §5.4 residual-risk statement '
            'must exist, and this audit names where.',
      ),
    );
  } else {
    final statement = stripDartComments(
      holderFile.readAsStringSync(),
    ).replaceAll(RegExp(r"'\s*'"), '').replaceAll(RegExp(r'\s+'), ' ');
    for (final phrase in residualRiskPhrases) {
      if (!statement.contains(phrase)) {
        violations.add(
          SeamViolation(
            'D32-4.3.2',
            '$residualRiskHolder no longer says "$phrase": the D35 §5.4 '
                'statement must not be reworded to imply a guarantee.',
          ),
        );
      }
    }
  }

  // Anti-vacuity, in two parts, because the rule can stop guarding in two
  // ways. First: a scope that discovered nothing bans nothing.
  if (files.length < 2) {
    violations.add(
      SeamViolation(
        'D32-4.3.2',
        'the scripting scope resolved to ${files.length} file(s); the framing '
            'ban cannot pass on a scope it did not find.',
      ),
    );
  }
  // Second: the ban is only half the rule. The other half is that a narrowed
  // run still *says* so — a silent panel would satisfy every word ban
  // perfectly, and §4.3.2 requires narrowing to be visible.
  final declarer = File(
    p.join(
      webworkRoot,
      'tom_webwork_core',
      'lib/src/scripting/script_permissions.dart',
    ),
  );
  final source = declarer.existsSync() ? declarer.readAsStringSync() : '';
  if (!source.contains('String? webworkDocumentNarrowingSummary(') ||
      !source.contains('withholds')) {
    violations.add(
      const SeamViolation(
        'D32-4.3.2',
        'script_permissions.dart no longer declares '
            'webworkDocumentNarrowingSummary returning a "withholds" sentence; '
            'the narrowing notice has no producer, so the panel has nothing to '
            'show and the ban above guards an empty surface.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 8 — only a composition root builds an annotation store (D11 §5, §4.2)
// ---------------------------------------------------------------------------

/// No package outside a composition root may name a concrete annotation store
/// **or container codec**.
///
/// D11 §5's promise is that a folder pinned to a backend is **never** silently
/// served by the other one, and §4.2's is that a folder's container form is
/// discovered once, from the folder. Both hold only while exactly one place
/// decides — `WebworkAnnotationController` takes a factory and the composition
/// root supplies it, so selection happens once and refusal is reportable.
/// A shell or a content-type package that constructed a store itself would be
/// a second decision, and the shape it would take is the specific thing §5
/// forbids: the sidecar as a fallback when the configured backend is
/// unreachable, writing a user's review comments to a file beside the document
/// while they believed they were filing issues.
///
/// **This is not covered by [auditEntryPoints].** Two of the three stores are
/// behind non-default core entry points, so S26 already keeps them out of the
/// shell. `WebworkSidecarAnnotationStore` is not — it is exported from the
/// default barrel, because a plaintext-only build needs it — which leaves the
/// one store a shell could construct being exactly the one §5 names as the
/// wrong answer.
///
/// **Container codecs are the same rule.** `WebworkCollaborationContainerCodec`
/// decides which *file* a folder's annotations converge through (D11 §2), and a
/// shell that built the plaintext one for a folder holding an encrypted
/// container would quietly create a second collaboration file beside the first
/// — the §4.1 both-present state, manufactured. S26 does not cover it: the
/// plaintext codec is exported from the default barrel because a plaintext-only
/// build needs it, exactly as `WebworkSidecarAnnotationStore` is.
///
/// The class lists are **discovered** from core rather than written down: a
/// fourth backend or a third container form added without touching this file is
/// still covered, and the anti-vacuity checks below are what make the discovery
/// trustworthy.
List<SeamViolation> auditAnnotationBackendChoice(String webworkRoot) {
  final violations = <SeamViolation>[];

  // Every concrete store core declares. `final class X extends
  // WebworkAnnotationStoreBase` is the shape all three take; an implementation
  // that only `implements` the interface is matched too.
  final storeDeclaration = RegExp(
    r'class\s+(\w+)\s+(?:extends\s+WebworkAnnotationStoreBase|'
    r'implements\s+WebworkAnnotationStore)\b',
  );
  final codecDeclaration = RegExp(
    r'class\s+(\w+)\s+implements\s+WebworkCollaborationContainerCodec\b',
  );
  final coreLib = Directory(p.join(webworkRoot, 'tom_webwork_core', 'lib'));
  final stores = <String>{};
  final codecs = <String>{};
  if (coreLib.existsSync()) {
    for (final file in coreLib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = stripDartComments(file.readAsStringSync());
      for (final match in storeDeclaration.allMatches(source)) {
        stores.add(match.group(1)!);
      }
      for (final match in codecDeclaration.allMatches(source)) {
        codecs.add(match.group(1)!);
      }
    }
  }

  // Anti-vacuity: the two families still exist and are still discoverable by
  // the shapes above. Without this, a refactor that renamed a base class or an
  // interface would empty a set and make the ban pass over a tree it no longer
  // reads.
  if (stores.length < 3) {
    violations.add(
      SeamViolation(
        'D11-5',
        'only ${stores.length} concrete annotation store(s) found in '
            'tom_webwork_core (expected at least the sidecar, KDBX and GitHub '
            'Issues ones). The ban below now passes vacuously — check whether '
            'WebworkAnnotationStoreBase was renamed.',
      ),
    );
  }
  if (codecs.length < 2) {
    violations.add(
      SeamViolation(
        'D11-5',
        'only ${codecs.length} collaboration container codec(s) found in '
            'tom_webwork_core (expected at least the plaintext and the encrypted '
            'one). The ban below now passes vacuously — check whether '
            'WebworkCollaborationContainerCodec was renamed.',
      ),
    );
  }
  if (violations.isNotEmpty) return violations;

  final named = RegExp('\\b(${{...stores, ...codecs}.join('|')})\\b');

  for (final pubspec in packagesIn(webworkRoot)) {
    final name = pubspec.name;
    if (!name.startsWith('tom_webwork_')) continue;
    if (name == 'tom_webwork_core') continue; // declares them
    if (storeBuildingPackages.contains(name)) continue; // builds them
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final stripped = stripDartComments(file.readAsStringSync());
      final offenders = <String>{};
      for (final match in named.allMatches(stripped)) {
        offenders.add(match.group(1)!);
      }
      if (offenders.isEmpty) continue;
      violations.add(
        SeamViolation(
          'D11-5',
          '$name/${p.relative(p.normalize(file.path), from: pubspec.directory)} '
              'names ${offenders.join(', ')}. Choosing which backend holds a '
              "folder's annotations, and which container they converge through, "
              'is a composition-root decision (D11 §5, §2): the controller takes '
              'a factory so that selection happens once and a backend that cannot '
              'be built is *reported*, never silently replaced by the sidecar — '
              'and a codec chosen anywhere else can converge a second file beside '
              'the one the folder actually holds.',
        ),
      );
    }
  }
  return violations;
}

/// Seam S10 — **one walk**.
///
/// D5 §7 ends with a sentence that is a property of the source and was, until
/// `woneprpc20`, a property of nothing: "backends MUST NOT re-implement the
/// walk". `woneprpb7` enforced half of it *inside* the visitor's own file — the
/// visitor names no section type — which kept the visitor honest and said
/// nothing at all about the four backends `WebworkSerializeTarget` enumerates.
/// An unconsumed visitor is one whose contract is only tested against itself.
///
/// The checkable form is the narrowest one that means it: no `lib/` file in any
/// `tom_webwork_*` package outside `tom_webwork_core/lib/src/serialize/` may
/// name [WebworkSerializeVisitor]. Not "may not construct one" — *may not
/// name* one — because a backend that held a visitor would be one edit away
/// from serializing with a profile of its own, and two walks with two profiles
/// is exactly how print output comes to differ from copy-paste output.
/// Everything outside is handed a finished stream by one of the two §8 entry
/// points.
///
/// The **emitters are deliberately not banned**, which is the distinction that
/// makes this rule right rather than merely strict. An emitter consumes the
/// published IR; consuming it is the whole design, and the type projections in
/// `lib/src/model/` legitimately run the plain-text emitter over their own
/// blocks to answer §3.1 search extraction. A ban that caught them would be a
/// ban on the architecture.
///
/// `lib/` only, like the S8 inverse ban and for the same reason: the visitor's
/// own tests name it on every line, and a test that walks is a test of the
/// walk.
List<SeamViolation> auditSingleWalk(String webworkRoot) {
  final violations = <SeamViolation>[];
  const walker = 'WebworkSerializeVisitor';
  final home = p.normalize(
    p.join(webworkRoot, 'tom_webwork_core', 'lib/src/serialize'),
  );

  var homeNames = false;
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final path = p.normalize(file.path);
      final source = stripDartComments(file.readAsStringSync());
      if (!source.contains(walker)) continue;
      if (p.isWithin(home, path)) {
        homeNames = true;
        continue;
      }
      violations.add(
        SeamViolation(
          'S10',
          '${pubspec.name}/${p.relative(path, from: pubspec.directory)} names '
              '$walker. D5 §7: backends do not re-implement the walk, and a '
              'backend that holds the walker is one edit from a second walk with '
              'a second profile. Call `webworkRenderPrint` or '
              '`webworkRenderClipboard` and consume the stream they return.',
        ),
      );
    }
  }

  // Anti-vacuity: the visitor still exists and is still named where it lives.
  // A rename would otherwise leave this passing perfectly over a tree in which
  // nothing is guarded.
  if (!homeNames) {
    violations.add(
      SeamViolation(
        'S10',
        'No file under tom_webwork_core/lib/src/serialize/ names $walker; the '
            'visitor has been renamed or moved, so the ban above now passes '
            'vacuously.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam S9 — one password exclusion
// ---------------------------------------------------------------------------

/// The `lib/` trees that **project**: that produce content from a section.
///
/// Relative to the `app_webwork` directory. Seven directories of core and the
/// two packages whose whole business is to hand a document's content to
/// something outside it. `ops` is among them because the structure
/// operations copy, inline, extract and integrate section content: a
/// template instantiation that deep-copies a password section would be a
/// projection by another name.
const List<String> passwordProjectingTrees = [
  'tom_webwork_core/lib/src/serialize',
  'tom_webwork_core/lib/src/search',
  'tom_webwork_core/lib/src/yaml',
  'tom_webwork_core/lib/src/ai',
  'tom_webwork_core/lib/src/scripting',
  'tom_webwork_core/lib/src/agents',
  'tom_webwork_core/lib/src/ops',
  'tom_webwork_scripts/lib',
  'tom_webwork_ai/lib',
];

/// Where the one predicate is declared.
const String passwordExclusionHome =
    'tom_webwork_core/lib/src/model/password_exclusion.dart';

/// Seam S9 — **one password exclusion**, in the half of the tree that
/// projects.
///
/// S9's sentence was "per-feature `if (type == password)` checks are
/// prohibited", and `lib/` compares against the type in some two dozen
/// places. Most of them ask what a user interface offers: an icon, a view
/// mode, a menu left out. A ban on those would be wrong, and a rule the tree
/// crosses everywhere is a rule nobody checks.
///
/// The form that is checked: in a tree that projects, no file **compares** a
/// type against `password` — by the enum or by its name as a string. It asks
/// `webworkWithholdsPasswordContent`. D35's scope-bound proxy (S31) is built
/// in one of those trees, so it inherits the rule by where it is.
///
/// **Naming the type as the key of a table or the arm of a switch is not a
/// comparison**, and is left alone. A projection registry is total over the
/// section types, so the `password` entry is where the type's projection is
/// stated to be nothing; without it a tenth type, or this one, would fail at
/// the registry's own guard.
///
/// What it cannot see is a comparison written some other way — a `switch`
/// with a `default`, a lookup in a set. The runtime half covers the outcome:
/// the projections, the fragment and the context are each tested to yield
/// nothing for a password section.
List<SeamViolation> auditPasswordExclusion(String webworkRoot) {
  final violations = <SeamViolation>[];
  const predicate = 'webworkWithholdsPasswordContent';
  final comparison = RegExp(
    r'(?:[!=]=\s*WebworkSectionType\s*\.\s*password\b)'
    r'|(?:WebworkSectionType\s*\.\s*password\s*[!=]=)'
    r"""|(?:[!=]=\s*['"]password['"])"""
    r"""|(?:['"]password['"]\s*[!=]=)""",
  );

  var walked = 0;
  var asked = false;
  for (final tree in passwordProjectingTrees) {
    final directory = Directory(p.join(webworkRoot, tree));
    if (!directory.existsSync()) continue;
    for (final file in directory.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      walked++;
      final source = stripDartComments(file.readAsStringSync());
      if (source.contains(predicate) ||
          source.contains('webworkTypeWithholdsContent')) {
        asked = true;
      }
      if (!comparison.hasMatch(source)) continue;
      violations.add(
        SeamViolation(
          'S9',
          '${p.relative(file.path, from: webworkRoot)} compares a section type '
              'against password. This tree produces content from a section, so '
              'the question is whether the content is withheld: ask '
              '`$predicate(section)`, which is the one place that is decided.',
        ),
      );
    }
  }

  // Anti-vacuity, in three parts: there was something to walk, the predicate
  // is still declared where it lives, and something that projects still asks
  // it. Without the last, a tree that had stopped excluding anything would
  // pass.
  if (walked == 0) {
    violations.add(
      SeamViolation(
        'S9',
        'no projecting tree was found under $webworkRoot, so the check proved '
            'nothing.',
      ),
    );
  }
  final home = File(p.join(webworkRoot, passwordExclusionHome));
  if (!home.existsSync() ||
      !stripDartComments(
        home.readAsStringSync(),
      ).contains('bool $predicate(')) {
    violations.add(
      SeamViolation(
        'S9',
        '$passwordExclusionHome does not declare $predicate; the predicate has '
            'been renamed or moved, so the ban above now passes vacuously.',
      ),
    );
  }
  if (walked > 0 && !asked) {
    violations.add(
      SeamViolation(
        'S9',
        'no file in a projecting tree asks $predicate, so nothing that '
            'projects is withholding a password section by the one rule.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seams S20 and S33 — the closed block and delta sets
// ---------------------------------------------------------------------------

/// Where D6 §2.2's blocks and §2.3's inline attributes are declared.
const String closedSetsHome =
    'tom_webwork_core/lib/src/model/rich_text_sets.dart';

/// The wire names one enum of [closedSetsHome] declares, read from its
/// source.
///
/// A member is `name('wire'` or `name(constant`, and a constant is resolved
/// against the `const String … = '…'` declarations of the same file.
Set<String> declaredWireNames(String source, String enumName) {
  final body = RegExp(
    'enum\\s+$enumName\\s*\\{(.*?);',
    dotAll: true,
  ).firstMatch(source)?.group(1);
  if (body == null) return const {};
  final constants = {
    for (final match in RegExp(
      r"const\s+String\s+(\w+)\s*=\s*'([^']+)'",
    ).allMatches(source))
      match.group(1)!: match.group(2)!,
  };
  final names = <String>{};
  for (final match in RegExp(
    r"\b\w+\(\s*(?:'([^']+)'|(\w+))",
  ).allMatches(body)) {
    final literal = match.group(1);
    final resolved = literal ?? constants[match.group(2)];
    if (resolved != null) names.add(resolved);
  }
  return names;
}

/// Seams S20 and S33 — **the block set and the inline attribute set are
/// closed**, and declared in one file.
///
/// S20 says a later consumer adds no block and no inline attribute; S33 says
/// the `script` type adds neither. Both were held by nobody having added one:
/// the sets were prose in D6 and string literals in the code, so a new member
/// had nothing to be compared against.
///
/// They are two enums in [closedSetsHome] now, and this reads their wire
/// names **from that file's source**. In the `lib/` of every `tom_webwork_*`
/// package, outside that file:
///
///  * no block's wire name is written as a literal where a block's type goes
///    — a `case`, a `'type':` entry, a comparison with a `type`;
///  * no inline attribute's wire name is written as a literal at all (`code`
///    is a common word, so for it only where an attribute is named);
///  * nothing declares a block of its own: a constant named as a block type,
///    a `…BlockKeys` class, or a block component builder in a file that names
///    no member of the set.
///
/// And in the home file, no member's wire name says `script`.
///
/// The arms of the dispatch need no walk. Core's projection switches over the
/// enum with no `default`, and the read-only body over the sealed blocks that
/// produces, so a member with no arm does not compile.
List<SeamViolation> auditClosedBlockSet(String webworkRoot) {
  final violations = <SeamViolation>[];
  final home = File(p.join(webworkRoot, closedSetsHome));
  final homeSource = home.existsSync()
      ? stripDartComments(home.readAsStringSync())
      : '';
  final blocks = declaredWireNames(homeSource, 'WebworkBlockType');
  final attributes = declaredWireNames(homeSource, 'WebworkDeltaAttribute');

  // Anti-vacuity: with no set read, every ban below is a ban on nothing.
  if (blocks.isEmpty || attributes.isEmpty) {
    violations.add(
      SeamViolation(
        'S20',
        '$closedSetsHome declares no WebworkBlockType or no '
            'WebworkDeltaAttribute that could be read; the sets have been '
            'renamed or moved, so the check proved nothing.',
      ),
    );
    return violations;
  }
  for (final name in {...blocks, ...attributes}) {
    if (name.contains('script')) {
      violations.add(
        SeamViolation(
          'S33',
          '$closedSetsHome declares `$name`. There is no script block and no '
              'script attribute: a script is a section, embedded through the '
              'embed block.',
        ),
      );
    }
  }

  String alternatives(Iterable<String> names) =>
      names.map(RegExp.escape).join('|');
  final quotedBlock = "['\"](?:${alternatives(blocks)})['\"]";
  final blockInTypePosition = RegExp(
    '(?:\\bcase\\s+$quotedBlock)'
    "|(?:['\"]type['\"]\\s*:\\s*$quotedBlock)"
    "|(?:\\btype(?:['\"]\\])?\\s*[!=]=\\s*$quotedBlock)",
  );
  final unambiguous = attributes.where((name) => name != 'code');
  final attributeLiteral = RegExp(
    "(?:['\"](?:${alternatives(unambiguous)})['\"])"
    "|(?:(?:toggleAttribute\\(|[aA]ttributes\\[)\\s*['\"]code['\"])",
  );
  final declaresBlock = RegExp(
    r"(?:\bconst\s+(?:String\s+)?\w*[bB]lockType\w*\s*=\s*['"
    '"'
    r"])"
    r'|(?:\bclass\s+\w*BlockKeys\b)',
  );
  final builder = RegExp(r'\bclass\s+\w+\s+extends\s+BlockComponentBuilder\b');
  final namesTheSet = RegExp(r'\bWebworkBlockType\.|\bwebworkEmbedBlockType\b');

  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      if (p.equals(file.path, home.path)) continue;
      final source = stripDartComments(file.readAsStringSync());
      final where =
          '${pubspec.name}/${p.relative(file.path, from: pubspec.directory)}';
      // A file that reads `package:markdown`'s AST switches on HTML element
      // and attribute names — `table`, `code`, `href` — which share spelling
      // with D6 members and nothing else. It is a different vocabulary, and
      // naming D6 members there would claim a relation that does not exist.
      if (source.contains("import 'package:markdown/")) continue;
      if (blockInTypePosition.hasMatch(source)) {
        violations.add(
          SeamViolation(
            'S20',
            '$where writes a block type as a literal. The block set is declared '
                'in $closedSetsHome: name the member, as '
                '`WebworkBlockType.<member>.wire`.',
          ),
        );
      }
      if (attributeLiteral.hasMatch(source)) {
        violations.add(
          SeamViolation(
            'S20',
            '$where writes an inline attribute as a literal. The attribute set '
                'is declared in $closedSetsHome: name the member, as '
                '`WebworkDeltaAttribute.<member>.wire`.',
          ),
        );
      }
      if (declaresBlock.hasMatch(source) ||
          (builder.hasMatch(source) && !namesTheSet.hasMatch(source))) {
        violations.add(
          SeamViolation(
            'S20',
            '$where declares a block of its own. D6 §2.2 is closed: a block is '
                'a member of WebworkBlockType, added in $closedSetsHome by an '
                'amendment to the specification.',
          ),
        );
      }
    }
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam TEST-SHARE — how a test helper is shared
// ---------------------------------------------------------------------------

/// The package that holds Webwork's own fixtures more than one Webwork
/// package's suite uses.
const String testkitPackage = 'tom_webwork_testkit';

/// The package that holds test support any Tom package's suite can use,
/// relative to the workspace root.
const String testSupportHome = 'tom_ai/devops/tom_test_support';

/// The packages that are test support and nothing else: a suite names them
/// as dev dependencies, and nothing a product links depends on them.
const testSupportPackages = {'tom_test_support', testkitPackage};

/// A test double kept beside the port it stands in for — the in-memory GitHub
/// in `package:tom_github_api/testing.dart`, the in-memory remote in
/// `package:tom_core_storage/testing.dart`, and the like.
final RegExp _testingLibrary = RegExp(r'package:(\w+)/testing\.dart');

/// Shared test support is in a library of its own, and nothing a product
/// links depends on it.
///
/// A package's `test/` directory cannot be imported from another package. A
/// helper two suites needed was therefore reached by a relative path from one
/// test tree into another, which compiles, breaks when either tree moves, and
/// carries only a helper with no dependencies of its own. There are three
/// homes instead: `tom_test_support` for support any Tom package's suite can
/// use, a package's own `testing.dart` for a double beside the port it stands
/// in for, and [testkitPackage] for a fixture that is Webwork's. Three checks:
///
///  * no file under a `test/` names, by a relative path, a file under
///    **another** package's `test/`;
///  * no pubspec lists one of [testSupportPackages] under `dependencies:`. It
///    is a dev dependency, of whichever package's suite uses it;
///  * no file under a `lib/` imports one of them, or any `testing.dart` — a
///    test double in shipped code is a fake answering where the real thing
///    should.
List<SeamViolation> auditTestSupportSharing(
  String webworkRoot,
  String workspaceRoot,
) {
  final violations = <SeamViolation>[];
  final directive = RegExp(
    r"""^\s*(?:import|export|part)\s+['"]([^'"]+)['"]""",
    multiLine: true,
  );
  var scanned = 0;

  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final name = p.basename(pubspec.directory);

    final tests = Directory(p.join(pubspec.directory, 'test'));
    if (tests.existsSync()) {
      for (final file in tests.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        scanned++;
        final source = stripDartComments(file.readAsStringSync());
        for (final match in directive.allMatches(source)) {
          final uri = match.group(1)!;
          if (uri.contains(':')) continue;
          final target = p.normalize(p.join(p.dirname(file.path), uri));
          if (p.isWithin(pubspec.directory, target)) continue;
          if (!p.split(target).contains('test')) continue;
          violations.add(
            SeamViolation(
              'TEST-SHARE',
              '${p.relative(file.path, from: webworkRoot)} reaches into another '
                  "package's test tree (`$uri`). Move what it needs to "
                  'tom_test_support, to the testing.dart of the package whose '
                  'port it stands in for, or — a Webwork fixture — to '
                  '$testkitPackage, and import it from there.',
            ),
          );
        }
      }
    }

    if (testSupportPackages.contains(name)) continue;
    // Read from the file: [Pubspec.dependencies] is every block together,
    // and the block is the whole of what is asked here.
    final declared = loadYaml(
      File(p.join(pubspec.directory, 'pubspec.yaml')).readAsStringSync(),
    );
    final shipped = declared is YamlMap ? declared['dependencies'] : null;
    for (final support in testSupportPackages) {
      if (shipped is YamlMap && shipped.containsKey(support)) {
        violations.add(
          SeamViolation(
            'TEST-SHARE',
            '$name lists $support under `dependencies:`. It is test support: '
                'list it under `dev_dependencies:`.',
          ),
        );
      }
    }
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = stripDartComments(file.readAsStringSync());
      final relative = p.relative(file.path, from: webworkRoot);
      for (final support in testSupportPackages) {
        if (source.contains('package:$support/')) {
          violations.add(
            SeamViolation(
              'TEST-SHARE',
              '$relative imports $support. Nothing a product links depends on '
                  'test support.',
            ),
          );
        }
      }
      for (final double in _testingLibrary.allMatches(source)) {
        violations.add(
          SeamViolation(
            'TEST-SHARE',
            '$relative imports ${double.group(0)}, a test double. Nothing a '
                'product links depends on one.',
          ),
        );
      }
    }
  }

  // Anti-vacuity: there were tests to read, and the homes the rule sends a
  // reader to are there.
  if (scanned == 0) {
    violations.add(
      SeamViolation(
        'TEST-SHARE',
        'no test files were found under any tom_webwork_* package, so the '
            'check proved nothing.',
      ),
    );
    return violations;
  }
  for (final home in [
    p.join(webworkRoot, testkitPackage),
    p.join(workspaceRoot, testSupportHome),
  ]) {
    if (!File(p.join(home, 'pubspec.yaml')).existsSync()) {
      violations.add(
        SeamViolation(
          'TEST-SHARE',
          '$home is not there, so this rule points at a remedy that does not '
              'exist.',
        ),
      );
    }
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam CONTEXT-GAP — a State's context is not read across an await
// ---------------------------------------------------------------------------

/// One place a `State` reads its `context` (or calls `setState`) after an
/// `await`, with no `mounted` check between.
class ContextGapFinding {
  final int awaitLine;
  final int useLine;
  final String text;

  const ContextGapFinding(this.awaitLine, this.useLine, this.text);
}

/// The members of each class in [source] that read `context` without being
/// handed one: a getter, or a method with no `BuildContext` parameter, whose
/// body names `context` or `setState` — and, transitively, any such member
/// that uses one of those.
///
/// Line-based and deliberately so: the question is answered by the shape of
/// the text, as the lint answers its own, and a parser would give the same
/// answer at a cost that is not repaid.
Set<String> contextReaders(String source) {
  final members = <String, String>{};
  final head = RegExp(
    r'\n  (?!static\b)[\w<>?][\w<>?, ]*\s+(?:get\s+)?(\w+)(\([^)]*\))?\s*'
    r'(?:async\s*)?(=>|\{)',
  );
  for (final match in head.allMatches(source)) {
    final name = match.group(1)!;
    final params = match.group(2) ?? '';
    if (params.contains('BuildContext')) continue;
    if (const {'build', 'createState', 'initState', 'dispose'}.contains(name)) {
      continue;
    }
    final String body;
    if (match.group(3) == '{') {
      final end = source.indexOf('\n  }', match.end);
      body = source.substring(match.end, end < 0 ? source.length : end);
    } else {
      final end = source.indexOf(';', match.end);
      body = source.substring(match.end, end < 0 ? source.length : end);
    }
    members[name] = body;
  }
  final word = RegExp(r'\bcontext\b|\bsetState\(');
  final readers = {
    for (final entry in members.entries)
      if (word.hasMatch(entry.value)) entry.key,
  };
  var grew = true;
  while (grew) {
    grew = false;
    final pattern = RegExp('\\b(?:${readers.map(RegExp.escape).join('|')})\\b');
    for (final entry in members.entries) {
      if (readers.contains(entry.key)) continue;
      if (readers.isNotEmpty && pattern.hasMatch(entry.value)) {
        readers.add(entry.key);
        grew = true;
      }
    }
  }
  return readers;
}

/// The places in [source] where, after an `await`, a context reader is used
/// before any `mounted` check.
///
/// The statement that holds the `await` is skipped whole: `context` handed
/// to the awaited call is read before the gap, not across it. The scan stops
/// at a `mounted` check, at the end of the block the `await` is in, and at
/// the end of the member.
/// The bodies of the `State` classes in [source], each with the line its
/// body starts on. Only a `State` has a `context` of its own to read across
/// a gap; a `StatelessWidget` is handed one and the lint sees that.
List<({int firstLine, String body})> stateClassBodies(String source) {
  final out = <({int firstLine, String body})>[];
  for (final match in RegExp(
    r'\nclass \w+\s+extends\s+State<[^{]*\{',
  ).allMatches(source)) {
    final end = source.indexOf('\n}', match.end);
    final body = source.substring(match.end, end < 0 ? source.length : end);
    final firstLine = '\n'.allMatches(source.substring(0, match.end)).length;
    out.add((firstLine: firstLine, body: body));
  }
  return out;
}

List<ContextGapFinding> contextGaps(String source) {
  final findings = <ContextGapFinding>[];
  for (final state in stateClassBodies(source)) {
    for (final found in _gapsIn(state.body)) {
      findings.add(
        ContextGapFinding(
          found.awaitLine + state.firstLine,
          found.useLine + state.firstLine,
          found.text,
        ),
      );
    }
  }
  return findings;
}

List<ContextGapFinding> _gapsIn(String source) {
  final readers = contextReaders(source);
  final use = RegExp(
    '\\bcontext\\b|\\bsetState\\('
    '${readers.isEmpty ? '' : '|\\b(?:${readers.map(RegExp.escape).join('|')})\\b'}',
  );
  final lines = source.split('\n');
  final findings = <ContextGapFinding>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trim();
    if (trimmed.startsWith('//') || !RegExp(r'\bawait\b').hasMatch(line)) {
      continue;
    }
    final indent = line.length - line.trimLeft().length;
    var k = i;
    while (k < lines.length &&
        !lines[k].trimRight().endsWith(';') &&
        !lines[k].trimRight().endsWith('{')) {
      k++;
    }
    for (var j = k + 1; j < lines.length; j++) {
      final next = lines[j];
      final text = next.trim();
      final depth = next.length - next.trimLeft().length;
      if (text.startsWith('}') && (depth < indent || depth <= 2)) break;
      if (text.contains('mounted')) break;
      if (text.isEmpty || text.startsWith('//')) continue;
      if (text.contains('BuildContext')) continue;
      if (use.hasMatch(next)) {
        findings.add(ContextGapFinding(i + 1, j + 1, text));
        break;
      }
    }
  }
  return findings;
}

/// No `State` in any Flutter package reads its `context` across an `await`
/// through a member the lint cannot see.
///
/// `use_build_context_synchronously` is on in every Flutter package here and
/// catches a `context` named directly after an `await`. It does not catch
/// one read through a getter or a parameterless method: measured, a
/// `get _theme => Theme.of(context)` used after an `await` passes the
/// analyzer. That is the shape the D11 §8.1 panel had — `_app` is
/// `WebworkAppState.of(context)` — and it threw out of an async gap the
/// first time a write took seconds rather than a microtask, taking the flush
/// after it with it.
///
/// `setState` is a reader too. The lint says nothing about it, and one after
/// a dialog the widget did not survive throws the same way.
///
/// The remedy is the lint's: resolve before the `await`, or check `mounted`.
List<SeamViolation> auditContextAcrossAwait(String webworkRoot) {
  final violations = <SeamViolation>[];
  var scanned = 0;
  var sawAGetterReader = false;

  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = stripDartComments(file.readAsStringSync());
      if (!source.contains('await') || !source.contains('extends State<')) {
        continue;
      }
      scanned++;
      for (final state in stateClassBodies(source)) {
        if (contextReaders(state.body).isNotEmpty) sawAGetterReader = true;
      }
      for (final found in contextGaps(source)) {
        violations.add(
          SeamViolation(
            'CONTEXT-GAP',
            '${p.relative(file.path, from: webworkRoot)}:${found.useLine} reads '
                'the context after the await on line ${found.awaitLine} — '
                '`${found.text}`. Resolve what is needed before the await, or '
                'check `mounted` first.',
          ),
        );
      }
    }
  }

  if (scanned == 0) {
    violations.add(
      SeamViolation(
        'CONTEXT-GAP',
        'no lib file holds a State that awaits anywhere under $webworkRoot, '
            'so the check proved nothing.',
      ),
    );
  } else if (!sawAGetterReader) {
    violations.add(
      SeamViolation(
        'CONTEXT-GAP',
        'no member reading `context` through a getter or a parameterless '
            'method was found, so the half of this rule the lint cannot see '
            'has nothing to look at — the reader detection has broken.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 10 — the formula engine's home (S7)
// ---------------------------------------------------------------------------

/// Where the formula engine lives, relative to the workspace root.
const formulaEngineHome = 'tom_ai/core/tom_core_formula/lib';

/// The public type names [formulaEngineHome] declares, read from its source.
Set<String> formulaEngineTypeNames(String workspaceRoot) {
  final dir = Directory(p.join(workspaceRoot, formulaEngineHome));
  if (!dir.existsSync()) return const {};
  final declaration = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    r'(?:class|enum|mixin|typedef|extension\s+type)\s+([A-Z]\w*)',
    multiLine: true,
  );
  return {
    for (final file in dir.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.dart'))
        for (final match in declaration.allMatches(
          stripDartComments(file.readAsStringSync()),
        ))
          match.group(1)!,
  };
}

/// S7: the formula engine lives in `tom_core_formula`, and every Webwork
/// package is a **consumer, not an owner**.
///
/// The obligation exists because of who needs the engine. D5 §7 requires a
/// sheet to project its *computed* values, and the serialize visitor runs
/// headless — in export backends, print jobs and the D35 agent tools, none of
/// which can reach a Flutter package. S28 then requires **one** function
/// library with several callers, and a catalog copied into a Webwork package
/// would be a second one.
///
/// The rule is stated on **declarations**, not imports: a consumer naming
/// `SheetEngine` is the design, and a consumer *declaring* one is the
/// divergence. The names are read from `tom_core_formula` itself — every public
/// type it declares — so a type added there is covered the day it lands. A
/// Webwork type named after one, bare or with the `Webwork` prefix, is a copy
/// unless it extends or implements the shared type, which makes it an instance.
List<SeamViolation> auditFormulaEngineHome(
  String webworkRoot,
  String workspaceRoot,
) {
  final violations = <SeamViolation>[];
  final owned = formulaEngineTypeNames(workspaceRoot);
  const anchors = {'FormulaParser', 'FormulaEvaluator', 'SheetEngine'};
  if (!owned.containsAll(anchors)) {
    return [
      SeamViolation(
        'S7',
        '$formulaEngineHome declares none of ${anchors.join(', ')} — the engine '
            'moved or was renamed, so the walk would prove nothing.',
      ),
    ];
  }
  final names = {
    for (final name in owned) ...{name, 'Webwork$name'},
  }.map(RegExp.escape).join('|');
  final declaration = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    '(?:class|enum|mixin|typedef|extension\\s+type)\\s+($names)\\b',
    multiLine: true,
  );
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = stripDartComments(file.readAsStringSync());
      for (final match in declaration.allMatches(source)) {
        final name = match.group(1)!;
        if (_buildsOnShared(source, match, name)) continue;
        violations.add(
          SeamViolation(
            'S7',
            '${pubspec.name} declares $name in ${p.basename(file.path)}; the '
                'formula engine lives in tom_core_formula because D5 §7 '
                'projects computed values from a headless walk and S28 wants '
                'one catalog with several callers.',
          ),
        );
      }
    }
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam — the calendar model's home (CAL-HOME)
// ---------------------------------------------------------------------------

/// Where the calendar model and its iCalendar codec live, relative to the
/// workspace root.
const calendarModelHome = 'tom_ai/core/tom_core_calendar/lib';

/// The public type and function names [calendarModelHome] declares, read from
/// its source.
({Set<String> types, Set<String> functions}) calendarModelNames(
  String workspaceRoot,
) {
  final dir = Directory(p.join(workspaceRoot, calendarModelHome));
  if (!dir.existsSync()) return (types: <String>{}, functions: <String>{});
  final type = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    r'(?:class|enum|mixin|typedef|extension\s+type)\s+([A-Z]\w*)',
    multiLine: true,
  );
  final function = RegExp(
    r'^[A-Za-z][\w<>?, ]*\s(calendar[A-Z]\w*)\s*\(',
    multiLine: true,
  );
  final types = <String>{};
  final functions = <String>{};
  for (final file in dir.listSync(recursive: true).whereType<File>()) {
    if (!file.path.endsWith('.dart')) continue;
    final source = stripDartComments(file.readAsStringSync());
    types.addAll(type.allMatches(source).map((m) => m.group(1)!));
    functions.addAll(function.allMatches(source).map((m) => m.group(1)!));
  }
  return (types: types, functions: functions);
}

/// Whether the type declared at [match] names the shared type [shared] in
/// its header or body — extends, implements or delegates to it. A type that
/// wraps the shared one (Webwork's iCalendar dialect over `ICalendarCodec`) is
/// built on it; a copy never names what it copies.
bool _delegatesTo(String source, RegExpMatch match, String shared) {
  final open = source.indexOf('{', match.end);
  if (open < 0) return false;
  var depth = 0;
  var end = source.length;
  for (var i = open; i < source.length; i++) {
    final c = source[i];
    if (c == '{') depth++;
    if (c == '}' && --depth == 0) {
      end = i;
      break;
    }
  }
  return RegExp(
    '\\b${RegExp.escape(shared)}\\b',
  ).hasMatch(source.substring(match.end, end));
}

/// CAL-HOME: the calendar model — appointments, the recurrence subset, the
/// occurrence and form transforms, the time frames, times in words, tasks and
/// the RFC 5545 codec — lives in `tom_core_calendar`, and every Webwork
/// package is a consumer of it.
///
/// The model moved there with its tests and Webwork's copy was deleted, with
/// no re-export left behind; the obligation is that the copy stays deleted.
/// The rule is on **declarations**: naming `CalendarAppointment` is the
/// design. The names are read from `tom_core_calendar` itself, so a type added
/// there is covered the day it lands. A Webwork name is the shared name bare,
/// with the `Webwork` prefix, or — for the `Calendar*` names — with `Webwork`
/// in place of `Calendar` (`WebworkAppointment`, `WebworkRecurrenceRule`),
/// which is what the copy was called. A function is `calendarX`,
/// `webworkCalendarX` or `webworkX`. A type that names the shared type it is
/// called after is built on it and is not reported.
List<SeamViolation> auditCalendarModelHome(
  String webworkRoot,
  String workspaceRoot,
) {
  final violations = <SeamViolation>[];
  final owned = calendarModelNames(workspaceRoot);
  const anchors = {
    'CalendarAppointment',
    'CalendarRecurrenceRule',
    'ICalendarCodec',
  };
  if (!owned.types.containsAll(anchors)) {
    return [
      SeamViolation(
        'CAL-HOME',
        '$calendarModelHome declares none of ${anchors.join(', ')} — the model '
            'moved or was renamed, so the walk would prove nothing.',
      ),
    ];
  }
  final typeOf = <String, String>{};
  for (final name in owned.types) {
    typeOf[name] = name;
    typeOf['Webwork$name'] = name;
    if (name.startsWith('Calendar') && name.length > 8) {
      typeOf['Webwork${name.substring(8)}'] = name;
    }
  }
  final functionOf = <String, String>{};
  for (final name in owned.functions) {
    final rest = name.substring(8);
    functionOf[name] = name;
    functionOf['webworkCalendar$rest'] = name;
    functionOf['webwork$rest'] = name;
  }
  String alternatives(Iterable<String> names) =>
      names.map(RegExp.escape).join('|');
  final declaration = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    '(?:class|enum|mixin|typedef|extension\\s+type)\\s+'
    '(${alternatives(typeOf.keys)})\\b'
    '|^[A-Za-z][\\w<>?, ]*\\s(${alternatives(functionOf.keys)})\\s*\\(',
    multiLine: true,
  );
  var scanned = 0;
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      scanned++;
      final source = stripDartComments(file.readAsStringSync());
      for (final match in declaration.allMatches(source)) {
        final type = match.group(1);
        final name = type ?? match.group(2)!;
        final shared = type != null ? typeOf[type]! : functionOf[name]!;
        if (type != null && _delegatesTo(source, match, shared)) continue;
        violations.add(
          SeamViolation(
            'CAL-HOME',
            '${pubspec.name}/${p.relative(file.path, from: pubspec.directory)} '
                'declares $name; the calendar model lives in tom_core_calendar '
                'as $shared, and Webwork consumes it.',
          ),
        );
      }
    }
  }
  if (scanned == 0) {
    violations.add(
      SeamViolation(
        'CAL-HOME',
        'no tom_webwork_* library file was found under $webworkRoot — the walk '
            'found nothing, so it proved nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam — the shared todo model's home (TODO-HOME)
// ---------------------------------------------------------------------------

/// Where the shared todo model, its file codec and the todo widgets live,
/// relative to the workspace root.
const todoModelHomes = <String>[
  'tom_worktracker/tom_worktracker_core/lib/src/todo',
  'app_webwork/reusable/tom_reusable_ui/lib/src/todo',
];

/// The `Tom`-prefixed type names and `tom`-prefixed function names
/// [todoModelHomes] declare, read from their source.
({Set<String> types, Set<String> functions}) todoModelNames(
  String workspaceRoot,
) {
  final type = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    r'(?:class|enum|mixin|typedef|extension\s+type)\s+(Tom[A-Z]\w*)',
    multiLine: true,
  );
  final function = RegExp(
    r'^[A-Za-z][\w<>?, ()]*\s(tom[A-Z]\w*)\s*\(',
    multiLine: true,
  );
  final types = <String>{};
  final functions = <String>{};
  for (final home in todoModelHomes) {
    final dir = Directory(p.join(workspaceRoot, home));
    if (!dir.existsSync()) continue;
    for (final file in dir.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = stripDartComments(file.readAsStringSync());
      types.addAll(type.allMatches(source).map((m) => m.group(1)!));
      functions.addAll(function.allMatches(source).map((m) => m.group(1)!));
    }
  }
  return (types: types, functions: functions);
}

/// TODO-HOME: the shared todo model — the schema's field set and enums, the
/// `*.todo.yaml` file codec, the date-code ids, the decisions journal, the
/// relocation plan and the todo file names — lives in `tom_worktracker_core`,
/// and the todo row, badges and details editor in `tom_reusable_ui`; no
/// `tom_webwork_*` library declares one of them again.
///
/// The model and the codec moved there with their tests and Webwork's copies
/// were deleted, with no re-export left behind; the obligation is that they
/// stay deleted, because two todo models are how a field one of them dropped
/// came to be lost on a round trip. The rule is on **declarations**: naming
/// `TomTodo` is the design. The names are read from the two homes, so a name
/// added there is covered the day it lands. A Webwork name is the shared name
/// bare or with `Webwork` in place of `Tom` (`WebworkTodo`,
/// `webworkApplyDecisionRule`). A type that names the shared type it is
/// called after is built on it and is not reported.
List<SeamViolation> auditTodoModelHome(
  String webworkRoot,
  String workspaceRoot,
) {
  final violations = <SeamViolation>[];
  final owned = todoModelNames(workspaceRoot);
  const anchors = {'TomTodo', 'TomTodoStatus', 'TomTodoFile', 'TomTodoRow'};
  if (!owned.types.containsAll(anchors)) {
    return [
      SeamViolation(
        'TODO-HOME',
        '${todoModelHomes.join(' and ')} declare none of ${anchors.join(', ')} '
            '— the model moved or was renamed, so the walk would prove nothing.',
      ),
    ];
  }
  final typeOf = <String, String>{
    for (final name in owned.types) ...{
      name: name,
      'Webwork${name.substring(3)}': name,
    },
  };
  final functionOf = <String, String>{
    for (final name in owned.functions) ...{
      name: name,
      'webwork${name.substring(3)}': name,
    },
  };
  String alternatives(Iterable<String> names) =>
      names.map(RegExp.escape).join('|');
  final declaration = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    '(?:class|enum|mixin|typedef|extension\\s+type)\\s+'
    '(${alternatives(typeOf.keys)})\\b'
    '|^[A-Za-z][\\w<>?, ()]*\\s(${alternatives(functionOf.keys)})\\s*\\(',
    multiLine: true,
  );
  var scanned = 0;
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      scanned++;
      final source = stripDartComments(file.readAsStringSync());
      for (final match in declaration.allMatches(source)) {
        final type = match.group(1);
        final name = type ?? match.group(2)!;
        final shared = type != null ? typeOf[type]! : functionOf[name]!;
        if (type != null && _delegatesTo(source, match, shared)) continue;
        violations.add(
          SeamViolation(
            'TODO-HOME',
            '${pubspec.name}/${p.relative(file.path, from: pubspec.directory)} '
                'declares $name; the todo model lives in tom_worktracker_core '
                'and the todo widgets in tom_reusable_ui as $shared, and '
                'Webwork consumes them.',
          ),
        );
      }
    }
  }
  if (scanned == 0) {
    violations.add(
      SeamViolation(
        'TODO-HOME',
        'no tom_webwork_* library file was found under $webworkRoot — the walk '
            'found nothing, so it proved nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam — the file system's home (FILES-HOME)
// ---------------------------------------------------------------------------

/// Where the file-system contract, its implementations, the editing session,
/// the tree filter and the `.env` codec live, relative to the workspace root.
const fileSystemHomes = <String>[
  'tom_forge/tom_forge_core/lib/src/files',
  'tom_forge/tom_forge_files/lib/src',
];

/// The names Webwork's own copy of the file system had where they were not
/// the shared name with `Webwork` in place of `Forge`.
const _formerFileSystemNames = <String, String>{
  'WebworkFileTree': 'ForgeFileSystem',
  'WebworkLocalFileTree': 'ForgeLocalFileSystem',
};

/// The `Forge`-prefixed type names and `forge`-prefixed function names
/// [fileSystemHomes] declare, read from their source.
({Set<String> types, Set<String> functions}) fileSystemNames(
  String workspaceRoot,
) {
  final type = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    r'(?:class|enum|mixin|typedef|extension\s+type)\s+(Forge[A-Z]\w*)',
    multiLine: true,
  );
  final function = RegExp(
    r'^[A-Za-z][\w<>?, ()]*\s(forge[A-Z]\w*)\s*\(',
    multiLine: true,
  );
  final types = <String>{};
  final functions = <String>{};
  for (final home in fileSystemHomes) {
    final dir = Directory(p.join(workspaceRoot, home));
    if (!dir.existsSync()) continue;
    for (final file in dir.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = stripDartComments(file.readAsStringSync());
      types.addAll(type.allMatches(source).map((m) => m.group(1)!));
      functions.addAll(function.allMatches(source).map((m) => m.group(1)!));
    }
  }
  return (types: types, functions: functions);
}

/// FILES-HOME: the file-system contract and its two implementations live in
/// `tom_forge_core`, and the per-file editing session, the tree filter with
/// its presets and the `.env` codec in `tom_forge_files`; no `tom_webwork_*`
/// library declares one of them again.
///
/// Webwork's file tree, filter, session and `.env` codec moved there with
/// their tests and Webwork's copies were deleted, with no re-export left
/// behind; the obligation is that they stay deleted, because two file systems
/// are two places for the guarantees — an atomic write, a revision check, a
/// link that may not leave its root — to hold or to lapse. The rule is on
/// **declarations**: naming `ForgeFileSystem` is the design. The names are
/// read from the two homes, so a name added there is covered the day it
/// lands. A Webwork name is the shared name bare, with `Webwork` in place of
/// `Forge` (`WebworkFileSession`, `webworkLooksLikeText`), or one of the
/// names Webwork's copy had (`WebworkFileTree`). A type that names the shared
/// type it is called after is built on it and is not reported.
List<SeamViolation> auditFileSystemHome(
  String webworkRoot,
  String workspaceRoot,
) {
  final violations = <SeamViolation>[];
  final owned = fileSystemNames(workspaceRoot);
  const anchors = {
    'ForgeFileSystem',
    'ForgeLocalFileSystem',
    'ForgeFileSession',
    'ForgeFilter',
    'ForgeEnvFile',
  };
  if (!owned.types.containsAll(anchors)) {
    return [
      SeamViolation(
        'FILES-HOME',
        '${fileSystemHomes.join(' and ')} declare none of '
            '${anchors.join(', ')} — the file system moved or was renamed, so '
            'the walk would prove nothing.',
      ),
    ];
  }
  final typeOf = <String, String>{
    for (final name in owned.types) ...{
      name: name,
      'Webwork${name.substring(5)}': name,
    },
    for (final MapEntry(:key, :value) in _formerFileSystemNames.entries)
      key: value,
  };
  final functionOf = <String, String>{
    for (final name in owned.functions) ...{
      name: name,
      'webwork${name.substring(5)}': name,
    },
  };
  String alternatives(Iterable<String> names) =>
      names.map(RegExp.escape).join('|');
  final declaration = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    '(?:class|enum|mixin|typedef|extension\\s+type)\\s+'
    '(${alternatives(typeOf.keys)})\\b'
    '|^[A-Za-z][\\w<>?, ()]*\\s(${alternatives(functionOf.keys)})\\s*\\(',
    multiLine: true,
  );
  var scanned = 0;
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      scanned++;
      final source = stripDartComments(file.readAsStringSync());
      for (final match in declaration.allMatches(source)) {
        final type = match.group(1);
        final name = type ?? match.group(2)!;
        final shared = type != null ? typeOf[type]! : functionOf[name]!;
        if (type != null && _delegatesTo(source, match, shared)) continue;
        violations.add(
          SeamViolation(
            'FILES-HOME',
            '${pubspec.name}/${p.relative(file.path, from: pubspec.directory)} '
                'declares $name; the file system lives in tom_forge_core and '
                'tom_forge_files as $shared, and Webwork consumes it.',
          ),
        );
      }
    }
  }
  if (scanned == 0) {
    violations.add(
      SeamViolation(
        'FILES-HOME',
        'no tom_webwork_* library file was found under $webworkRoot — the walk '
            'found nothing, so it proved nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam — the file editors' home (EDITORS-HOME)
// ---------------------------------------------------------------------------

/// Where the file editors, their host interface, the source editor and the
/// schema cache live, relative to the workspace root.
const fileEditorHomes = <String>[
  'app_webwork/reusable/tom_reusable_ui/lib/src/file_editor',
  'app_webwork/reusable/tom_reusable_ui/lib/src/text_editor',
  'app_webwork/reusable/tom_reusable_ui/lib/src/env_editor',
  'app_webwork/reusable/tom_reusable_ui/lib/src/yaml_editor',
  'app_webwork/reusable/tom_reusable_ui/lib/src/markdown_editor',
];

/// The `Tom`-prefixed type names and `tom`-prefixed function names
/// [fileEditorHomes] declare, read from their source.
({Set<String> types, Set<String> functions}) fileEditorNames(
  String workspaceRoot,
) {
  final type = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    r'(?:class|enum|mixin|typedef|extension\s+type)\s+(Tom[A-Z]\w*)',
    multiLine: true,
  );
  final function = RegExp(
    r'^[A-Za-z][\w<>?, ()]*\s(tom[A-Z]\w*)\s*\(',
    multiLine: true,
  );
  final types = <String>{};
  final functions = <String>{};
  for (final home in fileEditorHomes) {
    final dir = Directory(p.join(workspaceRoot, home));
    if (!dir.existsSync()) continue;
    for (final file in dir.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = stripDartComments(file.readAsStringSync());
      types.addAll(type.allMatches(source).map((m) => m.group(1)!));
      functions.addAll(function.allMatches(source).map((m) => m.group(1)!));
    }
  }
  return (types: types, functions: functions);
}

/// EDITORS-HOME: the text, `.env`, YAML and Markdown editors, the host
/// interface they reach the application through, the source editor and the
/// schema cache live in `tom_reusable_ui`; no `tom_webwork_*` library
/// declares one of them again.
///
/// The editors moved there with their tests and Webwork's copies were
/// deleted, with no re-export left behind; Webwork keeps the host
/// (`WebworkFileEditorHost`) and the rich Markdown editing over the D6 block
/// model, which name the shared types and are therefore not reported. The
/// rule is on **declarations**: naming `TomMarkdownFileEditor` is the design.
/// The names are read from the homes, so a name added there is covered the
/// day it lands. A Webwork name is the shared name bare or with `Webwork` in
/// place of `Tom` (`WebworkTextSource`, `webworkMarkdownOutline`). A type that
/// names the shared type it is called after is built on it and is not
/// reported.
List<SeamViolation> auditFileEditorHome(
  String webworkRoot,
  String workspaceRoot,
) {
  final violations = <SeamViolation>[];
  final owned = fileEditorNames(workspaceRoot);
  const anchors = {
    'TomFileEditorHost',
    'TomTextSource',
    'TomTextFileEditor',
    'TomEnvFileEditor',
    'TomYamlFileEditor',
    'TomMarkdownFileEditor',
  };
  if (!owned.types.containsAll(anchors)) {
    return [
      SeamViolation(
        'EDITORS-HOME',
        '${fileEditorHomes.length} editor homes declare none of '
            '${anchors.join(', ')} — the editors moved or were renamed, so '
            'the walk would prove nothing.',
      ),
    ];
  }
  final typeOf = <String, String>{
    for (final name in owned.types) ...{
      name: name,
      'Webwork${name.substring(3)}': name,
    },
  };
  final functionOf = <String, String>{
    for (final name in owned.functions) ...{
      name: name,
      'webwork${name.substring(3)}': name,
    },
  };
  String alternatives(Iterable<String> names) =>
      names.map(RegExp.escape).join('|');
  final declaration = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    '(?:class|enum|mixin|typedef|extension\\s+type)\\s+'
    '(${alternatives(typeOf.keys)})\\b'
    '|^[A-Za-z][\\w<>?, ()]*\\s(${alternatives(functionOf.keys)})\\s*\\(',
    multiLine: true,
  );
  var scanned = 0;
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      scanned++;
      final source = stripDartComments(file.readAsStringSync());
      for (final match in declaration.allMatches(source)) {
        final type = match.group(1);
        final name = type ?? match.group(2)!;
        final shared = type != null ? typeOf[type]! : functionOf[name]!;
        if (type != null && _delegatesTo(source, match, shared)) continue;
        violations.add(
          SeamViolation(
            'EDITORS-HOME',
            '${pubspec.name}/${p.relative(file.path, from: pubspec.directory)} '
                'declares $name; the file editors live in tom_reusable_ui as '
                '$shared, and Webwork hosts them.',
          ),
        );
      }
    }
  }
  if (scanned == 0) {
    violations.add(
      SeamViolation(
        'EDITORS-HOME',
        'no tom_webwork_* library file was found under $webworkRoot — the walk '
            'found nothing, so it proved nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam — the UI helpers' home (UI-HOME)
// ---------------------------------------------------------------------------

/// Where the notice queue and the golden harness live, relative to the
/// workspace root.
const uiHelperHomes = <String>[
  'app_webwork/reusable/tom_reusable_ui/lib/src/notices',
  'app_webwork/reusable/tom_reusable_ui/lib/src/golden',
];

/// The `Tom`-prefixed type names and `tom`-prefixed function names
/// [uiHelperHomes] declare, read from their source.
({Set<String> types, Set<String> functions}) uiHelperNames(
  String workspaceRoot,
) {
  final type = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    r'(?:class|enum|mixin|typedef|extension\s+type)\s+(Tom[A-Z]\w*)',
    multiLine: true,
  );
  final function = RegExp(
    r'^[A-Za-z][\w<>?, ()]*\s((?:tom|expectTom|loadTom|findTom|useTom)[A-Z]\w*)\s*\(',
    multiLine: true,
  );
  final types = <String>{};
  final functions = <String>{};
  for (final home in uiHelperHomes) {
    final dir = Directory(p.join(workspaceRoot, home));
    if (!dir.existsSync()) continue;
    for (final file in dir.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = stripDartComments(file.readAsStringSync());
      types.addAll(type.allMatches(source).map((m) => m.group(1)!));
      functions.addAll(function.allMatches(source).map((m) => m.group(1)!));
    }
  }
  return (types: types, functions: functions);
}

/// UI-HOME: the notice queue and the golden harness — its fonts, comparator,
/// known-red skipping, content, contrast, path and text-fit checks — live in
/// `tom_reusable_ui`; no `tom_webwork_*` library **or test** declares one of
/// them again.
///
/// They moved there with their tests and Webwork's copies were deleted, with
/// no re-export left behind. The harness lived in a test tree, so the walk
/// covers `test/` as well as `lib/`: a second contrast check written into a
/// golden suite is the copy this rule exists to catch. Webwork's own harness
/// keeps only what is Webwork's (the shell state, the clock, the known-red
/// list) under names of its own. The names are read from the homes; a Webwork
/// name is the shared name bare or with `Webwork` in place of `Tom`.
List<SeamViolation> auditUiHelperHome(
  String webworkRoot,
  String workspaceRoot,
) {
  final violations = <SeamViolation>[];
  final owned = uiHelperNames(workspaceRoot);
  const anchors = {'TomTestlogGoldenComparator', 'TomContrastFinding'};
  if (!owned.types.containsAll(anchors)) {
    return [
      SeamViolation(
        'UI-HOME',
        '${uiHelperHomes.join(' and ')} declare none of '
            '${anchors.join(', ')} — the helpers moved or were renamed, so '
            'the walk would prove nothing.',
      ),
    ];
  }
  final typeOf = <String, String>{
    for (final name in owned.types) ...{
      name: name,
      'Webwork${name.substring(3)}': name,
    },
  };
  final functionOf = <String, String>{
    for (final name in owned.functions) ...{
      name: name,
      // tomShowNotice -> webworkShowNotice; expectTomGolden ->
      // expectWebworkGolden.
      (name.startsWith('tom')
          ? 'webwork${name.substring(3)}'
          : name.replaceFirst('Tom', 'Webwork')): name,
    },
  };
  String alternatives(Iterable<String> names) =>
      names.map(RegExp.escape).join('|');
  final declaration = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    '(?:class|enum|mixin|typedef|extension\\s+type)\\s+'
    '(${alternatives(typeOf.keys)})\\b'
    '|^[A-Za-z][\\w<>?, ()]*\\s(${alternatives(functionOf.keys)})\\s*\\(',
    multiLine: true,
  );
  var scanned = 0;
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    for (final tree in ['lib', 'test']) {
      final lib = Directory(p.join(pubspec.directory, tree));
      if (!lib.existsSync()) continue;
      for (final file in lib.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        scanned++;
        final source = stripDartComments(file.readAsStringSync());
        for (final match in declaration.allMatches(source)) {
          final type = match.group(1);
          final name = type ?? match.group(2)!;
          final shared = type != null ? typeOf[type]! : functionOf[name]!;
          if (type != null && _delegatesTo(source, match, shared)) continue;
          violations.add(
            SeamViolation(
              'UI-HOME',
              '${pubspec.name}/${p.relative(file.path, from: pubspec.directory)} '
                  'declares $name; the UI helpers live in tom_reusable_ui as '
                  '$shared, and Webwork uses them.',
            ),
          );
        }
      }
    }
  }
  if (scanned == 0) {
    violations.add(
      SeamViolation(
        'UI-HOME',
        'no tom_webwork_* library or test file was found under $webworkRoot — '
            'the walk '
            'found nothing, so it proved nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam — the shared test support's home (TESTSUPPORT-HOME)
// ---------------------------------------------------------------------------

/// Where the shared test support lives, relative to the workspace root.
const testSupportHomes = <String>[
  'tom_ai/devops/tom_test_support/lib',
  'tom_ai/core/tom_core_storage/lib/src/testing',
  'tom_ai/core/tom_core_llm/lib/src/testing',
  'app_webwork/reusable/tom_reusable_ui/lib/src/testing',
];

/// What Webwork's own copies were called, mapped to the shared name that
/// replaced them. A name with no `Tom`/`tom` prefix cannot be derived from
/// the shared one, so it is listed.
const testSupportFormerNames = <String, String>{
  'findWebworkRepoRoot': 'tomFindRepositoryRoot',
  'findWorkspaceRoot': 'tomFindWorkspaceRoot',
  'workspaceZtmp': 'tomWorkspaceZtmp',
  'webworkDartCli': 'tomDartCli',
  'webworkDartFrom': 'tomDartFrom',
  'webworkDartOnPath': 'tomDartOnPath',
  'webworkMissingDartReason': 'tomMissingDartReason',
  'requireWebworkDartCli': 'requireTomDartCli',
  'pumpUntil': 'tomPumpUntil',
  'PumpUntilTimeout': 'TomPumpUntilTimeout',
  'WebworkPumpUntil': 'TomPumpUntil',
  'describeScreen': 'describeTomScreen',
  'GitHubLiveConfig': 'TomGitHubLiveConfig',
  'GitHubCredentialClass': 'TomGitHubCredentialClass',
  'classifyGitHubCredential': 'tomClassifyGitHubCredential',
  'gitHubCredentialRefusal': 'tomGitHubCredentialRefusal',
  'gitHubRepoAdminRefusal': 'tomGitHubRepoAdminRefusal',
  'liveSkipTitle': 'tomLiveSkipTitle',
  'liveSkipReason': 'tomLiveSkipReason',
  'webworkLiveEnabled': 'tomLiveEnabled',
  'MemoryRemote': 'TomMemoryRemote',
  'MemoryStorage': 'TomMemoryStorage',
  'StaleHead': 'TomStaleHead',
  'fakeAiRun': 'llmFakeRun',
};

/// The `Tom`-prefixed type and extension names and the `tom`-, `requireTom`-,
/// `describeTom`- and `llm`-prefixed function names [testSupportHomes]
/// declare, read from their source.
({Set<String> types, Set<String> functions}) testSupportNames(
  String workspaceRoot,
) {
  final type = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    r'(?:class|enum|mixin|typedef|extension(?:\s+type)?)\s+(Tom[A-Z]\w*)',
    multiLine: true,
  );
  final function = RegExp(
    r'^[A-Za-z][\w<>?, ()]*\s((?:tom|requireTom|describeTom|llm)[A-Z]\w*)\s*\(',
    multiLine: true,
  );
  final types = <String>{};
  final functions = <String>{};
  for (final home in testSupportHomes) {
    final dir = Directory(p.join(workspaceRoot, home));
    if (!dir.existsSync()) continue;
    for (final file in dir.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = stripDartComments(file.readAsStringSync());
      types.addAll(type.allMatches(source).map((m) => m.group(1)!));
      functions.addAll(function.allMatches(source).map((m) => m.group(1)!));
    }
  }
  return (types: types, functions: functions);
}

/// TESTSUPPORT-HOME: the shared test support — the roots found by landmark,
/// the Dart CLI resolver, the network wait and its `WidgetTester` binding,
/// the live-GitHub contract, the in-memory remote and the fake provider run —
/// lives in `tom_test_support`, `tom_core_storage`, `tom_core_llm` and
/// `tom_reusable_ui`; no `tom_webwork_*` library **or test** declares one of
/// them again.
///
/// They moved there with their tests and Webwork's copies were deleted, with
/// no re-export left behind. Test support lives in test trees as much as in
/// libraries, so the walk covers `test/` as well as `lib/`. The names are read
/// from the homes; a Webwork name is the shared name bare, with `Webwork` in
/// place of `Tom`, or one of [testSupportFormerNames].
List<SeamViolation> auditTestSupportHome(
  String webworkRoot,
  String workspaceRoot,
) {
  final violations = <SeamViolation>[];
  final owned = testSupportNames(workspaceRoot);
  const anchors = {'TomGitHubLiveConfig', 'TomMemoryStorage'};
  if (!owned.types.containsAll(anchors)) {
    return [
      SeamViolation(
        'TESTSUPPORT-HOME',
        '${testSupportHomes.join(', ')} declare none of '
            '${anchors.join(', ')} — the support moved or was renamed, so the '
            'walk would prove nothing.',
      ),
    ];
  }
  final formerOf = <String, String>{
    for (final entry in testSupportFormerNames.entries)
      if (owned.types.contains(entry.value) ||
          owned.functions.contains(entry.value))
        entry.key: entry.value,
  };
  final typeOf = <String, String>{
    for (final name in owned.types) ...{
      name: name,
      'Webwork${name.substring(3)}': name,
    },
    for (final entry in formerOf.entries)
      if (owned.types.contains(entry.value)) entry.key: entry.value,
  };
  final functionOf = <String, String>{
    for (final name in owned.functions) ...{
      name: name,
      // tomDartCli -> webworkDartCli; requireTomDartCli ->
      // requireWebworkDartCli.
      (name.startsWith('tom')
          ? 'webwork${name.substring(3)}'
          : name.replaceFirst('Tom', 'Webwork')): name,
    },
    for (final entry in formerOf.entries)
      if (owned.functions.contains(entry.value)) entry.key: entry.value,
  };
  String alternatives(Iterable<String> names) =>
      names.map(RegExp.escape).join('|');
  final declaration = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    '(?:class|enum|mixin|typedef|extension(?:\\s+type)?)\\s+'
    '(${alternatives(typeOf.keys)})\\b'
    '|^[A-Za-z][\\w<>?, ()]*\\s(${alternatives(functionOf.keys)})\\s*\\(',
    multiLine: true,
  );
  var scanned = 0;
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    for (final tree in ['lib', 'test']) {
      final dir = Directory(p.join(pubspec.directory, tree));
      if (!dir.existsSync()) continue;
      for (final file in dir.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        scanned++;
        final source = stripDartComments(file.readAsStringSync());
        for (final match in declaration.allMatches(source)) {
          final type = match.group(1);
          final name = type ?? match.group(2)!;
          final shared = type != null ? typeOf[type]! : functionOf[name]!;
          if (type != null && _delegatesTo(source, match, shared)) continue;
          violations.add(
            SeamViolation(
              'TESTSUPPORT-HOME',
              '${pubspec.name}/${p.relative(file.path, from: pubspec.directory)} '
                  'declares $name; the shared test support has it as '
                  '$shared, and Webwork uses that.',
            ),
          );
        }
      }
    }
  }
  if (scanned == 0) {
    violations.add(
      SeamViolation(
        'TESTSUPPORT-HOME',
        'no tom_webwork_* library or test file was found under $webworkRoot — '
            'the walk found nothing, so it proved nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 11 — reference construction is centralized (S2)
// ---------------------------------------------------------------------------

/// S2: `WebworkRef` / `WebworkChild` are constructed through core's own
/// factories, never by a literal field list in a consumer package.
///
/// The obligation is about a **future diff**, not about today's correctness:
/// D26 widens a reference to three fields, and every site that named the field
/// list is a site that has to be found and edited. S2 adds that no
/// optional-parameter compatibility shim is permitted at widening time, which
/// is what makes the survey unavoidable if the sites are spread out.
///
/// `tom_webwork_core` is exempt because it **declares** the types: the model
/// layer, the YAML codec and the D5 §2 extraction all legitimately assemble a
/// reference from parts. What a consumer wants is almost always
/// `WebworkRef.section(id)`, and the one site that did not use it —
/// `tom_webwork_calendars` resolving an event's section — is what this check
/// was written against.
List<SeamViolation> auditReferenceConstruction(String webworkRoot) {
  final violations = <SeamViolation>[];
  // A constructor *invocation* with a named-argument list, not a declaration
  // and not a type annotation: `WebworkRef(` / `WebworkChild(` followed by a
  // named argument. `WebworkRef.section(id)` is the factory and is the point.
  final literal = RegExp(r'\b(WebworkRef|WebworkChild)\s*\(\s*\w+\s*:');
  const home = 'tom_webwork_core';

  var scanned = 0;
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    if (pubspec.name == home) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    scanned++;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = stripDartComments(file.readAsStringSync());
      if (!literal.hasMatch(source)) continue;
      violations.add(
        SeamViolation(
          'S2',
          '${pubspec.name} builds a reference from a literal field list in '
              '${p.basename(file.path)}; use core\'s factory '
              '(`WebworkRef.section`), so D26\'s third field is a diff in one '
              'file rather than a survey of every package.',
        ),
      );
    }
  }

  if (scanned < 2) {
    violations.add(
      SeamViolation(
        'S2',
        'fewer than two consumer packages were scanned — the walk found almost '
            'nothing, so it proved nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 12 — one authoring path to the collaboration store (S8-A)
// ---------------------------------------------------------------------------

/// S8-A: a **human-authored** annotation write goes through
/// `WebworkAnnotationEdit`, never straight at one of D11 §3's nine mutators.
///
/// The same obligation S8 puts on the document, for the same reason. The nine
/// mutators return `Future<void>`, so a caller that reaches them directly has
/// written something with no way back — and the failure is not a missing undo
/// but a *partial* one: the D8 §7.2 board drop on a pinned card reverses the
/// half the document owns and leaves the annotation changed, which looks like
/// the undo worked.
///
/// The exemptions are the four callers that are **not** authoring, each for a
/// stated reason, and they are listed by file so that a fifth has to be argued
/// for rather than added:
///
/// * `annotation_store.dart` — declares them.
/// * `annotation_edit.dart` — *is* the authoring path.
/// * `backend_selection.dart` — the §5 migration copies a folder between
///   backends; a copy is not an edit and has no inverse a user would want.
/// * `sync_unit.dart` — §7.2 merge replay, which is the remote's writes
///   arriving, not this device's.
/// * `todo_index.dart` — the D8 §3.3 write-through. This one **is** authoring:
///   it writes through `WebworkAnnotationEdit` and hands the edit back
///   (`WebworkCollaborationTodoEdit.annotationEdit`), and its caller records
///   it on the history. It is listed because it names the mutators' store,
///   not because it goes around the path.
List<SeamViolation> auditAnnotationAuthoringPath(String webworkRoot) {
  final violations = <SeamViolation>[];
  const mutators = [
    'addComment',
    'updateComment',
    'removeComment',
    'addTodo',
    'updateTodo',
    'removeTodo',
    'addAppointment',
    'updateAppointment',
    'removeAppointment',
  ];
  const exempt = {
    'annotation_store.dart',
    'annotation_edit.dart',
    'backend_selection.dart',
    'sync_unit.dart',
    // The Issues backend's own transport: `client.addComment` is GitHub's API,
    // a different method on a different object that happens to share a name.
    'github_issue_store.dart',
  };
  final call = RegExp(r'\.(' + mutators.join('|') + r')\s*\(');

  var scanned = 0;
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      scanned++;
      if (exempt.contains(p.basename(file.path))) continue;
      final source = stripDartComments(file.readAsStringSync());
      final match = call.firstMatch(source);
      if (match == null) continue;
      violations.add(
        SeamViolation(
          'S8-A',
          '${pubspec.name} calls ${match.group(1)} directly in '
              '${p.basename(file.path)}; a human-authored annotation write goes '
              'through WebworkAnnotationEdit, which is what gives it an inverse '
              'the shell history can hold (D11 §3, D2 §7).',
        ),
      );
    }
  }

  if (scanned < 20) {
    violations.add(
      SeamViolation(
        'S8-A',
        'only $scanned library files were scanned — the walk found almost '
            'nothing, so it proved nothing.',
      ),
    );
  }
  return violations;
}

/// The line indices that lie inside a class declaring or extending
/// `WebworkAnnotationStoreBase`.
///
/// Brace-counted rather than guessed from indentation, because the question is
/// "is this declaration part of a store" and a file holds several classes.
/// `WebworkBackendMigration` has a `retireSource()` of its own — a legitimate
/// public method on a different type that happens to share the name — and a
/// file-level match reports it, which is a seam crying wolf about correct code.
Set<int> _storeBodyLines(List<String> lines) {
  final inside = <int>{};
  final header = RegExp(
    r'^(abstract\s+)?(base\s+|final\s+|sealed\s+)*class\s+'
    r'\w+[^{]*WebworkAnnotationStoreBase',
  );
  for (var i = 0; i < lines.length; i++) {
    if (!header.hasMatch(lines[i])) continue;
    var depth = 0;
    var opened = false;
    for (var j = i; j < lines.length; j++) {
      for (final ch in lines[j].split('')) {
        if (ch == '{') {
          depth++;
          opened = true;
        } else if (ch == '}') {
          depth--;
        }
      }
      inside.add(j);
      if (opened && depth <= 0) break;
    }
  }
  return inside;
}

/// **S11 — a transport hook is not an entry point** (D11 §3, woneprpc71).
///
/// `WebworkAnnotationStoreBase` splits every backend operation in two: a public
/// entry that owns the bookkeeping (`load`, `flush`, `retire`) and a hook the
/// backend implements (`loadAll`, `persist`, `retireSource`). Both halves were
/// public, both read as the operation, and a caller reaching the hook got the
/// transport without the bookkeeping — a store fully populated and not marked
/// loaded, which re-walked the whole scope on its next mutation. The first run
/// of the woneprpb20 scale suite did exactly that and reported a cold store and
/// a warm store costing the same.
///
/// `@protected` is what closes it, and it has to be on **every override**: the
/// analyzer resolves the annotation on the member actually called, so
/// annotating only the abstract declaration leaves every concrete store open.
/// That is the part a person forgets when adding a backend, and it fails
/// silently — the new store simply has a public hook nobody notices.
List<SeamViolation> auditStoreTransportHooks(String webworkRoot) {
  final violations = <SeamViolation>[];
  const hooks = ['loadAll', 'persist', 'retireSource'];
  final declaration = RegExp(
    r'^\s*Future<void> (' + hooks.join('|') + r')\s*\(',
    multiLine: true,
  );

  var found = 0;
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      if (!source.contains('WebworkAnnotationStoreBase')) continue;
      final lines = source.split('\n');
      final inStore = _storeBodyLines(lines);
      for (var i = 0; i < lines.length; i++) {
        if (!inStore.contains(i)) continue;
        if (!declaration.hasMatch(lines[i])) continue;
        found++;
        final above = lines
            .sublist(i - 3 < 0 ? 0 : i - 3, i)
            .map((l) => l.trim());
        if (above.contains('@protected')) continue;
        violations.add(
          SeamViolation(
            'S11',
            '${pubspec.name} declares ${lines[i].trim()} in '
                '${p.basename(file.path)} without @protected; a transport hook '
                'is reached through its entry point (load/flush/retire), which '
                'owns the bookkeeping the hook has none of (D11 §3).',
          ),
        );
      }
    }
  }
  if (found < 4) {
    violations.add(
      SeamViolation(
        'S11',
        'only $found transport-hook declarations were found — the base plus '
            'three backends is four at the least, so the walk proved nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 14 — one formula catalog, three callers (S28, D34 §5)
// ---------------------------------------------------------------------------

/// The D7 §3.1 catalog names, as a formula writes them.
///
/// Listed here rather than read from `formulaCatalog`, for the reason
/// [contentTypePackages] is listed: a check that derived its subject from the
/// thing under test would pass the day somebody emptied the map.
const formulaCatalogNames = <String>{
  'SUM', 'AVERAGE', 'MIN', 'MAX', 'COUNT', 'COUNTA', //
  'ROUND', 'ABS', 'INT', 'MOD', 'SQRT', 'POWER', //
  'IF', 'AND', 'OR', 'NOT', //
  'CONCAT', 'LEN', 'UPPER', 'LOWER', 'TRIM', 'LEFT', 'RIGHT', 'MID',
};

/// The one file permitted to dispatch on a catalog name, relative to
/// `tom_webwork_core`.
const formulaCatalogHome =
    'tom_ai/core/tom_core_formula/lib/src/formula_functions.dart';

/// A file is *about formulas* when it names one of these. A second catalog
/// implementation has to receive a parsed call, so it names one too.
const formulaMachinerySymbols = <String>[
  'FunctionCall',
  'FormulaNode',
  'FormulaEvaluator',
  'formulaCatalog',
  'FormulaFunction',
];

/// S28: **one formula function library, three callers** — no second dispatch
/// on a catalog name.
///
/// D34 §5 requires the 24 catalog functions to be implemented exactly once and
/// reached by the grid's evaluator, by a script's `formula` namespace and by
/// the D4rt backend's lowered expressions. S28 asks for "a static check that
/// each catalog name has one implementation site", and the shape that check
/// has to catch is a **`switch` on the function name** — which is precisely
/// what the evaluator had: `case 'SUM':` and eight siblings, an implementation
/// nobody could hold, so "the same object the catalog resolves for `SUM`" named
/// nothing.
///
/// So the rule is narrow and behavioural: among the files that **deal with
/// formulas at all**, none but the catalog's own may contain `case '<NAME>'`
/// for a catalog name. It deliberately does not forbid *mentioning* a name —
/// the script rename table maps `'sum'` to `'SUM'` and a fixture writes
/// `=SUM(A1:B2)` — because a mention is a reference and a `case` is a branch,
/// and only the second can carry semantics.
///
/// **The formula-machinery scope is a narrowing with a reason, not an
/// exemption list.** A name-only scan is ambiguous: `recurrence.dart` switches
/// on `'COUNT'`, which is the RFC 5545 RRULE keyword and has nothing to do with
/// the spreadsheet. Exempting that file would be an exception somebody has to
/// maintain; requiring the file to name a formula type is a statement about
/// what the check is *about*, and a second catalog implementation necessarily
/// names one, because it has to receive a parsed call.
///
/// **What it does not catch, stated rather than implied:** a duplicate that
/// avoids `case` — a map literal of 24 hand-written closures in a bridge, say.
/// The runtime half covers that: `WONEPRPC105-3` asserts the namespace hands
/// back the catalog's own function objects, which a parallel map could not.
///
/// Comments are stripped first, so a doc comment may still explain the rule.
List<SeamViolation> auditFormulaCatalogDispatch(
  String webworkRoot,
  String workspaceRoot,
) {
  final violations = <SeamViolation>[];
  var scanned = 0;
  var homeSeen = false;
  final home = p.normalize(p.join(workspaceRoot, formulaCatalogHome));
  final roots = <(String, String)>[
    for (final pubspec in packagesIn(webworkRoot))
      if (pubspec.name.startsWith('tom_webwork_'))
        (pubspec.name, p.join(pubspec.directory, 'lib')),
    ('tom_core_formula', p.join(workspaceRoot, formulaEngineHome)),
  ];

  for (final (package, libPath) in roots) {
    final lib = Directory(libPath);
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final isHome = p.normalize(file.absolute.path) == home;
      if (isHome) homeSeen = true;
      final source = stripDartComments(file.readAsStringSync());
      if (!formulaMachinerySymbols.any((s) => source.contains(s))) continue;
      scanned++;
      for (final name in formulaCatalogNames) {
        if (!RegExp("case\\s+'$name'").hasMatch(source)) continue;
        if (isHome) continue;
        violations.add(
          SeamViolation(
            'S28',
            '$package/${p.relative(file.path, from: p.dirname(libPath))} '
                'branches on the catalog name "$name". The 24 D7 §3.1 '
                'functions live once, in $formulaCatalogHome, and every caller '
                'dispatches through formulaCatalog — a second branch is the '
                'divergence D34 §4.4 exists to catch.',
          ),
        );
      }
    }
  }

  if (scanned < 2) {
    violations.add(
      SeamViolation(
        'S28',
        'only $scanned formula-machinery file(s) were found. At least the '
            'catalog and the evaluator name one of '
            '${formulaMachinerySymbols.join(", ")}, so a smaller number means '
            'the scope collapsed and the check proved nothing.',
      ),
    );
  }
  if (!homeSeen) {
    violations.add(
      SeamViolation(
        'S28',
        '$formulaCatalogHome was not found. The catalog moved or was renamed, so '
            'the exemption above now names a file that does not exist and the '
            'check would pass by exempting nothing.',
      ),
    );
  }
  return violations;
}

/// D35 §2: **a script presentation is derived, never listed.**
///
/// D35 §2 forbids a script from reaching the execution half of the agent tool
/// surface, because a script that could call `webwork_run_script` would make
/// the agent → script → agent call graph unbounded, defeating D31 §15's step
/// budget and D31 §3.1's atomicity. D32 §4.3.1 makes that withholding the
/// *only* thing the missing `agentsApi` registration is claimed to achieve —
/// so the guard is the whole reason the flag exists.
///
/// The guard is expressed once, as `needsExecution` on a tool, and
/// consumed once, as the filter that builds [scriptToolSetSymbol]. This audit
/// keeps the consumption single: the package that registers the script bridges
/// — the one place a script's tool set is chosen — may not name the **full**
/// registry. `tom_webwork_ai`, whose agent presentation legitimately renders
/// the whole of it, is untouched.
///
/// **Why an audit and not a test.** A test can only detect it afterwards, and
/// this one nearly did not: a bridge that rendered the full registry still
/// *refused* `webwork_run_script`, because a script context grants no execution
/// consent either — so the call failed for the wrong reason, with the wrong
/// information in the message (`E_SCRIPT_EXECUTION_DISABLED` tells a caller the
/// tool exists and that consent is all that stands between them and it, which
/// D35 §3.6 forbids). The mutation that removed the filter left the suite green
/// until the test read the refusal's code. A rule enforced only by a test that
/// subtle is a rule one edit from being gone.
///
/// Comments are stripped first, so a doc comment may still name the registry.
List<SeamViolation> auditScriptToolSet(String webworkRoot) {
  final violations = <SeamViolation>[];
  var scanned = 0;
  var derivedSeen = false;

  for (final pubspec in packagesIn(webworkRoot)) {
    if (pubspec.name != interpreterHostPackage) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      scanned++;
      final relative = p.relative(file.path, from: pubspec.directory);
      final source = stripDartComments(file.readAsStringSync());
      if (source.contains(scriptToolSetSymbol)) derivedSeen = true;
      if (!RegExp('\\b$fullToolSetSymbol\\b').hasMatch(source)) continue;
      violations.add(
        SeamViolation(
          'D35-2',
          '${pubspec.name}/$relative names $fullToolSetSymbol. A script\'s tool '
              'set is $scriptToolSetSymbol — the registry filtered by '
              'needsExecution — so the agent → script → agent guard '
              'follows the declaration rather than a second list.',
        ),
      );
    }
  }

  if (scanned == 0) {
    violations.add(
      SeamViolation(
        'D35-2',
        'no $interpreterHostPackage library files were found, so the check proved '
            'nothing. The package moved or was renamed.',
      ),
    );
  } else if (!derivedSeen) {
    violations.add(
      SeamViolation(
        'D35-2',
        '$interpreterHostPackage names $scriptToolSetSymbol nowhere. Either the '
            'script presentation stopped rendering the D35 registry, or the '
            'derived set was renamed — and in both cases this check is passing '
            'by having nothing to look at.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 25 — an agent never reaches the collaboration store (D31-16)
// ---------------------------------------------------------------------------

/// Where the agent surface lives, relative to `tom_webwork_core`.
const agentsTree = 'lib/src/agents';

/// Where the D11 collaboration store lives, relative to `tom_webwork_core`.
const collaborationTree = 'lib/src/collaboration';

/// A public top-level declaration: a type of any kind, or a `webwork…`
/// function, getter, constant or variable — written at column 0, which is
/// where the formatter puts every top-level declaration.
final _collaborationTypeDeclaration = RegExp(
  r'^(?:(?:abstract|base|final|interface|sealed|mixin)\s+)*'
  r'(?:class|enum|mixin|typedef|extension\s+type|extension)\s+([A-Za-z]\w*)',
  multiLine: true,
);
final _collaborationFunctionDeclaration = RegExp(
  r'^(?!return\b)[A-Za-z][\w<>?, ]*?\s(webwork\w*)\s*(?:[(<=]|=>)',
  multiLine: true,
);

/// D31 §10, D13 §7: **an agent does not write the collaboration store.** The
/// API mutates document sections; annotations and comments are the D11
/// sidecar's, and an agent performs no I/O there.
///
/// True by absence until this audit: nothing under [agentsTree] reached the
/// store, and nothing said it must not. The rule is stated on the two ways a
/// file can reach it — an `import`/`export` of a file under
/// [collaborationTree] (or of a barrel, which re-exports it), and a **name**
/// declared there, however it arrived. The names are discovered from the
/// store's own files rather than listed, so a store type added next year is
/// covered on the day it is declared.
///
/// Reading is refused as well as writing: a tool that could list annotations
/// would put the user's collaborators' words in front of a model, which is a
/// send D13 §4 has never been asked to authorise.
///
/// Comments are stripped, so a doc comment may still explain the rule.
List<SeamViolation> auditAgentCollaborationReach(String webworkRoot) {
  final core = p.join(webworkRoot, 'tom_webwork_core');
  return agentCollaborationViolations(
    agentsDirectory: p.join(core, agentsTree),
    collaborationDirectory: p.join(core, collaborationTree),
  );
}

/// [auditAgentCollaborationReach] over two explicit trees — the form a test
/// drives with a fixture that crosses.
List<SeamViolation> agentCollaborationViolations({
  required String agentsDirectory,
  required String collaborationDirectory,
}) {
  const seam = 'D31-16';
  final violations = <SeamViolation>[];

  final storeNames = <String>{};
  final storeFiles = <String>{};
  final collaboration = Directory(collaborationDirectory);
  if (collaboration.existsSync()) {
    for (final file
        in collaboration.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      storeFiles.add(p.normalize(p.absolute(file.path)));
      final source = stripDartComments(file.readAsStringSync());
      for (final pattern in [
        _collaborationTypeDeclaration,
        _collaborationFunctionDeclaration,
      ]) {
        for (final match in pattern.allMatches(source)) {
          storeNames.add(match.group(1)!);
        }
      }
    }
  }
  if (storeNames.isEmpty) {
    violations.add(
      const SeamViolation(
        seam,
        'no declaration was found under the collaboration store, so the check '
        'proved nothing. The store moved or was renamed.',
      ),
    );
  }

  var scanned = 0;
  final agents = Directory(agentsDirectory);
  if (agents.existsSync()) {
    for (final file in agents.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      scanned++;
      final name = p.basename(file.path);
      final text = file.readAsStringSync();
      for (final uri in directiveUris(text)) {
        // Core by package URI: a barrel re-exports the store, a `src/` path
        // reaches it when it names it. Any other package is not core.
        // Relative: exactly the store's own files.
        final reaches = uri.startsWith('package:tom_webwork_core/')
            ? !uri.startsWith('package:tom_webwork_core/src/') ||
                  uri.contains('/collaboration/')
            : !uri.contains(':') &&
                  storeFiles.contains(
                    p.normalize(p.absolute(p.join(p.dirname(file.path), uri))),
                  );
        if (!reaches) continue;
        violations.add(
          SeamViolation(
            seam,
            'agents/$name imports $uri, which reaches the collaboration store. '
            'An agent mutates document sections and performs no I/O on the '
            'collaboration store (D31 §10, D13 §7).',
          ),
        );
      }
      final source = stripDartComments(text);
      for (final symbol in storeNames) {
        if (!RegExp('\\b${RegExp.escape(symbol)}\\b').hasMatch(source)) {
          continue;
        }
        violations.add(
          SeamViolation(
            seam,
            'agents/$name names $symbol, which the collaboration store declares. '
            'An agent mutates document sections and performs no I/O on the '
            'collaboration store (D31 §10, D13 §7).',
          ),
        );
      }
    }
  }
  if (scanned == 0) {
    violations.add(
      const SeamViolation(
        seam,
        'no file was found under the agents tree, so the check proved nothing. '
        'The agent surface moved or was renamed.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 16 — a test finds its roots by landmark, not by counting (TEST-ROOT)
// ---------------------------------------------------------------------------

/// One place a source derives a directory by climbing.
class UpwardDerivation {
  const UpwardDerivation(this.line, this.text);

  /// One-based.
  final int line;
  final String text;
}

/// A quoted literal that climbs: `..` alone, or as a path segment.
final _climbingLiteral = RegExp(
  r'''r?(['"])(?:\.\.|\.\./(?:(?!\1).)*|(?:(?!\1).)*/\.\.(?:/(?:(?!\1).)*)?)\1''',
);

/// The calls whose argument is a path on this machine.
final _pathCall = RegExp(
  r'\b(?:File|Directory|Link|join|joinAll|normalize|canonicalize|absolute)'
  r'\s*\(',
);

/// Climbing from the working directory without a literal at all.
final _parentOfCurrent = RegExp(
  r'Directory\s*\.\s*current(?:\s*\.\s*absolute)?\s*\.\s*parent\b',
);

/// An interpolated working directory with a climb after it.
final _interpolatedClimb = RegExp(
  r'''\$\{?\s*Directory\.current[^'"\n]*/\.\.(?:['"/])''',
);

final _directiveLine = RegExp(r'^\s*(?:import|export|part)\s');

/// Every place [source] derives a real directory by climbing a fixed number
/// of levels.
///
/// **What is matched is the shape, not the characters.** The two dots appear
/// legitimately all over a test suite — in a directive, which the compiler
/// resolves against the file; in a locator inside a document under test,
/// which is data; in a cascade and a spread. The defect is narrower: a path
/// *on this machine*, built by counting. So a finding is a climbing literal
/// **inside the arguments of a call that takes a path** (`File`, `Directory`,
/// `join`, `normalize` and their kin), or a climb from `Directory.current` by
/// `.parent` or by interpolation.
///
/// Comments are stripped first, so a doc comment may still spell the rule out.
List<UpwardDerivation> upwardPathDerivations(String source) {
  final stripped = stripDartComments(source);
  final found = <int, String>{};

  int lineOf(int offset) =>
      '\n'.allMatches(stripped.substring(0, offset)).length + 1;
  String textOf(int line) => stripped.split('\n')[line - 1].trim();

  bool inDirective(int offset) {
    final start = stripped.lastIndexOf('\n', offset == 0 ? 0 : offset - 1) + 1;
    // A directive may wrap, so look back to the statement's first line.
    final statementStart = stripped.lastIndexOf(';', offset) + 1;
    final head = stripped.substring(
      statementStart < start ? statementStart : start,
      offset,
    );
    return _directiveLine.hasMatch(
      head.trimLeft().isEmpty
          ? stripped.substring(start, offset)
          : '${head.trimLeft()} ',
    );
  }

  for (final call in _pathCall.allMatches(stripped)) {
    final arguments = _argumentsFrom(stripped, call.end);
    for (final literal in _climbingLiteral.allMatches(arguments)) {
      final line = lineOf(call.end + literal.start);
      found[line] = textOf(line);
    }
  }
  for (final pattern in [_parentOfCurrent, _interpolatedClimb]) {
    for (final match in pattern.allMatches(stripped)) {
      if (inDirective(match.start)) continue;
      final line = lineOf(match.start);
      found[line] = textOf(line);
    }
  }

  final lines = found.keys.toList()..sort();
  return [for (final line in lines) UpwardDerivation(line, found[line]!)];
}

/// The text between the parenthesis that ends at [open] and its match.
///
/// Counts parentheses and steps over string literals, so a `)` inside a path
/// does not end the call early. Returns what is left of the source when the
/// call never closes — a syntax error is the analyzer's to report.
String _argumentsFrom(String source, int open) {
  var depth = 1;
  var i = open;
  while (i < source.length && depth > 0) {
    final c = source[i];
    if (c == "'" || c == '"') {
      i++;
      while (i < source.length && source[i] != c) {
        if (source[i] == r'\') i++;
        i++;
      }
    } else if (c == '(') {
      depth++;
    } else if (c == ')') {
      depth--;
    }
    i++;
  }
  return source.substring(open, i > source.length ? source.length : i);
}

/// No test under any `tom_webwork_*` package derives a root by counting.
///
/// `tom_test_support`'s `roots.dart` finds the repository and the workspace by
/// landmark, and is correct from any depth. A count is correct at
/// one. The
/// difference does not show as a failure: what a test reaches for up there is
/// usually optional, so a wrong root produces a skip whose stated reason is
/// untrue, which reads exactly like a pass.
///
/// Scoped to `test/`. A tool under `tool/` is run from a stated directory by
/// a stated command and imports no test support.
List<SeamViolation> auditTestRootDerivation(
  String webworkRoot,
  String workspaceRoot,
) {
  final violations = <SeamViolation>[];
  var scanned = 0;

  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final tests = Directory(p.join(pubspec.directory, 'test'));
    if (!tests.existsSync()) continue;
    final files =
        tests
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      scanned++;
      final relative = p.relative(file.path, from: webworkRoot);
      for (final found in upwardPathDerivations(file.readAsStringSync())) {
        violations.add(
          SeamViolation(
            'TEST-ROOT',
            '$relative:${found.line} derives a path by climbing — '
                '`${found.text}`. A count is right at one depth; use '
                'tomFindRepositoryRoot() or tomFindWorkspaceRoot() from '
                'package:tom_test_support/roots.dart, which are right at '
                'any.',
          ),
        );
      }
    }
  }

  if (scanned == 0) {
    violations.add(
      SeamViolation(
        'TEST-ROOT',
        'no test files were found under any tom_webwork_* package, so the '
            'check proved nothing.',
      ),
    );
    return violations;
  }

  final helper = File(
    p.join(workspaceRoot, testSupportHome, 'lib', 'roots.dart'),
  );
  if (!helper.existsSync() ||
      !helper.readAsStringSync().contains('tomFindRepositoryRoot')) {
    violations.add(
      SeamViolation(
        'TEST-ROOT',
        '$testSupportHome/lib/roots.dart does not declare '
            'tomFindRepositoryRoot, so this rule forbids a shape and points at '
            'a remedy that is not there.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 17 — one cross-cutting index contract (S5)
// ---------------------------------------------------------------------------

/// The name of the contract, and of the mixin an instance takes it through.
const indexContract = 'TomIndex';
const indexContractMixin = 'TomIndexQuery';

/// Where the contract is declared, relative to the workspace root: the shared
/// `tom_core_query` package, not a Webwork one (wave-1 reusable components
/// C.3).
const indexContractHome = 'tom_ai/core/tom_core_query/lib';

/// The instances D2 §6a's table names: the todo index (D8 §3.3), the event
/// index (D9 §5) and the backlink index (D26). Named, so that one leaving the
/// contract — renamed out of the `…Index` shape, deleted, or rewritten without
/// it — fails here by name rather than lowering a count nobody reads.
const indexContractInstances = {
  'WebworkTodoIndex',
  'WebworkEventIndex',
  'WebworkBacklinkIndex',
};

/// Every class named as an index is an instance of the one contract.
///
/// The arc requires the cross-cutting aggregations to be instances of one
/// `build` / `query` / `valueOf` contract and prohibits a bespoke one, because
/// a later specification replaces them with one dataset index: with a
/// contract that is an implementation swapped under the call sites, and
/// without one it is a rewrite of every consumer at once.
///
/// **What counts as an index** is decided by name — a class whose name ends
/// in `Index` — because the thing being prevented is somebody writing
/// `WebworkMilestoneIndex` from the nearest neighbour. It must take the
/// contract (`with TomIndexQuery<…>`, `implements TomIndex<…>`, or by
/// extending a shared `tom_core_query` class that takes it, such as
/// `TomBacklinkIndex`) and declare a `build` factory, which is the part of the contract an
/// interface cannot carry.
///
/// **Which instances must exist** is [indexContractInstances]: each has to be
/// declared, take the contract and carry `build`. A further instance that
/// keeps the rule is allowed — the contract was drawn to take one.
///
/// **The contract itself** must be declared under [indexContractHome] in
/// [workspaceRoot]; a check that found no contract proved nothing.
///
/// Comments are stripped first, so prose may name an index that does not
/// exist yet.
List<SeamViolation> auditIndexContract(
  String webworkRoot,
  String workspaceRoot,
) {
  final violations = <SeamViolation>[];
  final declaration = RegExp(
    r'^(?:abstract |final |base |sealed |interface )*class (\w+Index)\b'
    r'([^{]*)\{',
    multiLine: true,
  );
  // The contract, and every shared class that takes it — a Webwork index may
  // take the contract through one of those (`extends TomBacklinkIndex<…>`).
  final contractDir = Directory(p.join(workspaceRoot, indexContractHome));
  var contractSeen = false;
  final contractTypes = {indexContract, indexContractMixin};
  if (contractDir.existsSync()) {
    for (final file
        in contractDir.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = stripDartComments(file.readAsStringSync());
      if (RegExp('interface class $indexContract<').hasMatch(source)) {
        contractSeen = true;
      }
      for (final match in RegExp(
        r'^(?:abstract |final |base |sealed |interface )*class (\w+)'
        r'[^{]*\b(?:with|implements) (?:\w+<[^>]*>, )*'
        '(?:$indexContractMixin|$indexContract)<',
        multiLine: true,
      ).allMatches(source)) {
        contractTypes.add(match.group(1)!);
      }
    }
  }
  final instances = <String>[];
  final declared = <String>{};

  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    final files =
        lib
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final source = stripDartComments(file.readAsStringSync());
      final relative = p.relative(file.path, from: webworkRoot);
      for (final match in declaration.allMatches(source)) {
        final name = match.group(1)!;
        if (name == indexContract) continue;
        final clauses = match.group(2)!;
        declared.add(name);
        final takesContract = RegExp(
          '\\b(?:${contractTypes.join('|')})<',
        ).hasMatch(clauses);
        if (!takesContract) {
          violations.add(
            SeamViolation(
              'S5',
              '$relative declares $name, which is not an instance of '
                  '$indexContract. A cross-cutting index takes the one '
                  'contract (`with $indexContractMixin<T>`), so that its '
                  'consumers can be moved to the index that replaces it.'
                  '${indexContractInstances.contains(name) ? ' D2 §6a names '
                            '$name as one of the instances.' : ''}',
            ),
          );
          continue;
        }
        instances.add(name);
        if (!RegExp('factory $name\\.build\\(').hasMatch(source)) {
          violations.add(
            SeamViolation(
              'S5',
              '$relative declares $name with no `build` factory. `build` is '
                  'the part of the contract an interface cannot carry.',
            ),
          );
        }
      }
    }
  }

  if (!contractSeen) {
    violations.add(
      SeamViolation(
        'S5',
        'no $indexContract contract was found under '
            '${p.join(workspaceRoot, indexContractHome)}, so the check '
            'proved nothing. The contract moved or was renamed.',
      ),
    );
  } else {
    for (final name in indexContractInstances) {
      // A declared one that left the contract is reported above, at its file.
      if (declared.contains(name)) continue;
      violations.add(
        SeamViolation(
          'S5',
          'no tom_webwork_* lib/ declares $name, which D2 §6a names as an '
              'instance of $indexContract. It was renamed, removed or moved out '
              'of the walk; the contract has lost an instance or the audit its '
              'subject.',
        ),
      );
    }
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 18 — a test that spawns a child bounds itself (TEST-DEADLINE)
// ---------------------------------------------------------------------------

/// How many times its largest inner bound a spawning file's harness bound has
/// to be.
///
/// Not "larger than". A test that waits for a child is bounded twice — by the
/// wait it states and by the harness — and the harness timer starts earlier:
/// it covers `setUp`, fixture binds and every spawn before the one being
/// waited on. Equal bounds are therefore not a tie. The harness always wins,
/// abandons the body mid-wait and leaves a live child, and the failure is
/// reported by the layer that knows least about why.
const spawnDeadlineRatio = 2;

/// A direct spawn.
final _processSpawn = RegExp(r'\bProcess\s*\.\s*(?:start|run|runSync)\s*\(');

final _declaredClass = RegExp(
  r'^(?:(?:abstract|final|sealed|base|interface)\s+)*class\s+(\w+)',
  multiLine: true,
);

/// A top-level function: a return type and a name at column zero.
final _declaredFunction = RegExp(
  r'^[A-Za-z_][\w<>?,\[\]. ]*?\s+(\w+)\s*(?:<[^>\n]*>)?\(',
  multiLine: true,
);

const _notAFunction = {'if', 'for', 'while', 'switch', 'return', 'await'};

final _libraryTimeout = RegExp(r'^@Timeout\s*\(', multiLine: true);
final _durationArguments = RegExp(r'(?:const\s+)?Duration\s*\(');
final _durationPart = RegExp(
  r'\b(hours|minutes|seconds|milliseconds)\s*:\s*(\d+)',
);
final _innerLiteral = RegExp(
  r'\b\w*[sS]tartupTimeout\s*:\s*|\.timeout\s*\(\s*',
);
final _testCall = RegExp(r'\b(?:test|testWidgets)\s*\(');
final _perTestTimeout = RegExp(r'\btimeout\s*:\s*(?:const\s+)?Timeout\s*\(');

/// The duration written at the head of [text], when it is a `Duration(...)`
/// of whole literal parts. Null for anything computed.
Duration? _leadingDuration(String text) {
  final head = _durationArguments.matchAsPrefix(text.trimLeft());
  if (head == null) return null;
  final trimmed = text.trimLeft();
  final arguments = _argumentsFrom(trimmed, head.end);
  var total = Duration.zero;
  var parts = 0;
  for (final part in _durationPart.allMatches(arguments)) {
    final amount = int.parse(part.group(2)!);
    total += switch (part.group(1)!) {
      'hours' => Duration(hours: amount),
      'minutes' => Duration(minutes: amount),
      'seconds' => Duration(seconds: amount),
      _ => Duration(milliseconds: amount),
    };
    parts++;
  }
  return parts == 0 ? null : total;
}

/// The names a file that spawns declares: its classes and its top-level
/// functions.
///
/// By file rather than by declaration. Attributing a spawn to the one
/// function that holds it needs a parser; attributing it to the file needs
/// none and errs in the direction that costs a one-line annotation rather
/// than the one that misses a child.
Set<String> _declaredNames(String stripped) => {
  for (final match in _declaredClass.allMatches(stripped)) match.group(1)!,
  for (final match in _declaredFunction.allMatches(stripped))
    if (!_notAFunction.contains(match.group(1))) match.group(1)!,
};

/// What one test file does about children, read from its source.
class SpawningTestFile {
  SpawningTestFile({
    required this.path,
    required this.direct,
    required this.through,
  });

  /// Relative to the repository.
  final String path;

  /// Whether the file itself calls `Process.start`/`run`/`runSync`.
  final bool direct;

  /// The spawning declarations the file names, from any package.
  final List<String> through;
}

/// The `lib/` folders of the packages a `tom_webwork_*` package takes by
/// `path:` from outside [webworkRoot] — the shared packages Webwork code moved
/// into, whose declarations a Webwork test still calls.
List<String> externalPathLibraries(String webworkRoot) {
  final root = p.normalize(p.absolute(webworkRoot));
  final found = <String>{};
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    for (final path in pubspec.pathDependencies.values) {
      final dir = p.normalize(p.absolute(p.join(pubspec.directory, path)));
      if (p.isWithin(root, dir)) continue;
      final lib = p.join(dir, 'lib');
      if (Directory(lib).existsSync()) found.add(lib);
    }
  }
  return found.toList()..sort();
}

/// Every test file under a `tom_webwork_*` package that starts a child —
/// itself, or by naming something that does.
///
/// **The indirect half is the point.** A suite that builds a transport which
/// spawns a server contains no `Process.` at all, and it was exactly such a
/// file the original flake was reported in. So the detector is not a marker
/// naming one class: every `lib/` and test-support file that spawns
/// contributes the names it declares, and a test that calls one of them is a
/// spawning test, whichever package either lives in.
List<SpawningTestFile> spawningTestFiles(String webworkRoot) {
  final packages = [
    for (final pubspec in packagesIn(webworkRoot))
      if (pubspec.name.startsWith('tom_webwork_')) pubspec,
  ];

  List<File> dartFilesIn(String directory) {
    final dir = Directory(directory);
    if (!dir.existsSync()) return const [];
    return dir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
  }

  final spawners = <String>{};
  final sources = [
    for (final package in packages) ...[
      ...dartFilesIn(p.join(package.directory, 'lib')),
      ...dartFilesIn(p.join(package.directory, 'test')),
    ],
    // A transport that moved to a shared package still spawns for the
    // Webwork test that builds it.
    for (final dir in externalPathLibraries(webworkRoot)) ...dartFilesIn(dir),
  ];
  for (final file in sources) {
    if (file.path.endsWith('_test.dart')) continue;
    final stripped = stripDartComments(file.readAsStringSync());
    if (_processSpawn.hasMatch(stripped)) {
      spawners.addAll(_declaredNames(stripped));
    }
  }
  final naming = spawners.isEmpty
      ? null
      : RegExp('\\b(${spawners.map(RegExp.escape).join('|')})\\s*\\(');

  final found = <SpawningTestFile>[];
  for (final package in packages) {
    for (final file in dartFilesIn(p.join(package.directory, 'test'))) {
      if (!file.path.endsWith('_test.dart')) continue;
      final stripped = stripDartComments(file.readAsStringSync());
      final direct = _processSpawn.hasMatch(stripped);
      final through = naming == null
          ? const <String>[]
          : ({for (final m in naming.allMatches(stripped)) m.group(1)!}.toList()
              ..sort());
      if (!direct && through.isEmpty) continue;
      found.add(
        SpawningTestFile(
          path: p.relative(file.path, from: webworkRoot).replaceAll(r'\', '/'),
          direct: direct,
          through: through,
        ),
      );
    }
  }
  return found;
}

/// The value of the constant [name], searched for in [sources].
Duration? _constantDuration(String name, Iterable<String> sources) {
  final declaration = RegExp('\\b${RegExp.escape(name)}\\s*=\\s*');
  for (final source in sources) {
    for (final match in declaration.allMatches(source)) {
      final value = _leadingDuration(source.substring(match.end));
      if (value != null) return value;
    }
  }
  return null;
}

/// The inner bounds [text] states: every `…startupTimeout:` argument and
/// every `.timeout(…)` call. [unread] collects the ones that could not be
/// evaluated.
List<Duration> _innerBounds(
  String text,
  Iterable<String> constants,
  List<String> unread,
) {
  final bounds = <Duration>[];
  for (final match in _innerLiteral.allMatches(text)) {
    final rest = text.substring(match.end);
    final literal = _leadingDuration(rest);
    if (literal != null) {
      bounds.add(literal);
      continue;
    }
    final identifier = RegExp(r'^([A-Za-z_]\w*)\b').firstMatch(rest);
    final resolved = identifier == null
        ? null
        : _constantDuration(identifier.group(1)!, constants);
    if (resolved != null) {
      bounds.add(resolved);
    } else {
      unread.add(rest.split('\n').first.trim());
    }
  }
  return bounds;
}

Duration? _largest(Iterable<Duration> durations) =>
    durations.isEmpty ? null : durations.reduce((a, b) => a > b ? a : b);

/// Every test file that spawns a child states a library-level harness bound,
/// and every harness bound is at least [spawnDeadlineRatio] times the largest
/// wait it covers.
///
/// Three findings:
///
/// * a spawning file with no `@Timeout(Duration(…))` on its library — it runs
///   under the runner's default, which nobody chose;
/// * a library bound below the ratio for the file's largest inner bound;
/// * a per-test `timeout:` below the ratio for an inner bound stated in that
///   same test, since a per-test bound replaces the library's.
///
/// An inner bound is a `…startupTimeout:` argument or a `.timeout(…)` call.
/// One that cannot be evaluated is a finding too: a bound the check cannot
/// read is a bound it did not check.
List<SeamViolation> auditSpawnDeadlines(String webworkRoot) {
  final violations = <SeamViolation>[];
  final spawning = spawningTestFiles(webworkRoot);

  if (spawning.isEmpty) {
    return [
      SeamViolation(
        'TEST-DEADLINE',
        'no test file that spawns a child was found under any tom_webwork_* '
            'package, so the check proved nothing.',
      ),
    ];
  }
  if (spawning.every((file) => file.through.isEmpty)) {
    violations.add(
      SeamViolation(
        'TEST-DEADLINE',
        'no test file was found to spawn through a declaration, only '
            'directly — the indirect half of the detector matched nothing.',
      ),
    );
  }

  final constantsByPackage = <String, List<String>>{};
  List<String> constantsFor(String package) =>
      constantsByPackage.putIfAbsent(package, () {
        final sources = <String>[];
        for (final sub in [
          p.join(webworkRoot, package, 'test'),
          p.join(webworkRoot, package, 'lib'),
          ...externalPathLibraries(webworkRoot),
        ]) {
          final dir = Directory(sub);
          if (!dir.existsSync()) continue;
          for (final file in dir.listSync(recursive: true).whereType<File>()) {
            if (file.path.endsWith('.dart')) {
              sources.add(stripDartComments(file.readAsStringSync()));
            }
          }
        }
        return sources;
      });

  String seconds(Duration d) => '${d.inMilliseconds / 1000}s';

  for (final file in spawning) {
    final source = File(p.join(webworkRoot, file.path)).readAsStringSync();
    final stripped = stripDartComments(source);
    final constants = constantsFor(file.path.split('/').first);
    final how = file.direct
        ? 'spawns a child'
        : 'spawns a child through ${file.through.join(', ')}';

    final annotation = _libraryTimeout.firstMatch(stripped);
    final library = annotation == null
        ? null
        : _leadingDuration(_argumentsFrom(stripped, annotation.end));
    if (library == null) {
      violations.add(
        SeamViolation(
          'TEST-DEADLINE',
          '${file.path} $how and ${annotation == null ? 'declares no '
                        'library-level @Timeout' : 'declares a library-level '
                        '@Timeout that is not a Duration of literal parts'}. Add '
              '`@Timeout(Duration(seconds: N))` above its `library;`, with N '
              'at least $spawnDeadlineRatio times the longest wait it states.',
        ),
      );
      continue;
    }

    final unread = <String>[];
    final largest = _largest(_innerBounds(stripped, constants, unread));
    for (final text in unread) {
      violations.add(
        SeamViolation(
          'TEST-DEADLINE',
          '${file.path} states a wait the check cannot read — `$text`. Write '
              'it as a Duration of literal parts, or as a constant declared as '
              'one.',
        ),
      );
    }
    if (largest != null && library < largest * spawnDeadlineRatio) {
      violations.add(
        SeamViolation(
          'TEST-DEADLINE',
          '${file.path}: its harness bound ${seconds(library)} is not '
              '$spawnDeadlineRatio times its longest wait ${seconds(largest)}, '
              'so that wait can never be the one that fires.',
        ),
      );
    }

    for (final call in _testCall.allMatches(stripped)) {
      final arguments = _argumentsFrom(stripped, call.end);
      final own = _perTestTimeout.firstMatch(arguments);
      if (own == null) continue;
      final bound = _leadingDuration(_argumentsFrom(arguments, own.end));
      if (bound == null) continue;
      final inner = _largest(_innerBounds(arguments, constants, []));
      if (inner != null && bound < inner * spawnDeadlineRatio) {
        final line =
            '\n'.allMatches(stripped.substring(0, call.start)).length + 1;
        violations.add(
          SeamViolation(
            'TEST-DEADLINE',
            '${file.path}:$line: the test\'s own timeout ${seconds(bound)} is '
                'not $spawnDeadlineRatio times the wait ${seconds(inner)} it '
                'states.',
          ),
        );
      }
    }
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 19 — nothing here reaches into the AI-state layer (AI-STATE)
// ---------------------------------------------------------------------------

/// The AI-state layer's folder name, assembled so that this file does not
/// itself contain it.
final aiStateFolder = ['_', 'ai'].join();

/// The folder named as a path segment or a bare word — not as part of an
/// identifier such as a field called `_aiTransports`, nor of a package name.
final _aiStateReference = RegExp(
  '(?<![A-Za-z0-9_])${RegExp.escape(aiStateFolder)}(?![A-Za-z0-9_])',
);

const _sourceExtensions = {
  '.dart',
  '.yaml',
  '.yml',
  '.json',
  '.sh',
  '.ps1',
  '.js',
  '.mjs',
  '.cjs',
  '.py',
  '.cc',
  '.cpp',
  '.h',
  '.swift',
  '.cmake',
  '.txt',
};

const _generatedDirectories = {
  '.git',
  '.dart_tool',
  'build',
  'node_modules',
  'ephemeral',
  '.idea',
  'Pods',
  '.symlinks',
};

/// No code, test, tool or build file in this repository names the workspace's
/// AI-state folder.
///
/// The repository is code and can be cloned on its own. The AI-state layer is
/// a different repository, mounted beside it on a workstation and absent
/// anywhere else, and it holds plans and specifications rather than anything a
/// build consumes. A test that reads it passes or skips depending on where it
/// was run, and a build step that reads it does not build elsewhere. A check
/// that needs both is a workspace script, which is the only thing that sees
/// both.
///
/// Comments count: a comment that gives a path into that layer is a pointer
/// somebody follows. Markdown does not — a README may say where a
/// specification lives.
List<SeamViolation> auditAiStateIndependence(String webworkRoot) {
  final violations = <SeamViolation>[];
  var scanned = 0;

  void walk(Directory directory) {
    final entries = directory.listSync(followLinks: false)
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final entry in entries) {
      final name = p.basename(entry.path);
      if (entry is Directory) {
        if (!_generatedDirectories.contains(name)) walk(entry);
        continue;
      }
      if (entry is! File) continue;
      if (!_sourceExtensions.contains(p.extension(name))) continue;
      if (name == 'pubspec.lock') continue;
      final String text;
      try {
        text = entry.readAsStringSync();
      } on FileSystemException {
        continue; // Not text.
      }
      scanned++;
      final lines = text.split('\n');
      for (var i = 0; i < lines.length; i++) {
        if (!_aiStateReference.hasMatch(lines[i])) continue;
        violations.add(
          SeamViolation(
            'AI-STATE',
            '${p.relative(entry.path, from: webworkRoot)}:${i + 1} names the '
                'AI-state folder — `${lines[i].trim()}`. Nothing in this '
                'repository reads, writes or points into that layer; a check '
                'that needs it is a workspace script.',
          ),
        );
      }
    }
  }

  final root = Directory(webworkRoot);
  if (root.existsSync()) walk(root);
  if (scanned == 0) {
    violations.add(
      SeamViolation(
        'AI-STATE',
        'no source file was found under $webworkRoot, so the check proved '
            'nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 24 — core's public names carry the `Webwork` prefix (PREFIX)
// ---------------------------------------------------------------------------

/// The entry points whose export namespace the prefix rule covers: all four
/// of core's libraries, relative to `tom_webwork_core`.
const prefixedEntryPoints = <String>[
  'lib/tom_webwork_core.dart',
  'lib/tom_webwork_kdbx.dart',
  'lib/tom_webwork_github.dart',
  'lib/tom_webwork_io.dart',
];

/// A public name another specification fixes, and so keeps without the
/// prefix (D2 §1.1), matched exactly.
class PrefixExemption {
  const PrefixExemption(this.name, this.source);

  final String name;

  /// The specification section that fixes the name.
  final String source;

  bool covers(String declared) => declared == name;
}

/// The one list of exemptions. D2 §1.1 states the same list in prose; a name
/// added here is a spec decision, and one that no longer matches a declared
/// name fails the audit, so the list cannot outlive what it exempts.
const prefixExemptions = <PrefixExemption>[
  // D32 — the scripting environment's types, under the names D32 gives them.
  PrefixExemption('ScriptProfile', 'D32 §4.3'),
  PrefixExemption('ScriptingPermissionSet', 'D32 §4.3, §4.3.2'),
  PrefixExemption('ScriptPermissions', 'D32 §4.3.1'),
  PrefixExemption('ScriptRunStatus', 'D32 §4.5'),
  PrefixExemption('ScriptRunRecord', 'D32 §4.5, §7.6'),
];

/// One public top-level declaration in an entry point's export namespace.
class PublicDeclaration {
  const PublicDeclaration(this.name, this.kind, this.file);

  final String name;

  /// `class`, `mixin`, `enum`, `extension`, `typedef`, `function`, `getter`
  /// or `setter`.
  final String kind;

  /// The declaring file.
  final String file;

  bool get isType =>
      const {'class', 'mixin', 'enum', 'extension', 'typedef'}.contains(kind);
}

/// [source] with its comments removed and everything else — string literals
/// included — kept, newlines and all.
///
/// [stripDartComments] reads a string as running to the next quote of its
/// kind, which is right for the prose scans it serves and wrong for a
/// structural one: `'"${v.replaceAll('"', '""')}"'` ends early there, and
/// every comment after it is read as code. This one follows an
/// interpolation's braces, so a quote inside `${…}` does not end the string.
String dartCodeWithoutComments(String source) {
  final s = source;
  final out = StringBuffer();
  late final int Function(int, bool) code;

  int string(int i) {
    final raw = i > 0 && (s[i - 1] == 'r' || s[i - 1] == 'R');
    final quote = s[i];
    final terminator = s.startsWith(quote * 3, i) ? quote * 3 : quote;
    out.write(terminator);
    i += terminator.length;
    while (i < s.length && !s.startsWith(terminator, i)) {
      if (!raw && s[i] == r'\' && i + 1 < s.length) {
        out.write(s.substring(i, i + 2));
        i += 2;
        continue;
      }
      if (!raw && s.startsWith(r'${', i)) {
        out.write(r'${');
        i = code(i + 2, true);
        continue;
      }
      out.write(s[i]);
      i++;
    }
    if (i < s.length) out.write(terminator);
    return i + terminator.length;
  }

  code = (int i, bool untilBrace) {
    var depth = 0;
    while (i < s.length) {
      final c = s[i];
      if (s.startsWith('//', i)) {
        while (i < s.length && s[i] != '\n') {
          i++;
        }
        continue;
      }
      if (s.startsWith('/*', i)) {
        var nesting = 0;
        while (i < s.length) {
          if (s.startsWith('/*', i)) {
            nesting++;
            i += 2;
          } else if (s.startsWith('*/', i)) {
            i += 2;
            if (--nesting == 0) break;
          } else {
            if (s[i] == '\n') out.write('\n');
            i++;
          }
        }
        continue;
      }
      if (c == "'" || c == '"') {
        i = string(i);
        continue;
      }
      if (untilBrace) {
        if (c == '{') depth++;
        if (c == '}') {
          if (depth == 0) {
            out.write('}');
            return i + 1;
          }
          depth--;
        }
      }
      out.write(c);
      i++;
    }
    return i;
  };

  code(0, false);
  return out.toString();
}

/// The top-level declarations of [source], public and private, in order.
///
/// A scanner rather than a line pattern, because the declarations a line
/// pattern misses are exactly the awkward ones: a return type on the line
/// above its function, a record return type, a named-parameter brace that is
/// not a body, a brace inside a string. Comments go first; strings, including
/// interpolations, are skipped as units; a body is skipped by balance; what is
/// left at the top level is a header, classified by its keyword.
List<({String name, String kind})> topLevelDeclarations(String source) {
  final s = dartCodeWithoutComments(source);
  final found = <({String name, String kind})>[];

  // Index just past the bracket that closes the one opening at its argument;
  // declared first because a string's interpolation and a bracket's string
  // each skip the other.
  late final int Function(int) skipBalanced;

  // Index just past the string literal opening at [i].
  int skipString(int i) {
    final raw = i > 0 && (s[i - 1] == 'r' || s[i - 1] == 'R');
    final quote = s[i];
    final triple = s.startsWith(quote * 3, i);
    final terminator = triple ? quote * 3 : quote;
    i += terminator.length;
    while (i < s.length && !s.startsWith(terminator, i)) {
      if (!raw && s[i] == r'\') {
        i += 2;
        continue;
      }
      if (!raw && s.startsWith(r'${', i)) {
        i = skipBalanced(i + 1);
        continue;
      }
      i++;
    }
    return i + terminator.length;
  }

  skipBalanced = (int i) {
    var depth = 0;
    while (i < s.length) {
      final c = s[i];
      if (c == "'" || c == '"') {
        i = skipString(i);
        continue;
      }
      if (c == '{' || c == '(' || c == '[') depth++;
      if (c == '}' || c == ')' || c == ']') {
        depth--;
        if (depth == 0) return i + 1;
      }
      i++;
    }
    return i;
  };

  // Index just past the `;` that ends the expression starting at [i].
  int skipToSemicolon(int i) {
    while (i < s.length) {
      final c = s[i];
      if (c == "'" || c == '"') {
        i = skipString(i);
      } else if (c == '{' || c == '(' || c == '[') {
        i = skipBalanced(i);
      } else if (c == ';') {
        return i + 1;
      } else {
        i++;
      }
    }
    return i;
  }

  final typeHeader = RegExp(
    r'^(?:(?:abstract|base|final|sealed|interface|mixin)\s+)*class\s+(\w+)'
    r'|^(?:base\s+)?mixin\s+(\w+)'
    r'|^enum\s+(\w+)'
    r'|^extension\s+type\s+(?:const\s+)?(\w+)'
    r'|^extension\s+(?!on\b)(\w+)'
    r'|^typedef\s+(\w+)',
  );
  const typeKinds = [
    'class', 'mixin', 'enum', 'extension', 'extension', 'typedef', //
  ];
  final directive = RegExp(r'^(?:library|import|export|part)\b');
  final accessor = RegExp(r'\b(get|set)\s+(\w+)\s*$');
  // A generic function's own type parameters sit between its name and the
  // list: `List<T> merge<T>(`. They may nest one level (`<K, List<V>>`) and
  // never span a `>` — so a return type's arguments are not read as the
  // function's and its type name as the function's name.
  final parameterList = RegExp(
    r'([A-Za-z_$][\w$]*)\s*(?:<(?:[^()<>]|<[^()<>]*>)*>)?\s*\(',
  );

  String withoutAnnotations(String header) {
    var h = header.trimLeft();
    while (h.startsWith('@')) {
      final name = RegExp(r'^@[\w.]+').firstMatch(h)!;
      h = h.substring(name.end).trimLeft();
      if (h.startsWith('(')) {
        var depth = 0;
        var j = 0;
        for (; j < h.length; j++) {
          if (h[j] == '(') depth++;
          if (h[j] == ')' && --depth == 0) break;
        }
        h = h.substring(j + 1).trimLeft();
      }
    }
    return h.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  void classify(String rawHeader, {required bool initializer}) {
    final header = withoutAnnotations(rawHeader);
    if (header.isEmpty || directive.hasMatch(header)) return;
    final type = typeHeader.firstMatch(header);
    if (type != null) {
      for (var g = 1; g <= typeKinds.length; g++) {
        final name = type.group(g);
        if (name != null) {
          found.add((name: name, kind: typeKinds[g - 1]));
          return;
        }
      }
    }
    if (initializer) return; // a variable
    // The parameter list is the first `name(` at bracket depth 0 that is not
    // a function type — a record return type opens with a parenthesis too.
    RegExpMatch? call;
    for (final m in parameterList.allMatches(header)) {
      final before = header.substring(0, m.start);
      final depth =
          '('.allMatches(before).length - ')'.allMatches(before).length;
      if (depth == 0 && m.group(1) != 'Function') {
        call = m;
        break;
      }
    }
    final signature = call == null
        ? header
        : header.substring(0, call.start + call.group(1)!.length);
    final asAccessor = accessor.firstMatch(signature);
    if (asAccessor != null) {
      found.add((
        name: asAccessor.group(2)!,
        kind: asAccessor.group(1) == 'get' ? 'getter' : 'setter',
      ));
      return;
    }
    if (call != null) found.add((name: call.group(1)!, kind: 'function'));
  }

  final header = StringBuffer();
  var i = 0;
  while (i < s.length) {
    final c = s[i];
    if (c == "'" || c == '"') {
      final end = skipString(i);
      header.write(s.substring(i, end));
      i = end;
    } else if (c == '(' || c == '[') {
      final end = skipBalanced(i);
      header.write(s.substring(i, end));
      i = end;
    } else if (c == '{') {
      classify(header.toString(), initializer: false);
      header.clear();
      i = skipBalanced(i);
    } else if (c == ';') {
      classify(header.toString(), initializer: false);
      header.clear();
      i++;
    } else if (s.startsWith('=>', i)) {
      classify(header.toString(), initializer: false);
      header.clear();
      i = skipToSemicolon(i + 2);
    } else if (c == '=') {
      classify(header.toString(), initializer: true);
      header.clear();
      i = skipToSemicolon(i + 1);
    } else {
      header.write(c);
      i++;
    }
  }
  return found;
}

final _exportDirective = RegExp(
  r'''^\s*export\s+(['"])([^'"]+)\1([^;]*);''',
  multiLine: true,
);
final _partDirective = RegExp(
  r'''^\s*part\s+(['"])([^'"]+)\1\s*;''',
  multiLine: true,
);

/// The public declarations [entryPoint] exports, keyed by name: its own,
/// its parts', and those of every file it re-exports within its package,
/// with `show` / `hide` applied.
///
/// A `package:` export of another package is not followed. Those names are
/// that package's — `tom_webwork_kdbx.dart` re-exports `kdbx`'s `KdbxFile`
/// so that a consumer does not import the library directly — and cannot be
/// renamed here.
Map<String, PublicDeclaration> exportedDeclarationsOf(String entryPoint) {
  final context = _PackageContext.of(entryPoint);
  final visiting = <String>{};

  Map<String, PublicDeclaration> namespaceOf(String file) {
    final path = p.normalize(p.absolute(file));
    final handle = File(path);
    if (!handle.existsSync() || !visiting.add(path)) return const {};
    final source = handle.readAsStringSync();
    final stripped = dartCodeWithoutComments(source);
    final names = <String, PublicDeclaration>{};
    void declareFrom(String declaringFile, String text) {
      for (final d in topLevelDeclarations(text)) {
        if (d.name.startsWith('_')) continue;
        names.putIfAbsent(
          d.name,
          () => PublicDeclaration(d.name, d.kind, declaringFile),
        );
      }
    }

    declareFrom(path, source);
    for (final part in _partDirective.allMatches(stripped)) {
      final partFile = p.normalize(p.join(p.dirname(path), part.group(2)!));
      if (File(partFile).existsSync()) {
        declareFrom(partFile, File(partFile).readAsStringSync());
      }
    }
    for (final export in _exportDirective.allMatches(stripped)) {
      final uri = export.group(2)!;
      String? target;
      final selfPrefix = context == null ? null : 'package:${context.name}/';
      if (selfPrefix != null && uri.startsWith(selfPrefix)) {
        target = p.join(
          context!.libDirectory,
          uri.substring(selfPrefix.length),
        );
      } else if (!uri.contains(':')) {
        target = p.join(p.dirname(path), uri);
      }
      if (target == null) continue;
      var exported = namespaceOf(target);
      final combinators = export.group(3)!;
      for (final c in RegExp(
        r'\b(show|hide)\b([^;]*?)(?=\b(?:show|hide)\b|$)',
      ).allMatches(combinators)) {
        final listed = {for (final n in c.group(2)!.split(',')) n.trim()}
          ..remove('');
        exported = {
          for (final e in exported.entries)
            if (listed.contains(e.key) == (c.group(1) == 'show'))
              e.key: e.value,
        };
      }
      for (final e in exported.entries) {
        names.putIfAbsent(e.key, () => e.value);
      }
    }
    visiting.remove(path);
    return names;
  }

  return namespaceOf(entryPoint);
}

/// Every public top-level declaration core exports carries the `Webwork`
/// prefix — `Webwork` on a type, `webwork` on a function — unless another
/// specification fixes its name (D2 §1.1, §1.2).
///
/// By export rather than by file: the rule is about the API a consumer meets,
/// so a public helper in `lib/src` that no entry point exports is not in it,
/// and a name that becomes exported tomorrow is. Private names and members
/// are out of scope; a member is named by the type that holds it.
///
/// Three guards keep the rule honest. A missing entry point fails rather than
/// contributing nothing. A walk that finds no declaration fails, because then
/// the scanner, not the API, changed. And an exemption that no longer matches
/// a declared name fails, so the list cannot keep a name alive after the type
/// it excused is gone.
List<SeamViolation> auditPublicPrefix(String webworkRoot) {
  final violations = <SeamViolation>[];
  final core = p.join(webworkRoot, 'tom_webwork_core');
  final declared = <String, PublicDeclaration>{};
  for (final entryPoint in prefixedEntryPoints) {
    final file = p.join(core, entryPoint);
    if (!File(file).existsSync()) {
      violations.add(
        SeamViolation(
          'PREFIX',
          'tom_webwork_core: entry point $entryPoint does not exist, so its '
              'exports were not checked.',
        ),
      );
      continue;
    }
    for (final e in exportedDeclarationsOf(file).entries) {
      declared.putIfAbsent(e.key, () => e.value);
    }
  }
  if (declared.isEmpty) {
    violations.add(
      SeamViolation(
        'PREFIX',
        'no public declaration was found behind core\'s entry points under '
            '$webworkRoot, so the check proved nothing.',
      ),
    );
    return violations;
  }

  final used = <PrefixExemption>{};
  final names = declared.keys.toList()..sort();
  for (final name in names) {
    final d = declared[name]!;
    final prefix = d.isType ? 'Webwork' : 'webwork';
    if (name.startsWith(prefix)) continue;
    final exemption = prefixExemptions.where((e) => e.covers(name)).firstOrNull;
    if (exemption != null) {
      used.add(exemption);
      continue;
    }
    violations.add(
      SeamViolation(
        'PREFIX',
        '${p.relative(d.file, from: webworkRoot)} exports the ${d.kind} $name '
            'without the `$prefix` prefix. Every public name core exports '
            'carries it (D2 §1.2); a name another specification fixes is listed '
            'in prefixExemptions and in D2 §1.1.',
      ),
    );
  }
  for (final exemption in prefixExemptions) {
    if (used.contains(exemption)) continue;
    violations.add(
      SeamViolation(
        'PREFIX',
        'the exemption for ${exemption.name} '
            '(${exemption.source}) matches no unprefixed name core exports. '
            'Remove it here and in D2 §1.1.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 26 — the DOM reaches no store, no codec and no model-internal member
// (S27)
// ---------------------------------------------------------------------------

/// The scripting tree, relative to `tom_webwork_core`.
const scriptingTree = 'lib/src/scripting';

/// The trees the scripting tree may not import, relative to `tom_webwork_core`:
/// the D3 bundle store and the YAML codec.
const domForbiddenTrees = <String>['lib/src/store', 'lib/src/yaml'];

/// The model files whose `@internal` members are the section's private state —
/// the setters the mutation API applies a change through, and the adopt /
/// restore entries the loader, the merge and the undo stack use.
const modelInternalHomes = <String>[
  'lib/src/model/section.dart',
  'lib/src/model/document.dart',
];

/// The names a file declares directly under an `@internal` annotation.
///
/// Discovered rather than listed, for the reason D31-16 discovers the store's
/// declarations: a member made `@internal` later is covered the day it is
/// annotated, and a list kept here would be a second place to remember it.
List<String> internalMemberNames(String source) {
  final names = <String>[];
  final lines = source.split('\n');
  final accessor = RegExp(r'^\s*(?:set|get)\s+(\w+)');
  final callable = RegExp(r'(\w+)\s*\(');
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].trim() != '@internal') continue;
    var j = i + 1;
    while (j < lines.length && lines[j].trim().startsWith('@')) {
      j++;
    }
    if (j >= lines.length) break;
    final line = lines[j];
    final match = accessor.firstMatch(line) ?? callable.firstMatch(line);
    if (match != null) names.add(match.group(1)!);
  }
  return names;
}

/// **S27 — the DOM is a façade, and only a façade.**
///
/// §8 asks for "a static check that every DOM mutation resolves to a D2
/// mutation-API call, and that no `WebworkDom` type reaches a store or a
/// section's private state". The first half is [auditWritePath], product-wide.
/// This is the second half, on the tree the DOM lives in:
///
/// * **No import from `lib/src/store/` or `lib/src/yaml/`.** A DOM that could
///   reach the bundle store could persist around the D2 save path, and one
///   that could reach the section codec could decode a section into existence
///   — a write that never passed the mutation API and has no inverse. Core's
///   own barrel is refused for the same reason, because it re-exports both.
/// * **No model-internal member.** The `@internal` setters on a section
///   (`applyContent`, …) and the adopt / restore entries on a document are how
///   the mutation API, the loader and the undo stack change state *without*
///   recording; a DOM call reaching one is a mutation with no inverse. The
///   names are discovered from [modelInternalHomes], so a new one is covered
///   the day it is annotated.
///
/// Comments are stripped first, so a doc comment may still explain the rule.
List<SeamViolation> auditDomReach(String webworkRoot) {
  final violations = <SeamViolation>[];
  final core = p.join(webworkRoot, 'tom_webwork_core');
  final tree = Directory(p.join(core, scriptingTree));

  final internals = <String>{};
  for (final home in modelInternalHomes) {
    final file = File(p.join(core, home));
    if (!file.existsSync()) continue;
    internals.addAll(internalMemberNames(file.readAsStringSync()));
  }

  var scanned = 0;
  if (tree.existsSync()) {
    final directive = RegExp(
      r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
      multiLine: true,
    );
    for (final file in tree.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      scanned++;
      final relative = p.relative(file.path, from: core);
      final source = stripDartComments(file.readAsStringSync());
      for (final match in directive.allMatches(source)) {
        final uri = match.group(1)!;
        String? reached;
        if (uri.startsWith('package:tom_webwork_core/')) {
          final rest = uri.substring('package:tom_webwork_core/'.length);
          reached = rest.startsWith('src/') ? p.join('lib', rest) : 'barrel';
        } else if (!uri.contains(':')) {
          reached = p.relative(
            p.normalize(p.join(p.dirname(file.path), uri)),
            from: core,
          );
        }
        if (reached == null) continue;
        final forbidden = reached == 'barrel'
            ? 'core\'s barrel, which re-exports both'
            : domForbiddenTrees
                  .where((t) => p.isWithin(t, reached!))
                  .map((t) => '$t/')
                  .firstOrNull;
        if (forbidden == null) continue;
        violations.add(
          SeamViolation(
            'S27',
            '$relative imports $uri, which reaches $forbidden. The DOM is a '
                'façade over the D2 mutation API: a store would let it persist '
                'around the save path, a codec would let it decode a section '
                'into existence (S27).',
          ),
        );
      }
      for (final name in internals) {
        if (!RegExp('\\.$name\\b').hasMatch(source)) continue;
        violations.add(
          SeamViolation(
            'S27',
            '$relative uses $name, an @internal member of the model. It changes '
                'state without recording an inverse; the DOM writes through the '
                'D2 mutation API (S27).',
          ),
        );
      }
    }
  }

  if (scanned < 5) {
    violations.add(
      SeamViolation(
        'S27',
        'only $scanned file(s) were found under $scriptingTree — the tree moved '
            'or was emptied, so the check proved nothing.',
      ),
    );
  }
  if (internals.length < 5) {
    violations.add(
      SeamViolation(
        'S27',
        'only ${internals.length} @internal model member(s) were discovered in '
            '${modelInternalHomes.join(', ')} — the discovery stopped finding '
            'them, so the member half guards nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 27 — consent is minted by the grant and read from the invocation
// (D35 §5.2, §6.7; S30)
// ---------------------------------------------------------------------------

/// The flag D35 §5.2 makes per-invocation.
const consentFlag = 'allowExecution';

/// The document preference key that would carry consent if anything stored it
/// — `WebworkPreferences.excludedKey`, which exists to be rejected.
const consentKey = 'allowScriptExecution';

/// Webwork's factory that mints a granted invocation.
const consentFactory = 'webworkAgentInvocationWithScriptExecution';

/// `tom_core_agent_tools`' constructor behind [consentFactory]: called in
/// [consentHome] and nowhere else, so the Webwork factory — and the §5.4
/// statement it checks — is the only way to it.
const consentConstructor = 'withExecution';

/// The file that declares the invocation record, relative to [webworkRoot].
const consentHome = 'tom_webwork_core/lib/src/agents/agent_invocation.dart';

/// The one affordance that may mint a grant, relative to [webworkRoot].
const consentGrantSite = 'tom_webwork_ui/lib/src/ai/agent_grant_dialog.dart';

/// The declaration of `WebworkPreferences.excludedKey` — the one spelling of
/// the key, used to *reject* a document or a settings fragment that carries it.
const consentKeySpelling = 'tom_webwork_core/lib/src/model/preferences.dart';

/// A receiver the flag may legitimately be read from: the invocation record,
/// or the tool context that holds one and reads it through.
final _consentHolder = RegExp(r'(?:invocation|context)$', caseSensitive: false);

/// **D35-2R — the D35 registry is built once and only narrowed.**
///
/// `tom_core_agent_tools` lets any caller construct an `AgentToolRegistry`;
/// Webwork's tool surface is closed (D35 §3.1, §7.1) because nothing but
/// [toolRegistryHome] constructs one, and every other set — the script
/// presentation's among them — is derived from it with `where`, which can only
/// remove. A presentation handed a registry built elsewhere could hold a tool
/// the closed set does not.
List<SeamViolation> auditToolRegistryClosure(String webworkRoot) {
  final violations = <SeamViolation>[];
  // The registry is closed: one construction, in [toolRegistryHome].
  final construction = RegExp(r'\bAgentToolRegistry\s*(?:<[^>]*>)?\s*\(');
  final home = p.normalize(p.join(webworkRoot, toolRegistryHome));
  var homeConstructs = false;
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = stripDartComments(file.readAsStringSync());
      if (!construction.hasMatch(source)) continue;
      if (p.normalize(file.path) == home) {
        homeConstructs = true;
        continue;
      }
      violations.add(
        SeamViolation(
          'D35-2R',
          '${p.relative(file.path, from: webworkRoot)} constructs an '
              'AgentToolRegistry. The D35 §3 set is closed: it is built once, in '
              '$toolRegistryHome, and every other set is derived from it with '
              '`where`, which can only remove.',
        ),
      );
    }
  }
  if (!homeConstructs) {
    violations.add(
      const SeamViolation(
        'D35-2R',
        '$toolRegistryHome constructs no AgentToolRegistry. The closed set '
            'moved, so the rule that nothing else constructs one checks '
            'nothing.',
      ),
    );
  }

  return violations;
}

/// **D35 §5.2 / §6.7 — consent is minted by the grant and read from the
/// invocation, never from stored data.**
///
/// Two halves, one obligation:
///
/// * **Read (S30, D35 §5.2).** Outside [consentHome], `allowExecution` is
///   read only from an invocation or from the tool context that carries one. A
///   member read on any other receiver — a preferences group, a document, a
///   settings object — fails, as does a map read keyed by the document key
///   (`['allowScriptExecution']`, `[excludedKey]`) and a second spelling of the
///   key as a string literal. `excludedKey` itself stays legal where it is
///   compared or tested for (`containsKey`, `==`): that is the rejection the
///   rule *requires*, not a read of a value.
/// * **Mint (§6.7).** [consentFactory] is called from [consentGrantSite] and
///   nowhere else, and the framework constructor behind it
///   (`AgentInvocation.withExecution`) from [consentHome] and nowhere else, so
///   the only path to a granted invocation is the dialog that shows the §5.4
///   statement. A token, a settings value or a remote origin has no call site
///   to arrive through.
///
/// The receiver rule is an allow-list rather than a list of the forbidden
/// holders, because the forbidden set is open: a new settings group or a new
/// document facet would otherwise be a new hole until someone listed it.
List<SeamViolation> auditScriptConsent(String webworkRoot) {
  final violations = <SeamViolation>[];
  final home = p.normalize(p.join(webworkRoot, consentHome));
  final grantSite = p.normalize(p.join(webworkRoot, consentGrantSite));
  final spelling = p.normalize(p.join(webworkRoot, consentKeySpelling));

  final memberRead = RegExp('([\\w)\\]]*)\\s*\\??\\.\\s*$consentFlag\\b');
  final keyedRead = RegExp(
    "\\[\\s*(?:'$consentKey'|\"$consentKey\"|(?:\\w+\\.)?excludedKey)\\s*\\]",
  );
  final literal = RegExp("['\"]$consentKey['\"]");
  final mint = RegExp('\\b$consentFactory\\b');
  final construct = RegExp('\\.$consentConstructor\\b');

  var scanned = 0;
  var holderReads = 0;
  var grantMints = 0;
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      scanned++;
      final path = p.normalize(file.path);
      if (path == home) continue;
      final relative = p.relative(path, from: webworkRoot);
      final source = stripDartComments(file.readAsStringSync());

      for (final match in memberRead.allMatches(source)) {
        final receiver = match.group(1)!;
        if (_consentHolder.hasMatch(receiver)) {
          holderReads++;
          continue;
        }
        violations.add(
          SeamViolation(
            'D35-5.2',
            '$relative reads $consentFlag from '
                '${RegExp(r'^\w+$').hasMatch(receiver) ? '"$receiver"' : 'an expression'}. Consent '
                'lives on the invocation, minted per user act; a preferences '
                'group, a document or a settings object never holds it (D35 '
                '§5.2, S30).',
          ),
        );
      }
      if (keyedRead.hasMatch(source)) {
        violations.add(
          SeamViolation(
            'D35-5.2',
            '$relative reads $consentKey out of a map. A mapping that carries '
                'the key is rejected, never consulted (D35 §5.2, D-D32-10).',
          ),
        );
      }
      if (path != spelling && literal.hasMatch(source)) {
        violations.add(
          SeamViolation(
            'D35-5.2',
            '$relative spells "$consentKey" as a string. The key has one '
                'spelling, WebworkPreferences.excludedKey, and it exists to be '
                'rejected.',
          ),
        );
      }
      if (construct.hasMatch(source)) {
        violations.add(
          SeamViolation(
            'D35-5.2',
            '$relative calls AgentInvocation.$consentConstructor. Webwork '
                'mints a granted invocation through $consentFactory, which '
                'checks the §5.4 statement, and nowhere else.',
          ),
        );
      }
      if (mint.hasMatch(source)) {
        if (path == grantSite) {
          grantMints++;
        } else {
          violations.add(
            SeamViolation(
              'D35-5.2',
              '$relative calls $consentFactory. A granted invocation is minted '
                  'by the grant dialog that shows the §5.4 statement and by '
                  'nothing else — no token, setting or origin has a path to it '
                  '(D35 §5.2, §6.7).',
            ),
          );
        }
      }
    }
  }

  if (scanned < 20) {
    violations.add(
      SeamViolation(
        'D35-5.2',
        'only $scanned library file(s) were scanned — the walk found almost '
            'nothing, so it proved nothing.',
      ),
    );
  }
  if (holderReads == 0) {
    violations.add(
      SeamViolation(
        'D35-5.2',
        'no read of $consentFlag from an invocation or a tool context was found. '
            'The refusal stopped consulting the flag, or the flag was renamed — '
            'either way this check is passing by having nothing to look at.',
      ),
    );
  }
  if (grantMints == 0) {
    violations.add(
      SeamViolation(
        'D35-5.2',
        '$consentGrantSite does not call $consentFactory. The grant affordance '
            'moved or stopped minting, so the call-site rule names a site that '
            'does not grant.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam — a shared utility has one home (UTIL-HOME)
// ---------------------------------------------------------------------------

/// The folder of `tom_basics` that holds the utilities Webwork once declared
/// itself: cancellation, content hash, slug, text codec, glob and gitignore,
/// and the YAML emitters (wave-1 reusable components B.5).
const sharedUtilitiesHome = 'tom_ai/basics/tom_basics/lib/src/utilities';

/// Every folder holding a shared component Webwork once declared itself, the
/// first being [sharedUtilitiesHome]: the storage port, media, cache and
/// journal of `tom_core_storage` (wave-1 reusable components B.1), and the
/// key port, secret store, device settings, identity and locations of
/// `tom_core_settings` with the protected value of `tom_crypto` (B.3), and the
/// keyed merge, conflict records, history stores and sync loop of
/// `tom_core_sync` (B.2), and the provider contract, run events, sessions,
/// trails and Node search of `tom_core_llm` (B.6, whose names carry the `Llm`
/// prefix rather than `Tom`), and the transports, sessions and server install
/// of `tom_core_agent_sdk` (B.6, prefix `AgentSdk`), and the tool framework,
/// scope, invocation, audit trail and preview-then-apply of
/// `tom_core_agent_tools` (B.6, prefix `Agent`), and the index contract,
/// property-query evaluator, sorter and backlink index of `tom_core_query`
/// (C.3) follow the same rule — so a Webwork-prefixed copy of the engine, the
/// scheduler, the merge, the provider port or the query evaluator cannot come
/// back beside the shared one. A Webwork type that extends or implements the
/// shared type it is named after is an instance of it, not a copy.
const sharedComponentHomes = <String>[
  sharedUtilitiesHome,
  'tom_ai/core/tom_core_storage/lib/src',
  'tom_ai/core/tom_core_settings/lib/src',
  'tom_ai/core/tom_core_sync/lib/src',
  'tom_ai/basics/tom_crypto/lib/src',
  'tom_ai/xternal/tom_kdbx_store/lib/src',
  'tom_ai/core/tom_core_llm/lib/src',
  'tom_ai/core/tom_core_agent_sdk/lib/src',
  'tom_ai/core/tom_core_agent_tools/lib/src',
  'tom_ai/core/tom_core_query/lib/src',
];

final _tomDeclaration = RegExp(
  r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
  r'(?:class|enum|mixin|typedef|extension\s+type)\s+(?:Tom|Llm|AgentSdk|Agent)(\w+)'
  r'|^[\w<>?,\s]*?\b(?:tom|llm|agentSdk|agent)(\w+)\s*\(',
  multiLine: true,
);

/// The names `tom_basics` declares under [sharedUtilitiesHome], without their
/// `Tom`/`tom` prefix: types (`CancellationToken`, `Glob`, …) and functions
/// (`sha256Hex`, `slugify`, …), kept apart because a Webwork type may share a
/// function's name without being a copy of it.
({Set<String> types, Set<String> functions}) sharedUtilityNames(
  String workspaceRoot,
) {
  final types = <String>{};
  final functions = <String>{};
  for (final home in sharedComponentHomes) {
    final dir = Directory(p.join(workspaceRoot, home));
    if (!dir.existsSync()) continue;
    for (final file in dir.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = stripDartComments(file.readAsStringSync());
      for (final match in _tomDeclaration.allMatches(source)) {
        final type = match.group(1);
        final function = match.group(2);
        if (type != null) types.add(type);
        if (function != null) {
          functions.add(function[0].toLowerCase() + function.substring(1));
        }
      }
    }
  }
  return (types: types, functions: functions);
}

/// Whether the type [name] declared at [match] builds on the shared type it
/// is named after — `class WebworkBacklinkIndex extends TomBacklinkIndex<…>`,
/// `class WebworkRefSource implements TomRefSource<…>`. That is Webwork's
/// instance of the shared component, not a copy of it.
bool _buildsOnShared(String source, RegExpMatch match, String name) {
  final open = source.indexOf('{', match.end);
  if (open < 0) return false;
  final header = source.substring(match.end, open);
  final base = name.startsWith('Webwork') ? name.substring(7) : name;
  return RegExp(
    '\\b(?:extends|implements|with)\\b[^;]*\\b(?:Tom)?$base\\b',
  ).hasMatch(header);
}

/// UTIL-HOME: no `tom_webwork_*` library declares a utility again that moved
/// to `package:tom_basics/utilities.dart`.
///
/// wonecmps4 moved Webwork's cancellation token, SHA-256 helpers, slug, text
/// codec, glob and gitignore matcher and YAML emitters into `tom_basics` and
/// deleted Webwork's copies, with no re-export left behind. The obligation is
/// that the copy stays deleted: a second implementation is how two YAML
/// writers came to disagree about which scalars need quotes. The rule is on
/// **declarations** — importing the shared one is the design — and the names
/// are read from `tom_basics` itself, so a utility added there is covered
/// the day it is added. A Webwork name is the shared name, bare or with the
/// `Webwork`/`webwork` prefix the package's public names carry.
List<SeamViolation> auditSharedUtilityHome(
  String webworkRoot,
  String workspaceRoot,
) {
  final violations = <SeamViolation>[];
  final names = sharedUtilityNames(workspaceRoot);
  if (names.types.length + names.functions.length < 10) {
    return [
      SeamViolation(
        'UTIL-HOME',
        'only ${names.types.length + names.functions.length} name(s) '
            'declared under $sharedUtilitiesHome — the utilities moved or '
            'were renamed, so this check has nothing to compare against.',
      ),
    ];
  }
  String upper(String n) => n[0].toUpperCase() + n.substring(1);
  String either(Iterable<String> base, String Function(String) webwork) => {
    for (final n in base) ...{n, webwork(n)},
  }.map(RegExp.escape).join('|');
  final typeNames = either(names.types, (n) => 'Webwork$n');
  final functionNames = either(names.functions, (n) => 'webwork${upper(n)}');
  const modifiers = r'(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*';
  const keyword = r'(?:class|enum|mixin|typedef|extension\s+type)';
  final declaration = RegExp(
    '^$modifiers$keyword\\s+($typeNames)\\b'
    '|^[\\w<>?,\\s]*?\\b($functionNames)\\s*\\(',
    multiLine: true,
  );

  var scanned = 0;
  for (final pubspec in packagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      scanned++;
      final source = stripDartComments(file.readAsStringSync());
      for (final match in declaration.allMatches(source)) {
        final name = match.group(1) ?? match.group(2)!;
        if (match.group(1) != null && _buildsOnShared(source, match, name)) {
          continue;
        }
        violations.add(
          SeamViolation(
            'UTIL-HOME',
            '${pubspec.name}/${p.relative(file.path, from: pubspec.directory)} '
                'declares $name; that utility lives in '
                'package:tom_basics/utilities.dart and Webwork imports it.',
          ),
        );
      }
    }
  }
  if (scanned == 0) {
    violations.add(
      SeamViolation(
        'UTIL-HOME',
        'no tom_webwork_* library file was found under $webworkRoot — the walk '
            'found nothing, so it proved nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam — reusable UI can leave the repository unchanged (REUSABLE)
// ---------------------------------------------------------------------------

/// Where the reusable packages live, relative to the `app_webwork` root.
const reusableTree = 'reusable';

/// Packages a reusable package may not name: the product's own, and the two
/// copyleft dependencies whose licence it would inherit.
const reusableBannedPrefixes = <String>['tom_webwork_'];
const reusableBannedPackages = <String>{
  'kdbx',
  'appflowy_editor',
  'tom_kdbx_store',
};

bool _bannedForReusable(String package) =>
    reusableBannedPackages.contains(package) ||
    reusableBannedPrefixes.any(package.startsWith);

/// REUSABLE: every package under `reusable/` can move to a repository of its
/// own without an edit (wave-1 reusable components, decision 3 of the
/// extraction).
///
/// Four facts make that true, and each is checked: its pubspec names no
/// `tom_webwork_*` package and neither `kdbx` nor `appflowy_editor` (GPL and
/// AGPL — a BSD package that depended on either would not be BSD); no file in
/// it imports one; no relative import leaves the package directory; and it
/// carries a BSD 3-Clause `LICENSE`. A fifth keeps it usable by every
/// platform: the default entry point (`lib/<name>.dart`) reaches neither
/// `dart:io` nor `package:web` — platform halves have entry points of their
/// own.
List<SeamViolation> auditReusablePackages(String webworkRoot) {
  final violations = <SeamViolation>[];
  final packages = packagesIn(p.join(webworkRoot, reusableTree));
  if (packages.isEmpty) {
    return [
      SeamViolation(
        'REUSABLE',
        'no package under $reusableTree/ — the walk found nothing, so it '
            'proved nothing.',
      ),
    ];
  }
  for (final pubspec in packages) {
    final where = '$reusableTree/${p.basename(pubspec.directory)}';
    for (final name in pubspec.dependencies) {
      if (_bannedForReusable(name)) {
        violations.add(
          SeamViolation(
            'REUSABLE',
            '$where/pubspec.yaml depends on $name; a reusable package names no '
                'Webwork package and no copyleft dependency.',
          ),
        );
      }
    }
    final license = File(p.join(pubspec.directory, 'LICENSE'));
    if (!license.existsSync() ||
        !license.readAsStringSync().startsWith('BSD 3-Clause License')) {
      violations.add(
        SeamViolation('REUSABLE', '$where carries no BSD 3-Clause LICENSE.'),
      );
    }
    for (final tree in ['lib', 'test', 'example']) {
      final dir = Directory(p.join(pubspec.directory, tree));
      if (!dir.existsSync()) continue;
      for (final file in dir.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final relative = p.relative(file.path, from: pubspec.directory);
        for (final uri in directiveUris(file.readAsStringSync())) {
          if (uri.startsWith('package:') &&
              _bannedForReusable(packageOf(uri))) {
            violations.add(
              SeamViolation('REUSABLE', '$where/$relative imports $uri.'),
            );
          } else if (!uri.contains(':')) {
            final target = p.normalize(p.join(p.dirname(file.path), uri));
            if (!p.isWithin(pubspec.directory, target)) {
              violations.add(
                SeamViolation(
                  'REUSABLE',
                  '$where/$relative imports $uri, which is outside the package.',
                ),
              );
            }
          }
        }
      }
    }
    final entry = p.join(pubspec.directory, 'lib', '${pubspec.name}.dart');
    if (!File(entry).existsSync()) {
      violations.add(
        SeamViolation(
          'REUSABLE',
          '$where has no default entry point lib/${pubspec.name}.dart.',
        ),
      );
      continue;
    }
    for (final uri in externalImportsOf(entry)) {
      if (uri == 'dart:io' || _packageOfUri(uri) == 'web') {
        violations.add(
          SeamViolation(
            'REUSABLE',
            '$where/lib/${pubspec.name}.dart reaches $uri; the default entry '
                'point is for every platform, and a platform half has an entry '
                'point of its own.',
          ),
        );
      }
    }
  }
  return violations;
}

/// [packageOf] for a `package:` URI, null for anything else.
String? _packageOfUri(String uri) =>
    uri.startsWith('package:') ? packageOf(uri) : null;

// ---------------------------------------------------------------------------
// Driver
// ---------------------------------------------------------------------------

/// One audit the command runs: its CLI label and the walk.
typedef SeamAudit = ({
  String label,
  List<SeamViolation> Function(String webworkRoot, String workspaceRoot) run,
});

/// Every audit, in the order the command prints them — the **one** list.
///
/// `check_package_seams.dart` and [auditAllSeams] both iterate it, and
/// `woneqr58_conformance_audits_test.dart` reads its source to require that
/// every audit named here is also called by a test, so an audit added without
/// one fails the suite rather than running only when somebody runs the CLI.
final List<SeamAudit> seamAudits = [
  (
    label: 'S26      entry-point confinement',
    run: (w, _) => auditEntryPoints(w),
  ),
  (
    label: 'ARC5-CT  content-type independence',
    run: (w, _) => auditContentTypeIndependence(w),
  ),
  (
    label: 'ARC5-R4  interpreter confinement',
    run: (w, _) => auditInterpreterConfinement(w),
  ),
  (
    label: 'AGENT-SDK the AI transports are reached through the wiring',
    run: (w, _) => auditAgentSdkConfinement(w),
  ),
  (
    label: 'D12-CI   licence direction',
    run: (_, ws) => auditLicenceDirection(ws),
  ),
  (label: 'S8       one write path', run: (w, _) => auditWritePath(w)),
  (label: 'S8-R     one reversal path', run: (w, _) => auditReversalPath(w)),
  (
    label: 'D32-4.3.2 narrowing is stated, not framed as containment',
    run: (w, _) => auditFramingVocabulary(w),
  ),
  (
    label:
        'D11-5    only a composition root builds a store or a container '
        'codec',
    run: (w, _) => auditAnnotationBackendChoice(w),
  ),
  (
    label: 'S10      one walk — only the §7 visitor serializes',
    run: (w, _) => auditSingleWalk(w),
  ),
  (
    label: 'S7       the formula engine lives in tom_core_formula',
    run: (w, ws) => auditFormulaEngineHome(w, ws),
  ),
  (
    label: 'TODO-HOME the todo model lives in tom_worktracker_core',
    run: (w, ws) => auditTodoModelHome(w, ws),
  ),
  (
    label: 'FILES-HOME the file system lives in tom_forge_core/_files',
    run: (w, ws) => auditFileSystemHome(w, ws),
  ),
  (
    label: 'EDITORS-HOME the file editors live in tom_reusable_ui',
    run: (w, ws) => auditFileEditorHome(w, ws),
  ),
  (
    label: 'UI-HOME  notices and the golden harness live in tom_reusable_ui',
    run: (w, ws) => auditUiHelperHome(w, ws),
  ),
  (
    label: 'TESTSUPPORT-HOME shared test support lives beside what it supports',
    run: (w, ws) => auditTestSupportHome(w, ws),
  ),
  (
    label: 'CAL-HOME the calendar model lives in tom_core_calendar',
    run: (w, ws) => auditCalendarModelHome(w, ws),
  ),
  (
    label: 'S8-A     one authoring path to the collaboration store',
    run: (w, _) => auditAnnotationAuthoringPath(w),
  ),
  (
    label: 'S2       references are built through core\'s factory',
    run: (w, _) => auditReferenceConstruction(w),
  ),
  (
    label: 'S11      a transport hook is not an entry point',
    run: (w, _) => auditStoreTransportHooks(w),
  ),
  (
    label: 'S28      one formula catalog, several callers',
    run: (w, ws) => auditFormulaCatalogDispatch(w, ws),
  ),
  (
    label: 'D35-2    a script\'s tool set is derived, not listed',
    run: (w, _) => auditScriptToolSet(w),
  ),
  (
    label: 'D35-2R   the D35 registry is built once and only narrowed',
    run: (w, _) => auditToolRegistryClosure(w),
  ),
  (
    label: 'D31-16   an agent never reaches the collaboration store',
    run: (w, _) => auditAgentCollaborationReach(w),
  ),
  (
    label: 'TEST-ROOT a test finds its roots by landmark, not by counting',
    run: (w, ws) => auditTestRootDerivation(w, ws),
  ),
  (
    label: 'S6       one condition grammar, lowered in one place',
    run: (w, _) => auditConditionLowering(w),
  ),
  (
    label: 'S5       one cross-cutting index contract, and no bespoke index',
    run: (w, ws) => auditIndexContract(w, ws),
  ),
  (
    label: 'TEST-DEADLINE a test that spawns a child bounds itself',
    run: (w, _) => auditSpawnDeadlines(w),
  ),
  (
    label: 'AI-STATE nothing here reaches into the AI-state layer',
    run: (w, _) => auditAiStateIndependence(w),
  ),
  (
    label: 'S9       one password exclusion where content is projected',
    run: (w, _) => auditPasswordExclusion(w),
  ),
  (
    label: 'S20/S33  the block set and the inline attribute set are closed',
    run: (w, _) => auditClosedBlockSet(w),
  ),
  (
    label:
        'TEST-SHARE shared test support has a home of its own, and nothing '
        'ships it',
    run: (w, ws) => auditTestSupportSharing(w, ws),
  ),
  (
    label:
        'CONTEXT-GAP a State reads no context across an await, even '
        'through a getter',
    run: (w, _) => auditContextAcrossAwait(w),
  ),
  (
    label: 'PREFIX   every public name core exports carries the Webwork prefix',
    run: (w, _) => auditPublicPrefix(w),
  ),
  (
    label:
        'S27      the DOM reaches no store, no codec, no model-internal '
        'member',
    run: (w, _) => auditDomReach(w),
  ),
  (
    label:
        'D35-5.2  consent is minted by the grant and read from the '
        'invocation',
    run: (w, _) => auditScriptConsent(w),
  ),
  (
    label:
        'UTIL-HOME a shared component is declared once, in its shared package',
    run: (w, ws) => auditSharedUtilityHome(w, ws),
  ),
  (
    label: 'REUSABLE reusable UI names no Webwork package and links anywhere',
    run: (w, _) => auditReusablePackages(w),
  ),
];

/// Runs every audit in [seamAudits]. [webworkRoot] is the `app_webwork`
/// directory; [workspaceRoot] is the container that also holds `tom_forge`.
List<SeamViolation> auditAllSeams({
  required String webworkRoot,
  required String workspaceRoot,
}) => [
  for (final audit in seamAudits) ...audit.run(webworkRoot, workspaceRoot),
];

/// The `app_webwork` directory, resolved from a file inside `tom_webwork_core`.
String resolveWebworkRoot(String fromDirectory) {
  var dir = p.normalize(p.absolute(fromDirectory));
  while (p.basename(dir) != 'tom_webwork_core') {
    final parent = p.dirname(dir);
    if (parent == dir) {
      throw StateError('not inside tom_webwork_core: $fromDirectory');
    }
    dir = parent;
  }
  return p.dirname(dir);
}

/// The workspace container: the nearest ancestor of [webworkRoot] holding a
/// `.tom_metadata` directory, which is what makes it the workspace.
String resolveWorkspaceRoot(String webworkRoot) {
  var dir = p.normalize(p.absolute(webworkRoot));
  while (!Directory(p.join(dir, '.tom_metadata')).existsSync()) {
    final parent = p.dirname(dir);
    if (parent == dir) {
      throw StateError('no .tom_metadata above $webworkRoot');
    }
    dir = parent;
  }
  return dir;
}
