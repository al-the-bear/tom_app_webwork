/// The package-boundary audit (woneprpb16).
///
/// The arc states four package boundaries in prose (`specification.webwork.docspecs.md`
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
/// | [auditAgentSdkConfinement] | `tom_core_agentic`'s `agent_sdk.dart` is imported only by `tom_webwork_ai` and the roots | D13 §2, S26 |
/// | [auditDependencyDirection] | No `tom_forge_*` → `tom_webwork_*` edge | D12 §8 |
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
/// point of the core seams is that `tom_kdbx_store` and `tom_github_api` *are* legitimate
/// dependencies of `tom_webwork_core`, just not of its default barrel. The
/// constraint is a property of the import graph, so it has to be checked there.
/// The pubspec is still read where the rule genuinely is about declarations
/// (the dependency direction, the interpreter confinement), because a
/// declared edge is a dependency fact whether or not any file imports it yet.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_build_base/seams.dart';
import 'package:yaml/yaml.dart';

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
  'tom_webwork_webforge',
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

/// Packages that *are* the interpreter, or host it — an implementation, never
/// a contract. `tom_d4rt_host` is here because it depends on `tom_d4rt`: a
/// package declaring it reaches the interpreter as surely as one declaring
/// `tom_d4rt` itself.
const interpreterPackages = <String>{
  'tom_d4rt',
  'tom_d4rt_dcli',
  'tom_d4rt_host',
  'tom_dcli',
  'dcli',
};

/// The whole D35 registry, and the set a script presentation is filtered down
/// to (D35 §2). Named here rather than inside the audit so the two spellings
/// sit side by side: they differ by one word, which is exactly why a bridge can
/// reach for the wrong one without anybody noticing.
const fullToolSetSymbol = 'webworkAgentTools';
const scriptToolSetSymbol = 'webworkScriptAgentTools';

/// The one file that constructs an `AgentToolRegistry` — the closed D35 §3
/// set — relative to the Webwork root. `tom_core_agentic`'s `agent_tools.dart` lets anyone
/// construct a registry; Webwork's surface is closed because nothing but this
/// file does, and every other set is derived from it with `where`.
const toolRegistryHome = 'tom_webwork_core/lib/src/agents/agent_tool_set.dart';

/// The copyleft packages no Forge package and no shared package may reach
/// (D12 §8 check CI-3): `kdbx` and its retired fork `tom_kdbx` (GPL-3.0), kept
/// here so neither comes back, and `appflowy_editor` (used under MPL-2.0),
/// whose file-level copyleft stays confined to the Webwork packages that edit
/// rich text. `tom_kdbx_store` is BSD-3 over `tom_kpasslib` (MIT) since
/// tom_core `tsmlic6`, so it is not on this list (webwork `kpass3`).
const copyleftPackages = <String>{'kdbx', 'tom_kdbx', 'appflowy_editor'};

/// The workspace folders whose packages are BSD-3 shared homes (wave-1
/// reusable components C.1): none of them may depend on, or import, a copyleft
/// package or a Webwork one.
const sharedBsdTrees = <String>[
  'tom_ai/basics',
  'tom_ai/core',
  'tom_ai/core_extension',
  'tom_ai/d4rt',
  'tom_ai/devops',
  'tom_ai/modules',
  'tom_worktracker',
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
// Seam 1 — entry-point confinement (arc §5, obligation S26)
// ---------------------------------------------------------------------------

/// The declared entry-point confinements of the arc §5 table.
///
/// Core's default barrel is the operative one: it is the entry point every
/// consumer gets by writing the package name, so anything it reaches is
/// something the whole product links. The KDBX layer is an entry point of its
/// own (a plaintext-only build links none of it), the GitHub tier is network, and `dart:io` is what a web build cannot honour — the last
/// is why the web platform survives this audit rather than a compile. dart2js
/// links `dart:io` against stubs that throw when called, so the failure would
/// otherwise be a browser crash on a code path nobody exercised in CI.
const entryPointRules = <EntryPointRule>[
  EntryPointRule(
    package: 'tom_webwork_core',
    entryPoint: 'lib/tom_webwork_core.dart',
    banned: {
      // KDBX has an entry point of its own; tom_kdbx_store is how it is
      // reached, and tom_kpasslib is the library under it.
      'tom_kpasslib',
      'tom_kdbx_store',
      'tom_github_api',
      'http',
      'tom_d4rt',
      'tom_dcli',
      'flutter',
      'dart:io',
      // D3 §3.2's cipher is optional, so its implementation is too.
      'pointycastle',
    },
    bannedUris: {
      // D2 §7's reuse is the undo contract, not the Forge shell: the default
      // barrel exports `gitignore_loader`, which imports `dart:io`. Only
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
    required: {'tom_kdbx_store'},
  ),
  EntryPointRule(
    package: 'tom_webwork_core',
    entryPoint: 'lib/tom_webwork_github.dart',
    banned: {'tom_kpasslib', 'tom_kdbx_store'},
    required: {'tom_github_api'},
  ),
  EntryPointRule(
    package: 'tom_webwork_core',
    entryPoint: 'lib/tom_webwork_io.dart',
    banned: {'tom_kpasslib', 'tom_kdbx_store', 'tom_github_api'},
    required: {'dart:io'},
  ),
];

/// Checks every rule in [entryPointRules] against the tree at [webworkRoot].
List<SeamViolation> auditEntryPoints(String webworkRoot) =>
    auditEntryPointRules(webworkRoot, entryPointRules, seam: 'S26');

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
/// `tom_d4rt_dcli` and `tom_d4rt_host`, and every other package — `tom_webwork_core`
/// included, which declares the `ScriptHost` and `FormulaEvaluationBackend`
/// ports — reaches an interpreter only through those ports. The seam is
/// non-vacuous on the real tree: removing the exemption below reports the
/// scripts package. The synthetic fixture in the test suite covers the other
/// direction, a second package that declares an interpreter.
List<SeamViolation> auditInterpreterConfinement(String webworkRoot) {
  final violations = <SeamViolation>[];
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
/// `tom_query` evaluator, relative to the `app_webwork` root.
const conditionLoweringFile = 'tom_webwork_core/lib/src/model/board.dart';

/// S6: a condition is decided by one evaluator, reached through one grammar.
///
/// The evaluator — `TomPropertyQuery` over a property lookup — is
/// `tom_query`'s, and Webwork reaches it only through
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
                'The predicates are tom_query\'s; a facet the grammar '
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
/// install, as its `agent_sdk.dart` library (`tom_ai/core_extension/tom_core_agentic`).
/// The same package carries the agent tool framework, which every Webwork
/// package may use, so the rule is about the library, not the package.
const agentSdkPackage = 'tom_core_agentic';

/// Whether a `package:` URI names the Agent SDK library of [agentSdkPackage]:
/// `agent_sdk.dart`, its `agent_sdk_*.dart` entry points, or a file under
/// `src/agent_sdk/`.
bool isAgentSdkUri(String uri) {
  const prefix = 'package:$agentSdkPackage/';
  if (!uri.startsWith(prefix)) return false;
  final path = uri.substring(prefix.length);
  return path.startsWith('agent_sdk') || path.startsWith('src/agent_sdk/');
}

/// The Webwork package that configures the Agent SDK provider for Webwork: the
/// tool-server name, the scrubbed environment, the workspace-candidate
/// mapping.
const agentSdkWiringPackage = 'tom_webwork_ai';

/// AGENT-SDK: only [agentSdkWiringPackage] and the composition roots import
/// the Agent SDK library ([isAgentSdkUri]).
///
/// The transports start processes, scan ports and read credentials, and the
/// D13 §2 provider port in `tom_llm` is what every other package talks
/// to. A shell or content package that named the transports would hold a
/// second route to the server beside the provider, and the S26 rule that the
/// shell names no AI implementation would stop at Webwork's own package while
/// the implementation sat one package further. Imports are read from `lib/`
/// — a test may drive a transport double. Declaring [agentSdkPackage] is not
/// the question: it also holds `agent_tools.dart`, which core, the shell and
/// the script host use.
List<SeamViolation> auditAgentSdkConfinement(String webworkRoot) {
  final violations = <SeamViolation>[];
  const permitted = {agentSdkWiringPackage, ...compositionRootPackages};
  var wiringImports = false;
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
    final lib = Directory(p.join(webworkRoot, pubspec.name, 'lib'));
    if (!lib.existsSync()) continue;
    final importers = <String>{};
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      if (directiveUris(file.readAsStringSync()).any(isAgentSdkUri)) {
        importers.add(p.basename(file.path));
      }
    }
    if (pubspec.name == agentSdkWiringPackage) {
      wiringImports = importers.isNotEmpty;
    }
    if (permitted.contains(pubspec.name) || importers.isEmpty) continue;
    violations.add(
      SeamViolation(
        'AGENT-SDK',
        '${pubspec.name}/lib imports the Agent SDK library of '
            '$agentSdkPackage in ${(importers.toList()..sort()).join(', ')}; '
            'only $agentSdkWiringPackage and a composition root reach the AI '
            'transports. Everything else talks to the tom_llm provider port.',
      ),
    );
  }
  if (!wiringImports) {
    violations.add(
      const SeamViolation(
        'AGENT-SDK',
        '$agentSdkWiringPackage/lib imports no Agent SDK library of '
            '$agentSdkPackage — the AI transports moved, so the rule confines '
            'nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam — the browser root's reach (BROWSER-REACH)
// ---------------------------------------------------------------------------

/// The browser composition root (D3 §5's web row).
const browserRootPackage = 'tom_webwork_web';

/// What the browser root never reaches: the D36 Workspace browser (a desktop
/// feature), the Markdown editor it links, the Mermaid view that editor
/// takes, and the webview fork that view needs (any `flutter_inappwebview*`).
const browserRootBannedPackages = {
  'tom_webwork_workspace',
  'tom_md_editor',
  'tom_mermaid_view',
};

/// Whether the browser root may not reach [package].
bool isBrowserRootBanned(String package) =>
    browserRootBannedPackages.contains(package) ||
    package.startsWith('flutter_inappwebview');

/// The browser root reaches neither the Workspace browser, the Markdown
/// editor, the Mermaid view nor the webview, checked on its **package graph**
/// rather than its imports. Its imports would not show it: tree-shaking drops
/// the code of a package nothing imports, but every dependency's assets are
/// bundled and every dependency's web plugin is registered. A browser build
/// that reached `tom_mermaid_view` shipped `mermaid.min.js` (2.9 MB) and
/// registered the webview's web plugin without ever showing a diagram — the
/// path ran through `tom_webwork_desktop`'s device binding, which named the
/// Workspace browser (webwork `d33webview2`). The graph is read from the
/// root's resolution, so an unresolved root is a finding, not a pass.
List<SeamViolation> auditBrowserRootReach(String webworkRoot) {
  Pubspec? root;
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
    if (pubspec.name == browserRootPackage) root = pubspec;
  }
  if (root == null) {
    return [
      SeamViolation(
        'BROWSER-REACH',
        '$browserRootPackage was not found under $webworkRoot, so its reach '
            'was not checked; an unverified boundary is a failure, not a skip.',
      ),
    ];
  }
  final violations = <SeamViolation>[];
  final reach = dependencyReach(root, isBanned: isBrowserRootBanned);
  for (final entry in reach.reached.entries) {
    violations.add(
      SeamViolation(
        'BROWSER-REACH',
        '$browserRootPackage reaches ${entry.key} via '
            '${entry.value.join(' -> ')}. The browser root has no Workspace '
            'browser and shows no diagram, but a dependency\'s assets and web '
            'plugins ship whether or not its code is used.',
      ),
    );
  }
  if (reach.unresolved.isNotEmpty) {
    violations.add(
      SeamViolation(
        'BROWSER-REACH',
        '$browserRootPackage has not been resolved (no .dart_tool/'
            'package_config.json), so its hosted dependencies '
            '${(reach.unresolved.toList()..sort()).join(', ')} cannot be '
            'followed. Run `flutter pub get` in ${root.directory}.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam — KDBX through tom_kdbx_store (KDBX-STORE)
// ---------------------------------------------------------------------------

/// The packages that carry the KDBX format: `tom_kpasslib`, the library under
/// `tom_kdbx_store`, upstream `kpasslib`, and the retired `tom_kdbx` / `kdbx`.
const kdbxFormatPackages = {'tom_kpasslib', 'kpasslib', 'tom_kdbx', 'kdbx'};

/// The one package Webwork reaches KDBX through.
const kdbxStorePackage = 'tom_kdbx_store';

/// The marker of a folder no audit walks: `buildkit_skip.yaml`, the file the
/// workspace's buildkit scans already honour. A probe (`tom_webwork_md_probe`)
/// carries it: it is measured, not shipped, so the product's seams do not
/// bind it.
const skipMarker = 'buildkit_skip.yaml';

/// Whether the folder [directory] holds the [skipMarker].
bool isSkipped(String directory) =>
    File(p.join(directory, skipMarker)).existsSync();

/// The packages directly under [webworkRoot], those holding the
/// [skipMarker] left out.
List<Pubspec> auditedPackagesIn(String webworkRoot) => [
  for (final pubspec in packagesIn(webworkRoot))
    if (!isSkipped(pubspec.directory)) pubspec,
];

/// Folders a package walk never enters: generated output, tool scratch and
/// dependency caches hold no source of the package's own.
const _unwalkedFolders = {
  '.dart_tool',
  'build',
  'ztmp',
  'node_modules',
  'testlog',
};

/// Every package under [root] at any depth — the top-level packages and the
/// examples and fixtures nested in them — skipping
/// [_unwalkedFolders] and hidden folders.
List<Pubspec> _packagesUnder(String root) {
  final found = <Pubspec>[];
  void visit(Directory dir) {
    if (isSkipped(dir.path)) return;
    final pubspec = Pubspec.read(dir.path);
    if (pubspec != null) found.add(pubspec);
    for (final child in dir.listSync().whereType<Directory>()) {
      final name = p.basename(child.path);
      if (name.startsWith('.') || _unwalkedFolders.contains(name)) continue;
      visit(child);
    }
  }

  if (Directory(root).existsSync()) visit(Directory(root));
  return found..sort((a, b) => a.directory.compareTo(b.directory));
}

/// The Dart files of the package at [directory] — every folder, `lib/`,
/// `test/`, `tool/`, `bin/`, `example/` alike — but not those of a package
/// nested inside it, which is walked as a package of its own.
List<File> _dartFilesOf(String directory) {
  final files = <File>[];
  void visit(Directory dir) {
    for (final entity in dir.listSync()) {
      final name = p.basename(entity.path);
      if (entity is File && name.endsWith('.dart')) files.add(entity);
      if (entity is! Directory) continue;
      if (name.startsWith('.') || _unwalkedFolders.contains(name)) continue;
      if (File(p.join(entity.path, 'pubspec.yaml')).existsSync()) continue;
      visit(entity);
    }
  }

  visit(Directory(directory));
  return files;
}

/// KDBX-STORE: Webwork reaches KDBX only through [kdbxStorePackage].
///
/// `tom_kdbx_store` is the one package that declares the KDBX library
/// (`tom_kpasslib`), under KDBX types of its own, and holds that declaration
/// in its own tests. What it needs from the format, Webwork asks it for, by
/// Tom-named operations and the store's own types. A Webwork package that
/// declared a KDBX library itself — `tom_kpasslib`, upstream `kpasslib`, or
/// the retired `tom_kdbx` / `kdbx` — would be a second place the format is
/// pinned, and the two would drift apart without either package noticing. So
/// no package in this repository names any of them: not under
/// `dependencies`, `dev_dependencies` or `dependency_overrides`, and not in an
/// import or export of any of its files, tests included. A test that needs
/// what another KeePass client does to a file uses
/// `package:tom_kdbx_store/testing.dart`.
///
/// Directives are read with [directiveUris], so a test that holds such an
/// import inside a string fixture is not a finding. The rule fails when
/// `tom_webwork_core` no longer declares [kdbxStorePackage]: then KDBX either
/// left the product or arrived some other way, and either way the rule confines
/// nothing.
List<SeamViolation> auditKdbxThroughStore(String webworkRoot) {
  final violations = <SeamViolation>[];
  var coreTakesStore = false;
  for (final pubspec in _packagesUnder(webworkRoot)) {
    final where = _relative(pubspec.directory, from: webworkRoot);
    if (pubspec.name == 'tom_webwork_core' &&
        pubspec.runtimeDependencies.contains(kdbxStorePackage)) {
      coreTakesStore = true;
    }
    for (final name in pubspec.dependencies.intersection(kdbxFormatPackages)) {
      violations.add(
        SeamViolation(
          'KDBX-STORE',
          '$where (${pubspec.name}) declares $name; Webwork reaches KDBX only '
              'through $kdbxStorePackage, the one package that takes the '
              'KDBX library.',
        ),
      );
    }
    for (final file in _dartFilesOf(pubspec.directory)) {
      for (final uri in directiveUris(file.readAsStringSync())) {
        if (!uri.startsWith('package:')) continue;
        final package = packageOf(uri);
        if (!kdbxFormatPackages.contains(package)) continue;
        violations.add(
          SeamViolation(
            'KDBX-STORE',
            '${_relative(file.path, from: webworkRoot)} imports $uri; ask '
                '$kdbxStorePackage for the operation instead (a test reaches '
                'other clients\' moves through '
                'package:$kdbxStorePackage/testing.dart).',
          ),
        );
      }
    }
  }
  if (!coreTakesStore) {
    violations.add(
      const SeamViolation(
        'KDBX-STORE',
        'tom_webwork_core does not declare $kdbxStorePackage, so the rule '
            'confines nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 4 — the dependency direction (D12 §8, quest constraint 3)
// ---------------------------------------------------------------------------

/// Every `tom_forge_*` package under [workspaceRoot].
List<Pubspec> forgePackagesIn(String workspaceRoot, {int maxDepth = 3}) =>
    prefixedPackagesIn(workspaceRoot, 'tom_forge_', maxDepth: maxDepth);

/// Every **Forge root package**: each package directly inside a directory
/// that holds a `tom_forge_*` package — the Forge repository's root, whatever
/// its packages are called.
///
/// The Forge repository is one platform, not only its `tom_forge_*`-named
/// members: `tom_editors_shared`, `tom_md_editor`, `tom_yaml_editor` and the
/// rest ship in it, and a Webwork edge from any of them inverts the layering
/// exactly as one from `tom_forge_ui` would. Checking only the prefix left
/// them unwatched (D12 §8, woneqr50 item 5).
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

/// D12 §8 checks CI-1, CI-2 and CI-3, in one pass over the Forge packages.
///
/// The arrow is an architecture rule (D12 §8, kpass3 decision (a)): Forge is
/// the platform and Webwork an application composed into it, so a Forge
/// package that named a Webwork one would make the platform depend on one of
/// its applications. Both are BSD-3 now; the rule never was only about the
/// licence. CI-3 keeps the copyleft packages ([copyleftPackages]) out of
/// Forge's graph. Like every guard here it fails when it finds **nothing** to
/// check — a silent pass on a missing checkout is how a guard stops guarding.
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
List<SeamViolation> auditDependencyDirection(String workspaceRoot) {
  final violations = <SeamViolation>[];
  final forge = forgeRootPackagesIn(workspaceRoot);
  if (forge.isEmpty) {
    return [
      SeamViolation(
        'D12-CI-1',
        'no tom_forge_* package found under $workspaceRoot; the dependency '
            'direction cannot be verified, and an unverified boundary is a '
            'failure, not a skip.',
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
            '${pubspec.name} declares $dependency. Forge is the platform and '
                'Webwork an application composed into it: the arrow runs '
                'Webwork -> Forge only.',
          ),
        );
      }
    }
    // CI-1 (source form) — a declared edge is the usual way in, but an import
    // without a declaration is the same layering fact and a resolvable build.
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
    for (final symbol in declaredTypeNamesUnder(
      p.join(pubspec.directory, 'lib'),
    ).intersection(forgeAdapterSymbols)) {
      violations.add(
        SeamViolation(
          'D12-CI-2',
          '${pubspec.name} declares $symbol; the Webwork adapter lives in '
              'tom_webwork_forge, on the Webwork side of the arrow.',
        ),
      );
    }
    // CI-3 — no copyleft package is transitively reachable, through
    // path dependencies or hosted ones.
    final reach = dependencyReach(
      pubspec,
      isBanned: copyleftPackages.contains,
      pubspecs: pubspecs,
    );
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
              'dependency is an unverified boundary.',
        ),
      );
    }
  }
  violations.addAll(_auditAdapterPlacement(workspaceRoot));
  violations.addAll(auditSharedBsdPackages(workspaceRoot));
  return violations;
}

/// The direction for the shared BSD-3 packages under [sharedBsdTrees]: no
/// pubspec there names a copyleft package ([copyleftPackages]) or a
/// `tom_webwork_*` one, and no library under a package's `lib/` imports one.
/// A shared package is a layer below every application, so it names none of
/// them; and it carries no copyleft, so it stays BSD-3 alone.
///
/// It fails when it finds no package to check, for the reason the Forge half
/// does: a silent pass on a missing checkout is how a guard stops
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
            '$tree: ${pubspec.name} declares $dependency, which is copyleft; '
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
  final webwork = prefixedPackagesIn(workspaceRoot, 'tom_webwork_');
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
  final declared = declaredTypeNamesUnder(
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
    for (final symbol in declaredTypeNamesUnder(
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
/// Like the direction seam it fails on finding **nothing**, and it does so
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

  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
            '${pubspec.name}/${_relative(path, from: pubspec.directory)} writes '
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
// Seam SECTION-HOST — a section frame and its bodies reach only their host
// ---------------------------------------------------------------------------

/// The files that draw a section: the frame and its source view, the content
/// seam (`lib/src/content/`), the script body and its panel — all in
/// `tom_webwork_ui` — and every content-type package's `lib/`.
List<File> _sectionDrawingFiles(String webworkRoot) {
  final ui = p.join(webworkRoot, 'tom_webwork_ui', 'lib', 'src');
  final files = <File>[
    File(p.join(ui, 'shell', 'section_editor.dart')),
    File(p.join(ui, 'shell', 'section_source_view.dart')),
    File(p.join(ui, 'scripting', 'script_section_body.dart')),
    File(p.join(ui, 'scripting', 'script_result_panel.dart')),
  ];
  final content = Directory(p.join(ui, 'content'));
  if (content.existsSync()) {
    files.addAll(content.listSync(recursive: true).whereType<File>());
  }
  for (final package in const [
    'tom_webwork_documents',
    'tom_webwork_spreadsheets',
    'tom_webwork_calendars',
    'tom_webwork_todos',
    'tom_webwork_passwords',
    'tom_webwork_views',
  ]) {
    final lib = Directory(p.join(webworkRoot, package, 'lib'));
    if (lib.existsSync()) {
      files.addAll(lib.listSync(recursive: true).whereType<File>());
    }
  }
  return [
    for (final f in files)
      if (f.path.endsWith('.dart') && f.existsSync()) f,
  ];
}

/// Checks that no section frame or body names `WebworkAppState` or imports
/// `app_state.dart`: they reach the application only through
/// `WebworkSectionEditorHost` (their render scope's `host`, or the
/// `WebworkSectionEditorScope` above the frame), so a section renders in any
/// host — Webwork's panes, a Forge editor, a test — and never only in the
/// shell it was written in.
List<SeamViolation> auditSectionHost(String webworkRoot) {
  final violations = <SeamViolation>[];
  final named = RegExp(r'\bWebworkAppState\b');
  final imported = RegExp(r"""import\s+['"][^'"]*app_state\.dart['"]""");
  final files = _sectionDrawingFiles(webworkRoot);
  for (final file in files) {
    final stripped = stripDartComments(file.readAsStringSync());
    var lineNumber = 0;
    for (final line in const LineSplitter().convert(stripped)) {
      lineNumber++;
      if (named.hasMatch(line) || imported.hasMatch(line)) {
        violations.add(
          SeamViolation(
            'SECTION-HOST',
            '${_relative(file.path, from: webworkRoot)}:$lineNumber reaches '
                "the shell's state. A section frame or body reaches the "
                'application only through WebworkSectionEditorHost (its render '
                "scope's host, or WebworkSectionEditorHost.of above the "
                'frame).',
          ),
        );
      }
    }
  }
  // Anti-vacuity: the host still exists, and the frame is among the files.
  final host = File(
    p.join(
      webworkRoot,
      'tom_webwork_ui/lib/src/content/section_editor_hosting.dart',
    ),
  );
  final declared =
      host.existsSync() &&
      RegExp(
        r'abstract\s+interface\s+class\s+WebworkSectionEditorHost',
      ).hasMatch(stripDartComments(host.readAsStringSync()));
  if (!declared || !files.any((f) => f.path.endsWith('section_editor.dart'))) {
    violations.add(
      const SeamViolation(
        'SECTION-HOST',
        'section_editor_hosting.dart no longer declares WebworkSectionEditorHost, '
            'or the frame is gone; the rule above passes vacuously.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam 6 — one reversal path (obligation S8, D2 §7)
// ---------------------------------------------------------------------------

/// Checks that no `tom_webwork_*` type declares a callback that hands a
/// [WebworkMutation] out, and that no surface type-tests the concrete
/// `WebworkUndoStack` instead of using the recorder interface.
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
  // A surface reaches the history through the recorder interface; a type test
  // on the concrete stack is a second, private path to it — the board had
  // three until wonecmpc27.
  final concrete = RegExp(r'\b(is|as)\s+WebworkUndoStack\b');
  final exempt = p.normalize(
    p.join(webworkRoot, 'tom_webwork_core', 'lib', 'src', 'model'),
  );

  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
        if (concrete.hasMatch(line)) {
          violations.add(
            SeamViolation(
              'S8-R',
              '${pubspec.name}/${_relative(path, from: pubspec.directory)}:'
                  '$lineNumber type-tests the concrete WebworkUndoStack. A '
                  "surface records through the document's recorder "
                  '(WebworkMutationRecorder: record, recordAnnotation, group), '
                  'never through the class behind it.',
            ),
          );
        }
      }
      if (offenders.isEmpty) continue;
      violations.add(
        SeamViolation(
          'S8-R',
          '${pubspec.name}/${_relative(path, from: pubspec.directory)} declares '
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

  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
            '${pubspec.name}/${_relative(path, from: pubspec.directory)} calls '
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

  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
            '${pubspec.name}/${_relative(path, from: pubspec.directory)} '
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

  for (final pubspec in auditedPackagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      if (!_relative(file.path, from: lib.path).contains('script')) continue;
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
              '${_relative(path, from: webworkRoot)}:$lineNumber claims '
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

  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
          '$name/${_relative(p.normalize(file.path), from: pubspec.directory)} '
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
          '${pubspec.name}/${_relative(path, from: pubspec.directory)} names '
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
          '${_relative(file.path, from: webworkRoot)} compares a section type '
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

  for (final pubspec in auditedPackagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      if (p.equals(file.path, home.path)) continue;
      final source = stripDartComments(file.readAsStringSync());
      final where =
          '${pubspec.name}/${_relative(file.path, from: pubspec.directory)}';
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
const String testSupportHome = 'tom_ai/basics/tom_test_support';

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

  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
              '${_relative(file.path, from: webworkRoot)} reaches into another '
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
      final relative = _relative(file.path, from: webworkRoot);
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

  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
            '${_relative(file.path, from: webworkRoot)}:${found.useLine} reads '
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
const formulaEngineHome = 'tom_ai/modules/tom_formula/lib';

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

/// S7: the formula engine lives in `tom_formula`, and every Webwork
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
/// divergence. The names are read from `tom_formula` itself — every public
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
                'formula engine lives in tom_formula because D5 §7 '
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
const calendarModelHome = 'tom_ai/modules/tom_calendar_model/lib';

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
/// the RFC 5545 codec — lives in `tom_calendar_model`, and every Webwork
/// package is a consumer of it.
///
/// The model moved there with its tests and Webwork's copy was deleted, with
/// no re-export left behind; the obligation is that the copy stays deleted.
/// The rule is on **declarations**: naming `CalendarAppointment` is the
/// design. The names are read from `tom_calendar_model` itself, so a type added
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
            '${pubspec.name}/${_relative(file.path, from: pubspec.directory)} '
                'declares $name; the calendar model lives in tom_calendar_model '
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

/// Where the shared todo model, its file codec, the todo widgets and the
/// todo-file editor live, relative to the workspace root.
const todoModelHomes = <String>[
  'tom_ai/modules/tom_todo_model/lib/src',
  'tom_ai/modules/tom_todo_ui/lib/src/todo',
  'tom_ai/modules/tom_todo_ui/lib/src/todo_file',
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
/// relocation plan and the todo file names — lives in `tom_todo_model`,
/// and the todo row, badges and details editor in `tom_todo_ui`; no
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
            '${pubspec.name}/${_relative(file.path, from: pubspec.directory)} '
                'declares $name; the todo model lives in tom_todo_model '
                'and the todo widgets in tom_todo_ui as $shared, and '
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
  'tom_ai/basics/tom_file_system/lib/src',
  'tom_ai/modules/tom_file_session/lib/src',
];

/// The names Webwork's own copy of the file system had where they were not
/// the shared name with `Webwork` in place of `Tom` or `Forge`.
const _formerFileSystemNames = <String, String>{
  'WebworkFileTree': 'TomFileSystem',
  'WebworkLocalFileTree': 'TomLocalFileSystem',
};

/// The `Tom`- and `Forge`-prefixed type names and `tom`- and `forge`-prefixed
/// function names [fileSystemHomes] declare, read from their source.
({Set<String> types, Set<String> functions}) fileSystemNames(
  String workspaceRoot,
) {
  final type = RegExp(
    r'^(?:abstract\s+|final\s+|sealed\s+|base\s+|interface\s+)*'
    r'(?:class|enum|mixin|typedef|extension\s+type)\s+((?:Tom|Forge)[A-Z]\w*)',
    multiLine: true,
  );
  final function = RegExp(
    r'^[A-Za-z][\w<>?, ()]*\s((?:tom|forge)[A-Z]\w*)\s*\(',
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
/// `tom_file_system`, and the per-file editing session, the tree filter with
/// its presets and the `.env` codec in `tom_file_session`; no `tom_webwork_*`
/// library declares one of them again.
///
/// Webwork's file tree, filter, session and `.env` codec moved there with
/// their tests and Webwork's copies were deleted, with no re-export left
/// behind; the obligation is that they stay deleted, because two file systems
/// are two places for the guarantees — an atomic write, a revision check, a
/// link that may not leave its root — to hold or to lapse. The rule is on
/// **declarations**: naming `TomFileSystem` is the design. The names are
/// read from the two homes, so a name added there is covered the day it
/// lands. A Webwork name is the shared name bare, with `Webwork` in place of
/// `Tom` or `Forge` (`WebworkFileSystem`, `WebworkFileSession`,
/// `webworkLooksLikeText`), or one of the
/// names Webwork's copy had (`WebworkFileTree`). A type that names the shared
/// type it is called after is built on it and is not reported.
List<SeamViolation> auditFileSystemHome(
  String webworkRoot,
  String workspaceRoot,
) {
  final violations = <SeamViolation>[];
  final owned = fileSystemNames(workspaceRoot);
  const anchors = {
    'TomFileSystem',
    'TomLocalFileSystem',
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
      'Webwork${name.replaceFirst(RegExp('^(Tom|Forge)'), '')}': name,
    },
    for (final MapEntry(:key, :value) in _formerFileSystemNames.entries)
      key: value,
  };
  final functionOf = <String, String>{
    for (final name in owned.functions) ...{
      name: name,
      'webwork${name.replaceFirst(RegExp('^(tom|forge)'), '')}': name,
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
            '${pubspec.name}/${_relative(file.path, from: pubspec.directory)} '
                'declares $name; the file system lives in tom_file_system and '
                'tom_file_session as $shared, and Webwork consumes it.',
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
  'tom_ai/modules/tom_file_editors/lib/src/file_editor',
  'tom_ai/modules/tom_file_editors/lib/src/text_editor',
  'tom_ai/modules/tom_file_editors/lib/src/env_editor',
  'tom_ai/modules/tom_file_editors/lib/src/yaml_editor',
  'tom_ai/modules/tom_file_editors/lib/src/markdown_editor',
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

/// EDITORS-HOME: the text and `.env` editors, the host interface they reach
/// the application through, the source editor, the Markdown renderer and its
/// outline, the highlighters and the schema cache live in `tom_file_editors`;
/// no `tom_webwork_*` library declares one of them again. (Markdown and YAML
/// files are edited in Forge's editors, D36 §8, §9.)
///
/// The editors moved there with their tests and Webwork's copies were
/// deleted, with no re-export left behind; Webwork keeps the host
/// (`WebworkFileTabHost`), which names the shared types and is therefore not
/// reported. The rule is on **declarations**: naming `TomTextFileEditor` is
/// the design.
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
    'TomMarkdownRendered',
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
            '${pubspec.name}/${_relative(file.path, from: pubspec.directory)} '
                'declares $name; the file editors live in tom_file_editors as '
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

/// Where the notice queue, the golden harness, the editing-surface marker and
/// the calendar fields and appointment editor live, relative to the workspace
/// root.
const uiHelperHomes = <String>[
  'tom_ai/modules/tom_ui_support/lib/src/notices',
  'tom_ai/modules/tom_ui_testing/lib/src/golden',
  'tom_ai/modules/tom_ui_support/lib/src/editing',
  'tom_ai/modules/tom_calendar_ui/lib/src/calendar',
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
/// `tom_ui_support` and `tom_ui_testing`; no `tom_webwork_*` library **or test** declares one of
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
              : name.replaceFirst('Tom', 'Webwork')):
          name,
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
              '${pubspec.name}/${_relative(file.path, from: pubspec.directory)} '
                  'declares $name; the UI helpers live in the Tom UI modules as '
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
  'tom_ai/basics/tom_test_support/lib',
  'tom_ai/core/tom_core_storage/lib/src/testing',
  'tom_ai/basics/tom_llm/lib/src/testing',
  'tom_ai/modules/tom_ui_testing/lib/src/testing',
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
/// lives in `tom_test_support`, `tom_core_storage`, `tom_llm` and
/// `tom_ui_testing`; no `tom_webwork_*` library **or test** declares one of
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
              : name.replaceFirst('Tom', 'Webwork')):
          name,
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
              '${pubspec.name}/${_relative(file.path, from: pubspec.directory)} '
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
// Seam — the tooling's home (TOOLING-HOME)
// ---------------------------------------------------------------------------

/// Where the CI framework, the seam engine and the unreferenced-export audit
/// live, relative to the workspace root.
const toolingHomes = <String>[
  'tom_ai/basics/tom_build_base/lib/src/ci',
  'tom_ai/basics/tom_build_base/lib/src/seams',
  'tom_ai/basics/tom_build_kit/lib/src/unreferenced',
];

/// What Webwork's own copies were called, mapped to the shared name that
/// replaced them, where neither the bare name nor its `Webwork` form says so.
const toolingFormerNames = <String, String>{
  'parseWebworkTestCounts': 'parseCiTestCounts',
  'formatWebworkCiDuration': 'formatCiDuration',
  'resolveWebworkCiStages': 'resolveCiStages',
  'workspaceImportClosureOf': 'siblingImportClosureOf',
};

/// The public type and function names [toolingHomes] declare, read from their
/// source with the engine's own declaration scanner.
({Set<String> types, Set<String> functions}) toolingNames(
  String workspaceRoot,
) {
  final types = <String>{};
  final functions = <String>{};
  for (final home in toolingHomes) {
    final dir = Directory(p.join(workspaceRoot, home));
    if (!dir.existsSync()) continue;
    for (final file in dir.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      for (final d in topLevelDeclarations(file.readAsStringSync())) {
        if (d.name.startsWith('_')) continue;
        if (const {'class', 'mixin', 'enum', 'typedef'}.contains(d.kind)) {
          types.add(d.name);
        } else if (d.kind == 'function') {
          functions.add(d.name);
        }
      }
    }
  }
  return (types: types, functions: functions);
}

/// TOOLING-HOME: the CI framework (`package:tom_build_base/ci.dart`), the seam
/// engine (`package:tom_build_base/seams.dart`) and the unreferenced-export
/// audit (`tom_build_kit`'s `:unreferenced`) are declared in no
/// `tom_webwork_*` library, tool **or test** again.
///
/// They moved there with their tests and Webwork's copies were deleted, with
/// no re-export left behind; Webwork keeps its stage list and its rules. A
/// seam engine lives in a `tool/` folder and its fixtures in tests, so the
/// walk covers `lib/`, `tool/` and `test/`. The names are read from the homes
/// with the engine's own declaration scanner; a Webwork name is the shared
/// name bare, with `Webwork` in front (`WebworkCiLock`, `webworkCiSummaryLine`),
/// or one of [toolingFormerNames].
List<SeamViolation> auditToolingHome(String webworkRoot, String workspaceRoot) {
  final owned = toolingNames(workspaceRoot);
  const anchors = {'CiRun', 'SeamViolation', 'UnreferencedExportReport'};
  if (!owned.types.containsAll(anchors)) {
    return [
      SeamViolation(
        'TOOLING-HOME',
        '${toolingHomes.join(', ')} declare none of ${anchors.join(', ')} — '
            'the tooling moved or was renamed, so the walk would prove '
            'nothing.',
      ),
    ];
  }
  String capitalized(String name) =>
      name.isEmpty ? name : name[0].toUpperCase() + name.substring(1);
  final sharedOf = <String, String>{
    for (final name in owned.types) ...{name: name, 'Webwork$name': name},
    for (final name in owned.functions) ...{
      name: name,
      'webwork${capitalized(name)}': name,
    },
    for (final entry in toolingFormerNames.entries)
      if (owned.types.contains(entry.value) ||
          owned.functions.contains(entry.value))
        entry.key: entry.value,
  };
  final violations = <SeamViolation>[];
  var scanned = 0;
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    for (final tree in ['lib', 'tool', 'test']) {
      final dir = Directory(p.join(pubspec.directory, tree));
      if (!dir.existsSync()) continue;
      for (final file in dir.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        scanned++;
        for (final d in topLevelDeclarations(file.readAsStringSync())) {
          final shared = sharedOf[d.name];
          if (shared == null) continue;
          violations.add(
            SeamViolation(
              'TOOLING-HOME',
              '${pubspec.name}/${_relative(file.path, from: pubspec.directory)} '
                  'declares ${d.name}; the tooling has it as $shared, and '
                  'Webwork uses it.',
            ),
          );
        }
      }
    }
  }
  if (scanned == 0) {
    violations.add(
      SeamViolation(
        'TOOLING-HOME',
        'no tom_webwork_* library, tool or test file was found under '
            '$webworkRoot — the walk found nothing, so it proved nothing.',
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Seam — the script worker's home (D4RT-HOST-HOME)
// ---------------------------------------------------------------------------

/// Where the resident script worker and the output transcript live, relative
/// to the workspace root: a directory, or one file of a package that holds
/// other things too.
const d4rtHostHomes = <String>[
  'tom_ai/d4rt/tom_d4rt_host/lib/src',
  'tom_ai/basics/tom_basics/lib/src/utilities/output_transcript.dart',
];

/// What Webwork's own copies were called, mapped to the shared name that
/// replaced them.
const d4rtHostFormerNames = <String, String>{
  'WebworkResidentScriptWorker': 'D4rtWorker',
  'WebworkScriptRequest': 'D4rtRunRequest',
  'WebworkScriptMessage': 'D4rtWorkerMessage',
  'webworkScriptWorkerMain': 'd4rtWorkerMain',
  'WebworkTranscriptStdout': 'D4rtCapturedStdout',
  'WebworkScriptOutput': 'TomOutputLine',
  'WebworkScriptStream': 'TomOutputStream',
  'WebworkScriptTranscript': 'TomOutputTranscript',
};

/// The public type and function names [d4rtHostHomes] declare.
({Set<String> types, Set<String> functions}) d4rtHostNames(
  String workspaceRoot,
) {
  final types = <String>{};
  final functions = <String>{};
  for (final home in d4rtHostHomes) {
    final path = p.join(workspaceRoot, home);
    final files = FileSystemEntity.isDirectorySync(path)
        ? Directory(path).listSync(recursive: true).whereType<File>()
        : [if (File(path).existsSync()) File(path)];
    for (final file in files) {
      if (!file.path.endsWith('.dart')) continue;
      for (final d in topLevelDeclarations(file.readAsStringSync())) {
        if (d.name.startsWith('_')) continue;
        if (const {'class', 'mixin', 'enum', 'typedef'}.contains(d.kind)) {
          types.add(d.name);
        } else if (d.kind == 'function') {
          functions.add(d.name);
        }
      }
    }
  }
  return (types: types, functions: functions);
}

/// D4RT-HOST-HOME: the resident script worker — the worker and its host, the
/// interpreter pool, the parsed-program cache, output capture
/// (`tom_d4rt_host`) — and the output transcript (`tom_basics`) are declared
/// in no `tom_webwork_*` library or test again.
///
/// They moved there with their tests and Webwork's copies were deleted, with
/// no re-export left behind; Webwork keeps its bridges, the DOM, the
/// permission resolution and its channel. A Webwork name is the shared name
/// bare, with `Webwork` in front, with `Webwork` in place of `D4rt`
/// (`WebworkProgramCache`), or one of [d4rtHostFormerNames].
List<SeamViolation> auditD4rtHostHome(
  String webworkRoot,
  String workspaceRoot,
) {
  final owned = d4rtHostNames(workspaceRoot);
  const anchors = {'D4rtHost', 'D4rtWorker', 'TomOutputTranscript'};
  if (!owned.types.containsAll(anchors)) {
    return [
      SeamViolation(
        'D4RT-HOST-HOME',
        '${d4rtHostHomes.join(', ')} declare none of ${anchors.join(', ')} — '
            'the worker moved or was renamed, so the walk would prove '
            'nothing.',
      ),
    ];
  }
  String capitalized(String name) =>
      name.isEmpty ? name : name[0].toUpperCase() + name.substring(1);
  final sharedOf = <String, String>{
    for (final name in owned.types) ...{
      name: name,
      'Webwork$name': name,
      if (name.startsWith('D4rt')) 'Webwork${name.substring(4)}': name,
    },
    for (final name in owned.functions) ...{
      name: name,
      'webwork${capitalized(name)}': name,
      if (name.startsWith('d4rt')) 'webwork${name.substring(4)}': name,
    },
    for (final entry in d4rtHostFormerNames.entries)
      if (owned.types.contains(entry.value) ||
          owned.functions.contains(entry.value))
        entry.key: entry.value,
  };
  final violations = <SeamViolation>[];
  var scanned = 0;
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    for (final tree in ['lib', 'test']) {
      final dir = Directory(p.join(pubspec.directory, tree));
      if (!dir.existsSync()) continue;
      for (final file in dir.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        scanned++;
        for (final d in topLevelDeclarations(file.readAsStringSync())) {
          final shared = sharedOf[d.name];
          if (shared == null) continue;
          violations.add(
            SeamViolation(
              'D4RT-HOST-HOME',
              '${pubspec.name}/${_relative(file.path, from: pubspec.directory)} '
                  'declares ${d.name}; the shared packages have it as '
                  '$shared, and Webwork uses it.',
            ),
          );
        }
      }
    }
  }
  if (scanned == 0) {
    violations.add(
      SeamViolation(
        'D4RT-HOST-HOME',
        'no tom_webwork_* library or test file was found under '
            '$webworkRoot — the walk found nothing, so it proved nothing.',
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
    'tom_ai/modules/tom_formula/lib/src/formula_functions.dart';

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
    for (final pubspec in auditedPackagesIn(webworkRoot))
      if (pubspec.name.startsWith('tom_webwork_'))
        (pubspec.name, p.join(pubspec.directory, 'lib')),
    ('tom_formula', p.join(workspaceRoot, formulaEngineHome)),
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
            '$package/${_relative(file.path, from: p.dirname(libPath))} '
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

  for (final pubspec in auditedPackagesIn(webworkRoot)) {
    if (pubspec.name != interpreterHostPackage) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      scanned++;
      final relative = _relative(file.path, from: pubspec.directory);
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

  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
      final relative = _relative(file.path, from: webworkRoot);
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
/// `tom_query` package, not a Webwork one (wave-1 reusable components
/// C.3).
const indexContractHome = 'tom_ai/basics/tom_query/lib';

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
/// extending a shared `tom_query` class that takes it, such as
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

  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
      final relative = _relative(file.path, from: webworkRoot);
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

/// Keywords a line can start a call-shaped match with; `Function` is the
/// function type (`typedef X = Future<void> Function(...)`), never a declared name.
const _notAFunction = {
  'if',
  'for',
  'while',
  'switch',
  'return',
  'await',
  'Function',
};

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
  final arguments = callArgumentsFrom(trimmed, head.end);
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
    for (final pubspec in auditedPackagesIn(webworkRoot))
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
          path: _relative(file.path, from: webworkRoot).replaceAll(r'\', '/'),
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
        : _leadingDuration(callArgumentsFrom(stripped, annotation.end));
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
      final arguments = callArgumentsFrom(stripped, call.end);
      final own = _perTestTimeout.firstMatch(arguments);
      if (own == null) continue;
      final bound = _leadingDuration(callArgumentsFrom(arguments, own.end));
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
        // A probe (the skip marker) is no part of the repository's code.
        if (!_generatedDirectories.contains(name) && !isSkipped(entry.path)) {
          walk(entry);
        }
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
            '${_relative(entry.path, from: webworkRoot)}:${i + 1} names the '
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
        '${_relative(d.file, from: webworkRoot)} exports the ${d.kind} $name '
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
      final relative = _relative(file.path, from: core);
      final source = stripDartComments(file.readAsStringSync());
      for (final match in directive.allMatches(source)) {
        final uri = match.group(1)!;
        String? reached;
        if (uri.startsWith('package:tom_webwork_core/')) {
          final rest = uri.substring('package:tom_webwork_core/'.length);
          reached = rest.startsWith('src/') ? p.join('lib', rest) : 'barrel';
        } else if (!uri.contains(':')) {
          reached = _relative(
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

/// `agent_tools.dart`'s constructor behind [consentFactory]: called in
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
/// `tom_core_agentic`'s `agent_tools.dart` lets any caller construct an `AgentToolRegistry`;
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
          '${_relative(file.path, from: webworkRoot)} constructs an '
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
    if (!pubspec.name.startsWith('tom_webwork_')) continue;
    final lib = Directory(p.join(pubspec.directory, 'lib'));
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      scanned++;
      final path = p.normalize(file.path);
      if (path == home) continue;
      final relative = _relative(path, from: webworkRoot);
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
/// key port, secret store, device settings, identity and locations of its
/// `settings.dart` with the protected value of `tom_crypto` (B.3), and the
/// keyed merge, conflict records, history stores and sync loop of
/// `tom_core_sync` (B.2), and the provider contract, run events, sessions,
/// trails and Node search of `tom_llm` (B.6, whose names carry the `Llm`
/// prefix rather than `Tom`), and the transports, sessions and server install
/// of `tom_core_agentic`'s `agent_sdk.dart` (B.6, prefix `AgentSdk`), and the
/// tool framework, scope, invocation, audit trail and preview-then-apply of
/// its `agent_tools.dart` (B.6, prefix `Agent`), and the index contract,
/// property-query evaluator, sorter and backlink index of `tom_query`
/// (C.3) follow the same rule — so a Webwork-prefixed copy of the engine, the
/// scheduler, the merge, the provider port or the query evaluator cannot come
/// back beside the shared one. A Webwork type that extends or implements the
/// shared type it is named after is an instance of it, not a copy.
const sharedComponentHomes = <String>[
  sharedUtilitiesHome,
  'tom_ai/core/tom_core_storage/lib/src',
  'tom_ai/core_extension/tom_core_sync/lib/src',
  'tom_ai/basics/tom_crypto/lib/src',
  'tom_ai/core_extension/tom_kdbx_store/lib/src',
  'tom_ai/basics/tom_llm/lib/src',
  'tom_ai/core_extension/tom_core_agentic/lib/src/agent_sdk',
  'tom_ai/core_extension/tom_core_agentic/lib/src/agent_tools',
  'tom_ai/basics/tom_query/lib/src',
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
  for (final pubspec in auditedPackagesIn(webworkRoot)) {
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
            '${pubspec.name}/${_relative(file.path, from: pubspec.directory)} '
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
// Seam — the shared modules stay shareable (REUSABLE)
// ---------------------------------------------------------------------------

/// Where the shared modules live, each folder relative to the workspace root
/// (a message names it so; the audit reads it beside the `app_webwork` root):
/// `tom_modules`, with the Tom UI modules Webwork's reusable UI is
/// (`tom_ui_support`, `tom_host_ui`, …), and `tom_modules_media`, the media
/// packages (`tom_media_model`, …).
const reusableTrees = <String>['tom_ai/modules', 'tom_ai/modules_media'];

/// Packages a reusable package may not name: the product's own, and the two
/// copyleft dependencies whose licence it would inherit.
const reusableBannedPrefixes = <String>['tom_webwork_'];
const reusableBannedPackages = <String>{
  'kdbx',
  'tom_kdbx',
  'appflowy_editor',
  'tom_kdbx_store',
};

/// Modules whose default entry point is not for every platform, each with
/// why. A test-support package runs in a test on the VM: it is built on
/// `flutter_test` and reads files, so it has no platform half to split off.
const reusableIoEntryExemptions = <String, String>{
  'tom_ui_testing':
      'test support: imported only by tests, which run on the '
      'VM (the golden harness reads fonts from disk)',
};

bool _bannedForReusable(String package) =>
    reusableBannedPackages.contains(package) ||
    reusableBannedPrefixes.any(package.startsWith);

/// REUSABLE: every package in `tom_modules` — the shared models and the Tom
/// UI modules Webwork takes its reusable UI from — and in `tom_modules_media`
/// stays usable by any Tom application (wave-1 reusable components, decision
/// 3 of the extraction). Every folder of [reusableTrees] is held to it, and
/// each has to hold a package: a folder the walk finds empty proved nothing.
///
/// Four facts make that true, and each is checked: its pubspec names no
/// `tom_webwork_*` package and neither `kdbx` nor `appflowy_editor` (GPL-3.0 and
/// MPL-2.0 — a BSD package that depended on either would not be BSD alone); no file in
/// it imports one; no relative import leaves the package directory; and it
/// carries a BSD 3-Clause `LICENSE`. A fifth keeps it usable by every
/// platform Webwork runs on: the default entry point (`lib/<name>.dart`)
/// exists and reaches neither `dart:io` nor `package:web` — platform halves
/// have entry points of their own. The fifth applies only to the modules a
/// Webwork package depends on: a module only another application uses (a
/// host process, say) is that application's to shape.
List<SeamViolation> auditReusablePackages(
  String webworkRoot, {
  Map<String, String> ioEntryExemptions = reusableIoEntryExemptions,
  List<String> trees = reusableTrees,
}) {
  final violations = <SeamViolation>[];
  final packages = <Pubspec>[];
  final treeOf = <String, String>{};
  for (final tree in trees) {
    final found = packagesIn(p.normalize(p.join(webworkRoot, '..', tree)));
    if (found.isEmpty) {
      violations.add(
        SeamViolation(
          'REUSABLE',
          'no package under $tree/ — the walk found nothing, so it proved '
              'nothing.',
        ),
      );
    }
    for (final pubspec in found) {
      packages.add(pubspec);
      treeOf[pubspec.directory] = tree;
    }
  }
  if (packages.isEmpty) return violations;
  // The modules some Webwork package names, in any dependency section.
  final usedByWebwork = {
    for (final consumer in auditedPackagesIn(webworkRoot))
      ...consumer.dependencies,
  };
  for (final pubspec in packages) {
    final where =
        '${treeOf[pubspec.directory]}/${p.basename(pubspec.directory)}';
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
      // Links are not followed: an example's generated
      // `<platform>/flutter/ephemeral/.plugin_symlinks` points at plugin
      // sources outside the module (and on Windows, links that need not
      // resolve), which are no part of it.
      for (final file in dir
          .listSync(recursive: true, followLinks: false)
          .whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final relative = _relative(file.path, from: pubspec.directory);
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
    if (!usedByWebwork.contains(pubspec.name)) continue;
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
    if (ioEntryExemptions.containsKey(pubspec.name)) continue;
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
  final names = {for (final pubspec in packages) pubspec.name};
  for (final exempt in ioEntryExemptions.keys) {
    if (!names.contains(exempt)) {
      violations.add(
        SeamViolation(
          'REUSABLE',
          'the default-entry exemptions name $exempt, which is not a package '
              'under ${trees.join('/ or ')}/ any more; drop the exemption.',
        ),
      );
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
    label: 'KDBX-STORE KDBX is reached only through tom_kdbx_store',
    run: (w, _) => auditKdbxThroughStore(w),
  ),
  (
    label: 'D12-CI   dependency direction (Webwork -> Forge)',
    run: (_, ws) => auditDependencyDirection(ws),
  ),
  (label: 'S8       one write path', run: (w, _) => auditWritePath(w)),
  (label: 'S8-R     one reversal path', run: (w, _) => auditReversalPath(w)),
  (
    label: 'SECTION-HOST a section frame and its bodies reach only their host',
    run: (w, _) => auditSectionHost(w),
  ),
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
    label: 'S7       the formula engine lives in tom_formula',
    run: (w, ws) => auditFormulaEngineHome(w, ws),
  ),
  (
    label: 'TODO-HOME the todo model lives in tom_todo_model',
    run: (w, ws) => auditTodoModelHome(w, ws),
  ),
  (
    label:
        'FILES-HOME the file system lives in tom_file_system, tom_file_session',
    run: (w, ws) => auditFileSystemHome(w, ws),
  ),
  (
    label: 'EDITORS-HOME the file editors live in tom_file_editors',
    run: (w, ws) => auditFileEditorHome(w, ws),
  ),
  (
    label: 'UI-HOME  notices and the golden harness live in the Tom UI modules',
    run: (w, ws) => auditUiHelperHome(w, ws),
  ),
  (
    label: 'TESTSUPPORT-HOME shared test support lives beside what it supports',
    run: (w, ws) => auditTestSupportHome(w, ws),
  ),
  (
    label:
        'TOOLING-HOME the CI framework and the audit engines live in '
        'tom_build_base and tom_build_kit',
    run: (w, ws) => auditToolingHome(w, ws),
  ),
  (
    label:
        'D4RT-HOST-HOME the script worker lives in tom_d4rt_host, the '
        'transcript in tom_basics',
    run: (w, ws) => auditD4rtHostHome(w, ws),
  ),
  (
    label: 'CAL-HOME the calendar model lives in tom_calendar_model',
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
    label: 'REUSABLE the shared modules name no Webwork package, link anywhere',
    run: (w, _) => auditReusablePackages(w),
  ),
  (
    label:
        'BROWSER-REACH the browser root reaches no Workspace browser, '
        'Markdown editor, Mermaid view or webview',
    run: (w, _) => auditBrowserRootReach(w),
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

/// [path] relative to [from], with `/` as the separator on every host: the
/// audit's findings name files the same way on Windows as elsewhere, and its
/// checks compare such paths against `/`-separated literals.
String _relative(String path, {String? from}) =>
    p.relative(path, from: from).replaceAll(r'\', '/');
