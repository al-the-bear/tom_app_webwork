/// woneprpc57 — two more seams audited, and the negative controls that make
/// them worth having.
///
/// `specification.webwork.md` §6 states **33** wave-1 integration obligations
/// and §6.8 now classifies each as mechanical / test / prose. This file holds
/// the two newly mechanised ones. The classification itself is the larger half
/// of the work and lives in the spec, because a claim about what *cannot* be
/// checked has no home in a test.
///
/// Both checks follow woneprpb16's rule: a rule that has never been violated
/// tells you nothing about whether its checker would notice. So each is
/// exercised twice — against the real tree, where it holds, and against a
/// synthetic tree built to cross it.
///
/// The two were chosen because the code **already satisfies** them. Three
/// other obligations are mechanical in principle and are not here, for a
/// reason recorded in §6.8 rather than hidden: S9's literal form
/// ("per-feature `if (type == password)` checks are prohibited") is crossed 24
/// times in `lib/`, and most of those are a different question — what a UI
/// *offers* rather than what a projection *contributes*; and S20/S33 name a
/// closed block and delta set that no constant declares, so there is nothing
/// to walk. Mechanising either means changing code first, which a tooling todo
/// should not smuggle in.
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
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'woneprpc57'));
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

  String pubspec(String name) =>
      'name: $name\nenvironment:\n  sdk: ^3.10.8\n';

  group('WONEPRPC57 S7 — the formula engine lives in tom_core_formula', () {
    const engine = 'tom_ai/core/tom_core_formula/lib/src/engine.dart';
    const engineSource =
        'class SheetEngine {}\nclass FormulaParser {}\n'
        'class FormulaEvaluator {}\nclass FormulaSheet {}\n';

    test('C57-01: the real tree holds [0921]', () {
      expect(
        auditFormulaEngineHome(webworkRoot, workspaceRoot),
        isEmpty,
        reason:
            'D5 §7 projects computed values from a headless walk, so the '
            'engine cannot live behind a Flutter package',
      );
    });

    test('C57-02: a Webwork package declaring an engine type, bare or '
        'Webwork-prefixed, fires [0921]', () {
      final offending = fixture({
        engine: engineSource,
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/sheet.dart': 'class WebworkFormulaSheet {}',
        'tom_webwork_spreadsheets/pubspec.yaml': pubspec(
          'tom_webwork_spreadsheets',
        ),
        // The divergence S28 is about: a second engine, in the grid package.
        'tom_webwork_spreadsheets/lib/src/grid_engine.dart':
            'class SheetEngine {}',
      });

      final violations = auditFormulaEngineHome(offending, offending);
      expect(violations, hasLength(2));
      expect(violations.map((v) => v.seam).toSet(), {'S7'});
      final text = violations.map((v) => v.message).join('\n');
      expect(text, contains('tom_webwork_spreadsheets declares SheetEngine'));
      expect(text, contains('tom_webwork_core declares WebworkFormulaSheet'));
    });

    test('C57-03: a consumer that merely *names* the engine, or builds an '
        'instance of a shared type, does not fire [0921]', () {
      // The rule is on declarations. A grid using `SheetEngine` is the design;
      // stated as an import ban it would forbid the consumer from consuming.
      final clean = fixture({
        engine: engineSource,
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/sheets.dart':
            'class WebworkFormulaSheet implements FormulaSheet {}',
        'tom_webwork_spreadsheets/pubspec.yaml': pubspec(
          'tom_webwork_spreadsheets',
        ),
        'tom_webwork_spreadsheets/lib/grid.dart':
            'void draw(FormulaEvaluator e) { e.toString(); }',
      });
      expect(auditFormulaEngineHome(clean, clean), isEmpty);
    });

    test('C57-04: a tree where tom_core_formula declares no engine is '
        'reported [0921]', () {
      // Anti-vacuity. Without it the check passes on an empty checkout, and
      // would keep passing if the engine were deleted.
      final empty = fixture({
        'tom_ai/core/tom_core_formula/lib/nothing.dart': 'class Unrelated {}',
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
      });
      final violations = auditFormulaEngineHome(empty, empty);
      expect(violations, hasLength(1));
      expect(violations.single.message, contains('prove nothing'));
    });
  });

  group("WONEPRPC57 S2 — references go through core's factory", () {
    test('C57-05: the real tree holds [0921]', () {
      expect(auditReferenceConstruction(webworkRoot), isEmpty,
          reason: "D26 widens a reference to three fields; every literal field "
              'list outside core is a site that survey has to find');
    });

    test('C57-06: a consumer building one from a field list fires [0921]', () {
      final offending = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/ref.dart': 'class WebworkRef {}',
        'tom_webwork_calendars/pubspec.yaml': pubspec('tom_webwork_calendars'),
        'tom_webwork_calendars/lib/view.dart':
            'void open(String id) { resolve(WebworkRef(sectionId: id)); }',
        'tom_webwork_todos/pubspec.yaml': pubspec('tom_webwork_todos'),
        'tom_webwork_todos/lib/board.dart': 'void ok() {}',
      });

      final violations = auditReferenceConstruction(offending);
      expect(violations, hasLength(1));
      expect(violations.single.seam, 'S2');
      expect(violations.single.message, contains('tom_webwork_calendars'));
      expect(violations.single.message, contains('WebworkRef.section'));
    });

    test('C57-07: the factory form does not fire [0921]', () {
      final clean = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/ref.dart': 'class WebworkRef {}',
        'tom_webwork_calendars/pubspec.yaml': pubspec('tom_webwork_calendars'),
        'tom_webwork_calendars/lib/view.dart':
            'void open(String id) { resolve(WebworkRef.section(id)); }',
        'tom_webwork_todos/pubspec.yaml': pubspec('tom_webwork_todos'),
        'tom_webwork_todos/lib/board.dart':
            'void take(WebworkRef r) { r.toString(); }',
      });
      expect(auditReferenceConstruction(clean), isEmpty,
          reason: 'naming the type, and calling the named factory, are both '
              'the design — only the field list is the crossing');
    });

    test('C57-08: core itself is exempt, because it declares them [0921]', () {
      final clean = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/codec.dart':
            'WebworkChild read() => WebworkChild(ref: r, embedded: true);',
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'tom_webwork_ui/lib/shell.dart': 'void ok() {}',
        'tom_webwork_todos/pubspec.yaml': pubspec('tom_webwork_todos'),
        'tom_webwork_todos/lib/board.dart': 'void ok() {}',
      });
      expect(auditReferenceConstruction(clean), isEmpty,
          reason: 'the model layer, the YAML codec and D5 §2 extraction all '
              'legitimately assemble a reference from parts');
    });

    test('C57-09: a tree with almost no consumers is reported [0921]', () {
      final thin = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/ref.dart': 'class WebworkRef {}',
      });
      final violations = auditReferenceConstruction(thin);
      expect(violations, hasLength(1));
      expect(violations.single.message, contains('proved nothing'));
    });
  });

  group('WONEPRPC57 the audit reports every seam it holds', () {
    test('C57-10: `auditAllSeams` includes every seam added since [0921]', () {
      // The trap this closes: an audit function that exists, passes its own
      // tests, and is never called by the command CI runs. Asserted by
      // crossing both seams in one fixture and requiring both to surface.
      final offending = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/engine.dart': 'class SheetEngine {}',
        'tom_webwork_spreadsheets/pubspec.yaml':
            pubspec('tom_webwork_spreadsheets'),
        'tom_webwork_spreadsheets/lib/grid.dart': 'class FormulaParser {}',
        'tom_webwork_calendars/pubspec.yaml': pubspec('tom_webwork_calendars'),
        'tom_webwork_calendars/lib/view.dart':
            'void f() { resolve(WebworkRef(sectionId: x)); }',
        // D35 §2 — the interpreter host naming the full registry instead of
        // the set its presentation is filtered down to.
        'tom_webwork_scripts/pubspec.yaml': pubspec('tom_webwork_scripts'),
        'tom_webwork_scripts/lib/bridges.dart':
            'void f() { webworkAgentTools.require(n); }',
        // A test that finds its root by counting.
        'tom_webwork_core/test/support/workspace_roots.dart':
            'Object tomFindRepositoryRoot() => 1;',
        'tom_webwork_core/test/counting_test.dart':
            "void main() { Directory('\u002e\u002e'); }"
                .replaceAll(r'\u002e', '.'),
      });

      final seams = auditAllSeams(
        webworkRoot: offending,
        workspaceRoot: offending,
      ).map((v) => v.seam).toSet();

      expect(seams, containsAll(<String>['S7', 'S2', 'D35-2', 'TEST-ROOT', 'S5']),
          reason: 'a seam the aggregate does not call is a seam CI does not '
              'run, whatever its own test says');
    });
  });
}
