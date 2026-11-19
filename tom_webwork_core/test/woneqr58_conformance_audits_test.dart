/// woneqr58 (2, 4, 5, 6) — the §8 seam audits nothing ran, and the two new
/// ones.
///
/// Four audits ran only when somebody ran `check_package_seams.dart`:
/// S8-A, S11, S28 and (in part) D35-2. An audit nobody runs is a rule nobody
/// holds, so each is exercised here twice, by woneprpb16's rule: against the
/// real tree, where it holds, and against a synthetic tree built to cross it —
/// including the anti-vacuity branches, because a walk that found nothing
/// proves nothing and has to say so.
///
/// Two audits are new (S27, D35-5.2), with the same pair of tests each, and a
/// meta-test closes the loop: it reads the audit list out of the tool and fails
/// on any audit that no test calls, so the next one cannot repeat this.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';

import '../tool/package_seams.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);

  // Per the workspace rule, scratch trees go to <ws-root>/ztmp.
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'woneqr58'));
  var counter = 0;

  String fixture(Map<String, String> files) {
    final root = p.join(scratch.path, 'f${counter++}');
    final dir = Directory(root);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    for (final entry in files.entries) {
      final file = File(p.join(root, entry.key));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    return root;
  }

  String pubspec(String name) => 'name: $name\nenvironment:\n  sdk: ^3.10.8\n';

  /// [count] innocuous library files in [package], so a fixture clears an
  /// audit's minimum-scan floor without that floor being what it tests.
  Map<String, String> filler(String package, int count) => {
    for (var i = 0; i < count; i++)
      '$package/lib/src/filler_$i.dart': 'int filler$i() => $i;\n',
  };

  // ─────────────────────────────────────────────────────────────────────────
  group('WONEQR58-2a S8-A — one authoring path to the collaboration store', () {
    test('WONEQR58-2a1: the real tree holds', () {
      expect(auditAnnotationAuthoringPath(webworkRoot), isEmpty);
    });

    test('WONEQR58-2a2: a mutator called outside the exemptions fires; the '
        'exempt files and a comment do not', () {
      final root = fixture({
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        ...filler('tom_webwork_ui', 20),
        'tom_webwork_ui/lib/src/board_drop.dart':
            'void drop(store) { store.addComment(1); }\n',
        // The authoring path itself, and a comment that names a mutator.
        'tom_webwork_ui/lib/src/annotation_edit.dart':
            'void edit(store) { store.updateTodo(1); }\n',
        'tom_webwork_ui/lib/src/notes.dart':
            '// never call store.removeTodo( directly\nint x = 1;\n',
      });
      final violations = auditAnnotationAuthoringPath(root);
      expect(violations, hasLength(1));
      expect(violations.single.seam, 'S8-A');
      expect(violations.single.message, contains('board_drop.dart'));
      expect(violations.single.message, contains('addComment'));
    });

    test('WONEQR58-2a3: a tree too small to prove anything says so', () {
      final root = fixture({
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        ...filler('tom_webwork_ui', 3),
      });
      final violations = auditAnnotationAuthoringPath(root);
      expect(violations, hasLength(1));
      expect(violations.single.message, contains('proved nothing'));
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  group('WONEQR58-2b S11 — a transport hook is not an entry point', () {
    test('WONEQR58-2b1: the real tree holds', () {
      expect(auditStoreTransportHooks(webworkRoot), isEmpty);
    });

    const protectedStore = '''
class FolderStore extends WebworkAnnotationStoreBase {
  @override
  @protected
  Future<void> loadAll() async {}

  @override
  @protected
  Future<void> persist() async {}

  @override
  @protected
  Future<void> retireSource() async {}
}
''';

    test('WONEQR58-2b2: an override without @protected fires; a same-named '
        'method outside a store does not', () {
      final root = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/stores.dart':
            '''
$protectedStore
class IssueStore extends WebworkAnnotationStoreBase {
  @override
  Future<void> loadAll() async {}
}

class WebworkBackendMigration {
  Future<void> retireSource() async {}
}
''',
      });
      final violations = auditStoreTransportHooks(root);
      expect(violations, hasLength(1));
      expect(violations.single.seam, 'S11');
      expect(violations.single.message, contains('loadAll'));
      expect(violations.single.message, contains('stores.dart'));
    });

    test('WONEQR58-2b3: fewer than four hook declarations is a walk that '
        'proved nothing', () {
      final root = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/stores.dart': protectedStore,
      });
      final violations = auditStoreTransportHooks(root);
      expect(violations, hasLength(1));
      expect(violations.single.message, contains('only 3'));
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  group('WONEQR58-2c S28 — one formula catalog, several callers', () {
    const home = formulaCatalogHome;
    final catalog = {
      'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
      home:
          "final formulaCatalog = {};\n"
          "num call(String n) { switch (n) { case 'SUM': return 1; } "
          "return 0; }\n",
      'tom_ai/modules/tom_formula/lib/src/formula_engine.dart':
          'class FunctionCall {}\n',
    };

    test('WONEQR58-2c1: the real tree holds', () {
      expect(auditFormulaCatalogDispatch(webworkRoot, workspaceRoot), isEmpty);
    });

    test('WONEQR58-2c2: the catalog alone may branch on a name', () {
      final root = fixture(catalog);
      expect(auditFormulaCatalogDispatch(root, root), isEmpty);
    });

    test('WONEQR58-2c3: a planted case \'SUM\' in a formula file fires; an '
        'RRULE COUNT and a comment do not', () {
      final root = fixture({
        ...catalog,
        'tom_webwork_spreadsheets/pubspec.yaml': pubspec(
          'tom_webwork_spreadsheets',
        ),
        'tom_webwork_spreadsheets/lib/src/grid_eval.dart':
            "num eval(FormulaNode n, String name) {\n"
            "  // case 'MAX' is explained here, not branched on\n"
            "  switch (name) { case 'SUM': return 2; }\n"
            "  return 0;\n}\n",
        'tom_webwork_core/lib/src/ical/recurrence.dart':
            "int f(String k) { switch (k) { case 'COUNT': return 1; } "
            "return 0; }\n",
      });
      final violations = auditFormulaCatalogDispatch(root, root);
      expect(violations, hasLength(1));
      expect(violations.single.seam, 'S28');
      expect(violations.single.message, contains('grid_eval.dart'));
      expect(violations.single.message, contains('"SUM"'));
    });

    test('WONEQR58-2c4: a collapsed scope is reported', () {
      final root = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        home: catalog[home]!,
      });
      final violations = auditFormulaCatalogDispatch(root, root);
      expect(violations, hasLength(1));
      expect(violations.single.message, contains('scope collapsed'));
    });

    test('WONEQR58-2c5: a missing home file is reported', () {
      final root = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_ai/modules/tom_formula/lib/src/formula_engine.dart':
            'class FunctionCall {}\n',
        'tom_ai/modules/tom_formula/lib/src/catalog_moved.dart':
            'final formulaCatalog = {};\n',
      });
      final violations = auditFormulaCatalogDispatch(root, root);
      expect(violations, hasLength(1));
      expect(violations.single.message, contains('was not found'));
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  // WONEQR53-10a/-10b hold the real tree and the naming branch; these are the
  // two anti-vacuity branches nothing exercised.
  group('WONEQR58-2d D35-2 — the script tool set is derived', () {
    test('WONEQR58-2d1: no scripts package is a walk that proved nothing', () {
      final root = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/core.dart': 'int x = 1;\n',
      });
      final violations = auditScriptToolSet(root);
      expect(violations, hasLength(1));
      expect(violations.single.seam, 'D35-2');
      expect(violations.single.message, contains('no $interpreterHostPackage'));
    });

    test('WONEQR58-2d2: a scripts package that never names the derived set '
        'is reported, though it names no full registry either', () {
      final root = fixture({
        '$interpreterHostPackage/pubspec.yaml': pubspec(interpreterHostPackage),
        '$interpreterHostPackage/lib/bridges.dart':
            '// $scriptToolSetSymbol is only mentioned in a comment\n'
            'final tools = [];\n',
      });
      final violations = auditScriptToolSet(root);
      expect(violations, hasLength(1));
      expect(
        violations.single.message,
        contains('names $scriptToolSetSymbol nowhere'),
      );
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  group('WONEQR58-4 S27 — the DOM reaches no store, codec or model-internal '
      'member', () {
    // Spelled in two halves: S8's write-path audit reads test files too, and a
    // literal `.apply…` write here would be one, fixture or not.
    const hand = 'apply';
    const section = '''
class WebworkSection {
  @internal
  set applyHeadline(String value) => _h = value;

  @internal
  set applyContent(Map<String, Object?> value) => _c = value;

  @internal
  void applyOwner(Object? document) {}
}
''';
    const document = '''
class WebworkDocument {
  @internal
  void adoptSection(Object section, {Object? origin}) {}

  @internal
  Object? restoreChildren(
    Object edit,
  ) => null;
}
''';
    Map<String, String> tree(Map<String, String> scripting) => {
      'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
      'tom_webwork_core/lib/src/model/section.dart': section,
      'tom_webwork_core/lib/src/model/document.dart': document,
      for (var i = 0; i < 5; i++)
        'tom_webwork_core/lib/src/scripting/clean_$i.dart':
            "import '../model/document.dart';\n"
            "import '../storage/document_store.dart';\n"
            '// section.${hand}Content is what a DOM must not call\n'
            'int f$i() => $i;\n',
      for (final entry in scripting.entries)
        'tom_webwork_core/lib/src/scripting/${entry.key}': entry.value,
    };

    test('WONEQR58-4a: the real tree holds', () {
      expect(auditDomReach(webworkRoot), isEmpty);
    });

    test('WONEQR58-4b: the internal members are discovered from the model', () {
      final core = p.join(webworkRoot, 'tom_webwork_core');
      final sectionNames = internalMemberNames(
        File(p.join(core, 'lib/src/model/section.dart')).readAsStringSync(),
      );
      final documentNames = internalMemberNames(
        File(p.join(core, 'lib/src/model/document.dart')).readAsStringSync(),
      );
      expect(sectionNames, containsAll(['applyContent', 'applyChildren']));
      expect(
        documentNames,
        containsAll(['adoptSection', 'restoreSectionFields', 'applyMerged']),
      );
      expect(internalMemberNames(document), [
        'adoptSection',
        'restoreChildren',
      ]);
    });

    test('WONEQR58-4c: negative control — a clean scripting tree passes, a '
        'storage import and a comment included', () {
      expect(auditDomReach(fixture(tree({}))), isEmpty);
    });

    test('WONEQR58-4d: a codec import, a store import, the core barrel and an '
        'internal setter each fire', () {
      final root = fixture(
        tree({
          'snapshot.dart': "import '../yaml/section_codec.dart';\n",
          'persist.dart':
              "import 'package:tom_webwork_core/src/store/bundle_store.dart';\n",
          'barrel.dart':
              "import 'package:tom_webwork_core/tom_webwork_core.dart';\n",
          'poke.dart': 'void poke(s) { s.${hand}Content = {}; }\n',
        }),
      );
      final violations = auditDomReach(root);
      expect(violations.map((v) => v.seam).toSet(), {'S27'});
      final messages = violations.map((v) => v.message).join('\n');
      expect(violations, hasLength(4), reason: messages);
      expect(messages, contains('snapshot.dart imports ../yaml/'));
      expect(messages, contains('persist.dart imports package:'));
      expect(messages, contains('barrel.dart'));
      expect(messages, contains('poke.dart uses applyContent'));
    });

    test('WONEQR58-4e: an empty scripting tree or an undiscoverable model is '
        'a check that proved nothing', () {
      final root = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/model/section.dart': 'class S {}\n',
      });
      final messages = auditDomReach(root).map((v) => v.message).join('\n');
      expect(messages, contains('only 0 file(s)'));
      expect(messages, contains('only 0 @internal'));
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  group('WONEQR58-5/6 D35-5.2 — consent is read from the invocation and '
      'minted only by the grant', () {
    Map<String, String> tree(Map<String, String> extra) => {
      'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
      'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
      ...filler('tom_webwork_core', 20),
      // The record may do anything with its own flag.
      consentHome:
          'class Inv { final bool allowExecution = false; '
          'Object g() => AgentInvocation.withExecution(); '
          "Object m = {'allowScriptExecution': 1}; }\n",
      consentKeySpelling:
          "class P { static const excludedKey = 'allowScriptExecution'; }\n",
      consentGrantSite:
          'Object grant() => '
          'webworkAgentInvocationWithScriptExecution(residualRiskShown: '
          "'');\n",
      'tom_webwork_core/lib/src/agents/tool.dart': '''
bool gate(context, invocation, raw, key) {
  if (!context.allowExecution) return false;
  final toolContext = context;
  if (raw.containsKey(WebworkPreferences.excludedKey)) return false;
  if (key == WebworkPreferences.excludedKey) return false;
  // prefs.allowExecution would be a read; this comment is not one
  return invocation.allowExecution && toolContext.allowExecution;
}
''',
      for (final entry in extra.entries) entry.key: entry.value,
    };

    test('WONEQR58-5a: the real tree holds', () {
      expect(auditScriptConsent(webworkRoot), isEmpty);
    });

    test('WONEQR58-5b: negative control — reads from an invocation or a tool '
        'context, and a rejection by key, pass', () {
      expect(auditScriptConsent(fixture(tree({}))), isEmpty);
    });

    test('WONEQR58-5c: a read from preferences, a document or settings fires', () {
      final root = fixture(
        tree({
          'tom_webwork_ui/lib/src/run.dart': '''
bool a(prefs) => prefs.scripting.allowExecution;
bool b(document) => document.allowExecution;
bool c(settings) => settings.agentTools().allowExecution;
''',
          'tom_webwork_core/lib/src/doc_read.dart':
              "Object? d(doc) => doc.preferences['scripting']?['allowScriptExecution'];\n",
          'tom_webwork_core/lib/src/settings_read.dart':
              'Object? e(fragment) => fragment[WebworkPreferences.excludedKey];\n',
        }),
      );
      final violations = auditScriptConsent(root);
      expect(violations.map((v) => v.seam).toSet(), {'D35-5.2'});
      final messages = violations.map((v) => v.message).join('\n');
      expect(
        messages,
        contains(
          'run.dart reads allowExecution from '
          '"scripting"',
        ),
      );
      expect(messages, contains('from "document"'));
      expect(
        messages,
        contains('from an expression'),
        reason: 'a call result is no invocation the walk can recognise',
      );
      expect(
        messages,
        contains(
          'doc_read.dart reads allowScriptExecution out '
          'of a map',
        ),
      );
      expect(messages, contains('doc_read.dart spells'));
      expect(
        messages,
        contains(
          'settings_read.dart reads allowScriptExecution '
          'out of a map',
        ),
      );
      expect(violations, hasLength(6), reason: messages);
    });

    test('WONEQR58-6a: the Webwork mint called anywhere but the grant '
        'dialog, or the framework constructor anywhere but the home, fires — '
        'a tear-off included', () {
      final root = fixture(
        tree({
          'tom_webwork_ui/lib/src/token_login.dart':
              'Object f() => webworkAgentInvocationWithScriptExecution('
              "residualRiskShown: '');\n",
          'tom_webwork_core/lib/src/remote.dart':
              'final mint = AgentInvocation.withExecution;\n',
          'tom_webwork_core/lib/src/tear_off.dart':
              'final mint = webworkAgentInvocationWithScriptExecution;\n',
        }),
      );
      final messages = auditScriptConsent(
        root,
      ).map((v) => v.message).join('\n');
      expect(
        messages,
        contains(
          'token_login.dart calls webworkAgentInvocationWithScriptExecution',
        ),
      );
      expect(
        messages,
        contains(
          'tear_off.dart calls webworkAgentInvocationWithScriptExecution',
        ),
      );
      expect(
        messages,
        contains('remote.dart calls AgentInvocation.withExecution'),
      );
    });

    test('WONEQR58-6b: a grant site that stopped granting, or no holder read '
        'at all, is reported', () {
      final files = tree({})
        ..[consentGrantSite] = 'Object grant() => null;\n'
        ..['tom_webwork_core/lib/src/agents/tool.dart'] = 'int x = 1;\n';
      final messages = auditScriptConsent(
        fixture(files),
      ).map((v) => v.message).join('\n');
      expect(
        messages,
        contains('does not call webworkAgentInvocationWithScriptExecution'),
      );
      expect(messages, contains('no read of allowExecution'));
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  group('WONEQR58-2e every audit the command runs is run by a test', () {
    final source = File(
      p.join(webworkRoot, 'tom_webwork_core/tool/package_seams.dart'),
    ).readAsStringSync();

    /// The audit functions [seamAudits] calls, read from its declaration.
    List<String> listedAudits() {
      final start = source.indexOf('final List<SeamAudit> seamAudits = [');
      expect(start, isNonNegative, reason: 'seamAudits is declared');
      final end = source.indexOf('\n];', start);
      return [
        for (final m in RegExp(
          r'\b(audit\w+)\(',
        ).allMatches(source.substring(start, end)))
          m.group(1)!,
      ];
    }

    test('WONEQR58-2e1: the source parse sees every entry of the list', () {
      final names = listedAudits();
      expect(
        names,
        hasLength(seamAudits.length),
        reason: 'one audit call per entry, or the parse below misses some',
      );
      expect(names.toSet(), hasLength(names.length));
    });

    test('WONEQR58-2e2: the command iterates the shared list, and its count '
        'word matches it', () {
      final cli = File(
        p.join(webworkRoot, 'tom_webwork_core/tool/check_package_seams.dart'),
      ).readAsStringSync();
      expect(cli, contains('audits: seamAudits'),
          reason: 'the command hands the shared list to the engine runner');
      expect(
        cli,
        isNot(contains(RegExp(r'audit[A-Z]\w*\('))),
        reason: 'an audit called by the command directly bypasses the list',
      );
      const words = {
        25: 'twenty-five',
        26: 'twenty-six',
        27: 'twenty-seven',
        28: 'twenty-eight',
        29: 'twenty-nine',
        30: 'thirty',
        31: 'thirty-one',
        32: 'thirty-two',
        33: 'thirty-three',
        34: 'thirty-four',
        35: 'thirty-five',
        36: 'thirty-six',
        37: 'thirty-seven',
        38: 'thirty-eight',
        39: 'thirty-nine',
        40: 'forty',
        41: 'forty-one',
        42: 'forty-two',
        43: 'forty-three',
      };
      expect(
        cli,
        contains(
          'All ${words[seamAudits.length]} package '
          'boundaries hold.',
        ),
      );
    });

    test('WONEQR58-2e3: each listed audit is called by some test', () {
      // This file is included: the parse above names the audits through a
      // pattern, never as a call, so only a real test here counts.
      final tests = [
        for (final file in Directory(
          p.join(webworkRoot, 'tom_webwork_core/test'),
        ).listSync(recursive: true).whereType<File>())
          if (file.path.endsWith('_test.dart')) file.readAsStringSync(),
      ];
      final missing = [
        for (final name in listedAudits())
          if (!tests.any((t) => t.contains('$name('))) name,
      ];
      expect(
        missing,
        isEmpty,
        reason: 'an audit only the CLI runs is a rule nobody holds',
      );
    });
  });
}
