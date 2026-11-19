/// woneprpb16 — the package boundaries of the arc, checked and *proved to be
/// checkable*.
///
/// The arc states the package rules in prose (`specification.webwork.docspecs.md` §5
/// and obligations S26 and S8; `wave1.spec_forge_integration.webwork.md` §8;
/// `wave1.spec_core_model.webwork.docspecs.md` §2.3). One of
/// them was quietly undone by a single `export` line and nobody noticed for a
/// wave, which is the whole reason `tool/package_seams.dart` exists.
///
/// **This file is the half that cannot be written by inspection.** Its sibling
/// `woneprp5_entry_point_seams_test.dart` asserts that the real tree obeys the
/// rules; a rule that is never violated tells you nothing about whether the
/// checker would notice if it were. So every seam here is exercised twice: once
/// against the real tree (it holds), and once against a synthetic tree built to
/// cross it (the checker fires, with a message that names the crossing).
///
/// The synthetic trees are the load-bearing half. Three of the four seams are
/// currently *clean by construction* rather than by enforcement —
/// `tom_webwork_scripts` does not exist yet, so the interpreter rule has no
/// real dependant to find, and the dependency direction has never been crossed.
/// Without a fixture, those two tests would pass on an empty checkout.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';

import '../tool/package_seams.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);

  // Per the workspace rule, scratch trees go to <ws-root>/ztmp, never the
  // system temp directory — they are build artifacts of this repo.
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'woneprpb16'));

  var counter = 0;

  /// Materializes a throwaway package tree; [files] maps fixture-relative
  /// paths to contents. Returns the fixture root.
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

  /// A minimal `pubspec.yaml` for a fixture package. [hosted] maps a package
  /// name to a version constraint, [paths] to a relative directory — the two
  /// forms are kept apart because a path dependency is the only kind the
  /// transitive licence walk can follow.
  String pubspec(
    String name, {
    Map<String, String> hosted = const {},
    Map<String, String> paths = const {},
  }) {
    final buffer = StringBuffer('name: $name\nenvironment:\n  sdk: ^3.10.8\n');
    if (hosted.isNotEmpty || paths.isNotEmpty) {
      buffer.writeln('dependencies:');
      hosted.forEach((n, constraint) => buffer.writeln('  $n: $constraint'));
      paths.forEach((n, path) => buffer.writeln('  $n:\n    path: $path'));
    }
    return buffer.toString();
  }

  /// The name of one member of the S8 write hand, assembled rather than
  /// written out.
  ///
  /// Not a flourish: [auditWritePath] scans `tom_webwork_core/test` too, and
  /// this file is in it. A fixture that spelled `s.applyContent = {}` as a
  /// literal would make the audit report *this* file as a write site — the
  /// checker would be correct and the test would be unwritable. Composing the
  /// name keeps the fixture readable without putting the pattern in the source.
  String apply(String field) => 'apply$field';

  /// A synthetic `mutation.dart` declaring the one legitimate receiver, so a
  /// fixture testing the S8-R *ban* does not also trip its vacuity guard.
  const recorderDeclarer =
      'abstract interface class WebworkMutationRecorder {'
      ' void record(WebworkMutation mutation); }';

  /// A synthetic `mutation.dart` declaring the sealed inverse family, and a
  /// synthetic `document.dart` that mints one — the two files S8's inverse ban
  /// exempts, so a fixture testing that ban does not also trip its vacuity
  /// guard.
  const mutationDeclarer =
      'sealed class WebworkMutation {}\nfinal class WebworkSectionEdit '
      'extends WebworkMutation { WebworkSectionEdit.capture(s, {label}); }';
  const mutationApi =
      'Object? updateContent(s, c) => '
      'WebworkSectionEdit.capture(s, label: null);';

  /// A synthetic `section.dart` declaring the whole hand, so a fixture that is
  /// testing the *ban* does not also trip the anti-vacuity guard.
  final declarer = [
    for (final setter in sectionApplySetters)
      setter == apply('Owner')
          ? 'void $setter(Object? d) {}'
          : 'set $setter(Object? v) {}',
  ].join('\n');

  /// A synthetic `script_permissions.dart` that satisfies the framing seam's
  /// *producer* half, so a fixture testing the word ban does not also trip the
  /// second anti-vacuity guard. Same role as [declarer], one seam over.
  const summaryDeclarer =
      "String? webworkDocumentNarrowingSummary("
      "Object profile, List<String> withheld) =>\n"
      "    withheld.isEmpty ? null : 'withholds \${withheld.join(', ')}';\n";

  /// A synthetic D35 §5.4 statement holder saying every phrase the framing
  /// seam requires of it, so a fixture testing the word ban does not also
  /// trip the holder half. Same role as [summaryDeclarer].
  final riskDeclarer = {
    residualRiskHolder:
        "const statement = '${residualRiskPhrases.join(' ')}';\n",
  };

  /// Synthetic core declarations of the three concrete annotation stores, so
  /// a fixture testing the D11-5 *ban* does not also trip its vacuity guard.
  /// [base] is a parameter because renaming it is exactly what the guard is
  /// there to notice.
  Map<String, String> storeDeclarers({
    String base = 'WebworkAnnotationStoreBase',
    String codecBase = 'WebworkCollaborationContainerCodec',
  }) => {
    'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
    'tom_webwork_core/lib/src/collaboration/sidecar_store.dart':
        'final class WebworkSidecarAnnotationStore extends $base {}\n',
    'tom_webwork_core/lib/src/kdbx/kdbx_collaboration_store.dart':
        'final class WebworkKdbxAnnotationStore extends $base {}\n',
    'tom_webwork_core/lib/src/github/github_issue_store.dart':
        'final class WebworkGitHubIssueAnnotationStore extends $base {}\n',
    // The codecs are the same rule one level down: they decide which *file*
    // a folder's annotations converge through (D11 §2).
    'tom_webwork_core/lib/src/collaboration/container_codec.dart':
        'final class WebworkYamlCollaborationContainerCodec implements '
        '$codecBase {}\n',
    'tom_webwork_core/lib/src/kdbx/kdbx_container_codec.dart':
        'final class WebworkKdbxCollaborationContainerCodec implements '
        '$codecBase {}\n',
  };

  /// The five core entry points, each importing nothing. The baseline every
  /// entry-point fixture starts from, so a test only has to state its own
  /// deviation.
  Map<String, String> coreEntryPoints() => {
    'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
    'tom_webwork_core/lib/tom_webwork_core.dart': 'library;\n',
    'tom_webwork_core/lib/tom_webwork_kdbx.dart':
        "library;\nimport 'package:tom_kdbx_store/tom_kdbx_store.dart';\n",
    'tom_webwork_core/lib/tom_webwork_github.dart':
        "library;\nimport 'package:tom_github_api/tom_github_api.dart';\n",
    'tom_webwork_core/lib/tom_webwork_io.dart': "library;\nimport 'dart:io';\n",
  };

  group('woneprpb16 package boundaries — the real tree', () {
    test('WONEB4-SKIP: a probe (buildkit_skip.yaml) is no package the audits '
        'walk', () {
      final probe = p.join(webworkRoot, 'tom_webwork_md_probe');
      expect(
        isSkipped(probe),
        isTrue,
        reason: 'the MD Browser probe carries the skip marker',
      );
      expect(
        auditedPackagesIn(webworkRoot).map((x) => x.name),
        isNot(contains('tom_webwork_md_probe')),
      );
      expect(
        auditedPackagesIn(webworkRoot).map((x) => x.name),
        contains('tom_webwork_core'),
      );
    });

    test('D33WEBVIEW2-1: the browser root reaches no Workspace browser, '
        'Markdown editor, Mermaid view or webview', () {
      expect(
        auditBrowserRootReach(webworkRoot),
        isEmpty,
        reason:
            'the browser root has no Workspace browser and shows no '
            'diagram; a dependency on any of them ships its assets and web '
            'plugins anyway. A desktop-only binding belongs to the desktop '
            'roots, handed to tom_webwork_desktop through '
            'WebworkDeviceWorkspace.',
      );
    });

    test('D33WEBVIEW2-2: the rule follows the graph through the desktop '
        'package, and a missing root is a finding', () {
      final root = fixture({
        'tom_webwork_web/pubspec.yaml': pubspec(
          'tom_webwork_web',
          paths: {'tom_webwork_desktop': '../tom_webwork_desktop'},
        ),
        'tom_webwork_desktop/pubspec.yaml': pubspec(
          'tom_webwork_desktop',
          paths: {'tom_webwork_workspace': '../tom_webwork_workspace'},
        ),
        'tom_webwork_workspace/pubspec.yaml': pubspec('tom_webwork_workspace'),
      });
      final violations = auditBrowserRootReach(root);
      expect(violations.map((v) => v.seam), everyElement('BROWSER-REACH'));
      expect(
        violations.single.message,
        allOf(
          contains('reaches tom_webwork_workspace'),
          contains('tom_webwork_web -> tom_webwork_desktop'),
        ),
      );

      final webview = fixture({
        'tom_webwork_web/pubspec.yaml': pubspec(
          'tom_webwork_web',
          paths: {'some_view': '../some_view'},
        ),
        'some_view/pubspec.yaml': pubspec(
          'some_view',
          hosted: {'flutter_inappwebview': '^6.0.0'},
        ),
      });
      expect(
        auditBrowserRootReach(webview).single.message,
        contains('reaches flutter_inappwebview'),
      );

      final empty = fixture({'.keep': ''});
      expect(
        auditBrowserRootReach(empty).single.message,
        contains('was not found'),
      );
    });

    test('WONEPRPB16-1: no content-type package depends on another (arc §5) '
        '[0803]', () {
      expect(
        auditContentTypeIndependence(webworkRoot),
        isEmpty,
        reason:
            'content types depend on tom_webwork_core, never on each '
            'other. A renderer that dispatches over every section type '
            'belongs to none of them — put it in tom_webwork_ui.',
      );
    });

    test('WONEPRPB16-2: no package but tom_webwork_scripts reaches an '
        'interpreter (arc §5 rule 4) [0803]', () {
      expect(
        auditInterpreterConfinement(webworkRoot),
        isEmpty,
        reason:
            'an interpreter is an implementation, never a contract. '
            'Core declares ScriptHost / FormulaEvaluationBackend as ports.',
      );
    });

    test('WONEPRPB16-3: no tom_forge_* package reaches tom_webwork_* (D12 §8) '
        '[0803]', () {
      expect(
        auditDependencyDirection(workspaceRoot),
        isEmpty,
        reason:
            'Forge is the platform and Webwork an application composed '
            'into it; the arrow runs Webwork -> Forge only (D12 §8).',
      );
    });

    test('WONECMPC28-S2: no section frame or body reaches the app state', () {
      final found = auditSectionHost(webworkRoot);
      expect(found, isEmpty, reason: found.map((v) => v.message).join('\n'));
    });

    test(
      'WONEPRPB16-3a: no package hands a mutation out (S8-R, D2 §7) [0918]',
      () {
        expect(
          auditReversalPath(webworkRoot),
          isEmpty,
          reason:
              'the inverse of a §2.3 write reaches the document\'s '
              'recorder on its own. A gesture spanning two writes needs a '
              'group on the document, not a collector in the caller.',
        );
      },
    );

    test('WONEPRPB16-3c: no package outside a composition root builds an '
        'annotation store (D11 §5) [0918]', () {
      expect(
        auditAnnotationBackendChoice(webworkRoot),
        isEmpty,
        reason:
            'the controller takes a factory so that selection happens '
            'once and a backend that cannot be built is reported. A shell '
            'that constructed the sidecar itself would be the silent '
            'fallback §5 forbids.',
      );
    });

    test('WONEPRPB16-3b: no scripting surface describes a preference as '
        'containment (D32 §4.3.2) [0905]', () {
      expect(
        auditFramingVocabulary(webworkRoot),
        isEmpty,
        reason:
            'D-D32-5: a resolved permission set is not a sandbox. Say '
            'which paths were not registered, never that the script was '
            'prevented from anything.',
      );
    });
  });

  group('woneprpb16 package boundaries — the checker notices', () {
    test('WONEPRPB16-4: a banned import in the default core barrel is caught '
        '(S26) [0803]', () {
      // The exact regression woneprp5 found: one export line, and every
      // consumer of the default barrel links an HTTP stack.
      final root = fixture({
        ...coreEntryPoints(),
        'tom_webwork_core/lib/tom_webwork_core.dart':
            "library;\nexport 'src/store.dart';\n",
        'tom_webwork_core/lib/src/store.dart':
            "import 'package:tom_github_api/tom_github_api.dart';\n",
      });

      final violations = auditEntryPoints(root);
      expect(
        violations.map((v) => v.message).join('\n'),
        contains('tom_github_api'),
      );
      // Reached two libraries deep, through a relative directive — the
      // failure mode nobody sees when reading the entry point.
      expect(violations.single.seam, 'S26');
    });

    test('WONEPRPD74-S1: the default barrel reaching an HTTP stack is caught, '
        'and a pure-Dart dependency beside it is not (S26) [1001]', () {
      // `crypto` stands for a pure-Dart package, which links on the web. Its
      // presence beside the banned import is what shows the rule is about
      // what a package *does*, not about its name.
      final root = fixture({
        ...coreEntryPoints(),
        'tom_webwork_core/lib/tom_webwork_core.dart':
            "library;\nexport 'src/testing/fake.dart';\n",
        'tom_webwork_core/lib/src/testing/fake.dart':
            "import 'package:crypto/crypto.dart';\n"
            "import 'package:http/http.dart';\n",
      });

      final messages = auditEntryPoints(root).map((v) => v.message).join('\n');
      expect(messages, contains('http'));
      expect(messages, isNot(contains('crypto')));
    });

    test('WONEPRPD77-1: the real tree shares its test support through its '
        'homes [0930]', () {
      expect(auditTestSupportSharing(webworkRoot, workspaceRoot), isEmpty);
    });

    test("WONEPRPD77-2: a test reaching into another package's test tree, a "
        'shipped dependency on the testkit, and a lib importing it each '
        'fire [0930]', () {
      String withDeps(String name, String block) =>
          'name: $name\n$block:\n  tom_webwork_testkit:\n'
          '    path: ../tom_webwork_testkit\n';
      final offending = fixture({
        'tom_webwork_testkit/pubspec.yaml': pubspec('tom_webwork_testkit'),
        'tom_ai/basics/tom_test_support/pubspec.yaml': pubspec(
          'tom_test_support',
        ),
        'tom_webwork_testkit/lib/fake.dart': 'class Fake {}\n',
        'tom_webwork_core/pubspec.yaml': withDeps(
          'tom_webwork_core',
          'dev_dependencies',
        ),
        'tom_webwork_core/test/support/helper.dart': 'class Helper {}\n',
        // Its own test tree, and the testkit by package: both the design.
        'tom_webwork_core/test/own_test.dart':
            "import 'support/helper.dart';\n"
            "import 'package:tom_webwork_testkit/fake.dart';\n"
            "import '../tool/package_seams.dart';\n",
        'tom_webwork_ui/pubspec.yaml': withDeps(
          'tom_webwork_ui',
          'dependencies',
        ),
        'tom_webwork_ui/test/support/reexport.dart':
            "export '../../../tom_webwork_core/test/support/helper.dart';\n",
        // A comment may say where a helper used to be.
        'tom_webwork_ui/test/explained_test.dart':
            "// was: import '../../tom_webwork_core/test/support/helper.dart';\n"
            'void main() {}\n',
        'tom_webwork_app/pubspec.yaml': withDeps(
          'tom_webwork_app',
          'dev_dependencies',
        ),
        'tom_webwork_app/lib/main.dart':
            "import 'package:tom_webwork_testkit/fake.dart';\n",
      });

      final violations = auditTestSupportSharing(offending, offending);
      final messages = violations.map((v) => v.message).join('\n');
      expect(violations.every((v) => v.seam == 'TEST-SHARE'), isTrue);
      expect(violations, hasLength(3), reason: messages);
      expect(messages, contains('tom_webwork_ui/test/support/reexport.dart'));
      expect(messages, contains('tom_webwork_ui lists'));
      expect(messages, contains('tom_webwork_app/lib/main.dart'));
      expect(messages, isNot(contains('own_test.dart')));
      expect(messages, isNot(contains('explained_test.dart')));
    });

    test('WONECMPS2-1: a lib importing the in-memory GitHub fires; a test '
        'importing it does not [1020]', () {
      final tree = fixture({
        'tom_webwork_testkit/pubspec.yaml': pubspec('tom_webwork_testkit'),
        'tom_ai/basics/tom_test_support/pubspec.yaml': pubspec(
          'tom_test_support',
        ),
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/test/store_test.dart':
            "import 'package:tom_github_api/testing.dart';\n",
        'tom_webwork_core/lib/src/store.dart':
            "import 'package:tom_github_api/testing.dart';\n",
        // A comment may name it.
        'tom_webwork_core/lib/src/note.dart':
            "// tested with package:tom_github_api/testing.dart\n",
      });
      final violations = auditTestSupportSharing(tree, tree);
      expect(
        violations,
        hasLength(1),
        reason: violations.map((v) => v.message).join('\n'),
      );
      expect(
        violations.single.message,
        contains('tom_webwork_core/lib/src/store.dart'),
      );
      expect(violations.single.message, contains('test double'));
    });

    test('WONECMPS25-1: tom_test_support and any testing.dart are test '
        'support too — shipped, or imported by a lib, each fires; a test '
        'importing them does not [1021]', () {
      final tree = fixture({
        'tom_webwork_testkit/pubspec.yaml': pubspec('tom_webwork_testkit'),
        'tom_ai/basics/tom_test_support/pubspec.yaml': pubspec(
          'tom_test_support',
        ),
        'tom_webwork_ui/pubspec.yaml':
            'name: tom_webwork_ui\n'
            'dependencies:\n  tom_test_support:\n'
            '    path: ../tom_ai/basics/tom_test_support\n',
        'tom_webwork_ui/test/a_test.dart':
            "import 'package:tom_test_support/roots.dart';\n"
            "import 'package:tom_core_storage/testing.dart';\n",
        'tom_webwork_ui/lib/src/a.dart':
            "import 'package:tom_test_support/roots.dart';\n",
        'tom_webwork_ui/lib/src/b.dart':
            "import 'package:tom_core_storage/testing.dart';\n",
      });
      final violations = auditTestSupportSharing(tree, tree);
      final messages = violations.map((v) => v.message).join('\n');
      expect(violations, hasLength(3), reason: messages);
      expect(messages, contains('tom_webwork_ui lists tom_test_support'));
      expect(messages, contains('lib/src/a.dart imports tom_test_support'));
      expect(
        messages,
        contains('lib/src/b.dart imports package:tom_core_storage/testing'),
      );
      expect(messages, isNot(contains('a_test.dart')));
    });

    test('WONEPRPD77-3: with no testkit, no tom_test_support, or no tests, '
        'the check fails [0930]', () {
      final noKit = fixture({
        'tom_ai/basics/tom_test_support/pubspec.yaml': pubspec(
          'tom_test_support',
        ),
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/test/own_test.dart': 'void main() {}\n',
      });
      expect(
        auditTestSupportSharing(noKit, noKit).single.message,
        allOf(contains('tom_webwork_testkit'), contains('is not there')),
      );
      final noSupport = fixture({
        'tom_webwork_testkit/pubspec.yaml': pubspec('tom_webwork_testkit'),
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/test/own_test.dart': 'void main() {}\n',
      });
      expect(
        auditTestSupportSharing(noSupport, noSupport).single.message,
        allOf(contains('tom_test_support'), contains('is not there')),
      );
      final empty = fixture({'.keep': ''});
      expect(
        auditTestSupportSharing(empty, empty).single.message,
        contains('proved nothing'),
      );
    });

    test('WONEPRPD80-1: no State in the real tree reads its context across '
        'an await, through a getter or directly [0930]', () {
      expect(auditContextAcrossAwait(webworkRoot), isEmpty);
    });

    test('WONEPRPD80-2: a read through a getter, a setState, and a member two '
        'calls away each fire after an await; a mounted check and a context '
        'handed to the awaited call do not [0930]', () {
      const widget =
          "import 'package:flutter/material.dart';\n"
          'class W extends StatefulWidget {\n'
          '  const W({super.key});\n'
          '  @override\n'
          '  State<W> createState() => _S();\n'
          '}\n';
      final offending = fixture({
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'tom_webwork_ui/lib/src/getter.dart':
            '$widget'
            'class _S extends State<W> {\n'
            '  ThemeData get _theme => Theme.of(context);\n'
            '  Future<void> go() async {\n'
            '    await Future<void>.delayed(Duration.zero);\n'
            '    _theme.hashCode;\n'
            '  }\n'
            '  @override\n'
            '  Widget build(BuildContext context) => const SizedBox();\n'
            '}\n',
        'tom_webwork_ui/lib/src/set_state.dart':
            '$widget'
            'class _S extends State<W> {\n'
            '  var _n = 0;\n'
            '  Future<void> go() async {\n'
            '    final ok = await showDialog<bool>(\n'
            '      context: context,\n'
            '      builder: (context) => const SizedBox(),\n'
            '    );\n'
            '    if (ok != true) return;\n'
            '    setState(() => _n++);\n'
            '  }\n'
            '  @override\n'
            '  Widget build(BuildContext context) => Text(\'\$_n\');\n'
            '}\n',
        'tom_webwork_ui/lib/src/two_away.dart':
            '$widget'
            'class _S extends State<W> {\n'
            '  ThemeData get _theme => Theme.of(context);\n'
            '  Color _color() => _theme.primaryColor;\n'
            '  Future<void> go() async {\n'
            '    await Future<void>.delayed(Duration.zero);\n'
            '    _color();\n'
            '  }\n'
            '  @override\n'
            '  Widget build(BuildContext context) => const SizedBox();\n'
            '}\n',
        // The design: resolved before, or guarded.
        'tom_webwork_ui/lib/src/guarded.dart':
            '$widget'
            'class _S extends State<W> {\n'
            '  ThemeData get _theme => Theme.of(context);\n'
            '  Future<void> go() async {\n'
            '    final before = _theme;\n'
            '    await Future<void>.delayed(Duration.zero);\n'
            '    before.hashCode;\n'
            '    if (!mounted) return;\n'
            '    _theme.hashCode;\n'
            '    setState(() {});\n'
            '  }\n'
            '  @override\n'
            '  Widget build(BuildContext context) => const SizedBox();\n'
            '}\n',
        // Not a State: the lint sees this one.
        'tom_webwork_ui/lib/src/flow.dart':
            "import 'package:flutter/material.dart';\n"
            'Future<void> run(BuildContext context) async {\n'
            '  await Future<void>.delayed(Duration.zero);\n'
            '  Theme.of(context);\n'
            '}\n',
      });

      final violations = auditContextAcrossAwait(offending);
      final messages = violations.map((v) => v.message).join('\n');
      expect(violations.every((v) => v.seam == 'CONTEXT-GAP'), isTrue);
      expect(violations, hasLength(3), reason: messages);
      expect(messages, contains('getter.dart:11'));
      expect(messages, contains('set_state.dart:15'));
      expect(messages, contains('two_away.dart:12'));
      expect(messages, isNot(contains('guarded.dart')));
      expect(messages, isNot(contains('flow.dart')));
    });

    test('WONEPRPD80-3: a tree with no State that awaits, and one where no '
        'getter reads a context, each fail [0930]', () {
      final none = fixture({
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'tom_webwork_ui/lib/src/plain.dart': 'void f() {}\n',
      });
      expect(
        auditContextAcrossAwait(none).single.message,
        contains('proved nothing'),
      );

      final noGetter = fixture({
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'tom_webwork_ui/lib/src/direct.dart':
            'class _S extends State<W> {\n'
            '  Future<void> go() async {\n'
            '    await Future<void>.delayed(Duration.zero);\n'
            '  }\n'
            '}\n',
      });
      expect(
        auditContextAcrossAwait(noGetter).single.message,
        contains('reader detection has broken'),
      );
    });

    test('WONEPRPB16-5: a renamed or deleted entry point is a violation, not a '
        'silent pass (S26) [0803]', () {
      final files = coreEntryPoints()
        ..remove('tom_webwork_core/lib/tom_webwork_github.dart');

      expect(
        auditEntryPoints(fixture(files)).map((v) => v.message).join('\n'),
        contains('does not exist'),
        reason:
            'a rule with nothing to walk must fail; otherwise deleting '
            'the file being guarded is the easiest way to pass',
      );
    });

    test('WONEPRPB16-6: an entry point that stops reaching what it isolates is '
        'caught (S26) [0803]', () {
      // The mirror rule. Without it, deleting the GitHub backend outright
      // satisfies every ban perfectly and the seam evaporates.
      final root = fixture({
        ...coreEntryPoints(),
        'tom_webwork_core/lib/tom_webwork_github.dart': 'library;\n',
      });

      expect(
        auditEntryPoints(root).map((v) => v.message).join('\n'),
        allOf(contains('no longer reaches'), contains('tom_github_api')),
      );
    });

    test('WONEPRPB16-7: a content-type cross-dependency is caught whether '
        'declared or merely imported (arc §5) [0803]', () {
      // Declared but unused: still a licence and link fact.
      final declared = fixture({
        'tom_webwork_calendars/pubspec.yaml': pubspec(
          'tom_webwork_calendars',
          paths: {'tom_webwork_documents': '../tom_webwork_documents'},
        ),
      });
      expect(
        auditContentTypeIndependence(declared).map((v) => v.message).join(),
        contains('declares a dependency on tom_webwork_documents'),
      );

      // Imported but undeclared: the same edge, arriving through a
      // dependency_overrides or a monorepo resolution. The rule is about the
      // import graph, so it has to be checked there too.
      final imported = fixture({
        'tom_webwork_todos/pubspec.yaml': pubspec('tom_webwork_todos'),
        'tom_webwork_todos/lib/src/board_view.dart':
            "import 'package:tom_webwork_documents/tom_webwork_documents.dart';\n",
      });
      expect(
        auditContentTypeIndependence(imported).map((v) => v.message).join(),
        allOf(
          contains('imports package:tom_webwork_documents'),
          contains('board_view.dart'),
        ),
      );
    });

    test(
      'WONEPRPB16-8: an interpreter dependency is caught outside '
      'tom_webwork_scripts and permitted inside it (arc §5 rule 4) [0803]',
      () {
        final offending = fixture({
          'tom_webwork_core/pubspec.yaml': pubspec(
            'tom_webwork_core',
            hosted: {'tom_d4rt': '^1.0.0'},
          ),
          'tom_webwork_core/lib/src/script_host.dart':
              "import 'package:tom_d4rt/tom_d4rt.dart';\n",
        });
        final violations = auditInterpreterConfinement(offending);
        // Both forms fire: the declaration and the import. They are different
        // facts — a package can declare without importing while a feature is
        // half-built, and can import without declaring under an override.
        expect(violations, hasLength(2));
        expect(
          violations.map((v) => v.message).join('\n'),
          allOf(contains('declares tom_d4rt'), contains('script_host.dart')),
        );

        final permitted = fixture({
          'tom_webwork_scripts/pubspec.yaml': pubspec(
            'tom_webwork_scripts',
            hosted: {'tom_d4rt': '^1.0.0'},
          ),
        });
        expect(
          auditInterpreterConfinement(permitted),
          isEmpty,
          reason:
              'exactly one package may host the interpreter, and this is '
              'the one — the rule confines it, it does not forbid it',
        );
      },
    );

    test(
      'WONEPRPB16-9: all three D12 §8 direction checks fire (CI-1, CI-2, CI-3) '
      '[0803]',
      () {
        final root = fixture({
          'tom_forge/tom_forge_ui/pubspec.yaml': pubspec(
            'tom_forge_ui',
            paths: {
              'tom_webwork_ui': '../../app_webwork/tom_webwork_ui',
              'some_shared': '../../shared/some_shared',
            },
          ),
          'tom_forge/tom_forge_ui/lib/src/webwork_editor.dart':
              'class ForgeWebworkEditor {}\n',
          // The transitive hop: nothing in tom_forge_ui names kdbx, but a path
          // dependency does, and copyleft travels the whole chain. Outside the Forge
          // repository, so it is a hop and not a Forge root of its own.
          'shared/some_shared/pubspec.yaml': pubspec(
            'some_shared',
            hosted: {'kdbx': '^2.0.0'},
          ),
          // The adapter where it belongs, so CI-2 reports only the misplaced
          // copy.
          'app_webwork/tom_webwork_forge/pubspec.yaml': pubspec(
            'tom_webwork_forge',
          ),
          'app_webwork/tom_webwork_forge/lib/adapter.dart':
              'class ForgeWebworkEditor {}\nclass WebworkForgeModule {}\n',
        });

        final byCheck = <String, List<SeamViolation>>{};
        for (final violation in auditDependencyDirection(root)) {
          byCheck.putIfAbsent(violation.seam, () => []).add(violation);
        }

        expect(byCheck.keys, containsAll(['D12-CI-1', 'D12-CI-2', 'D12-CI-3']));
        expect(
          byCheck['D12-CI-1']!.map((v) => v.message).join(),
          contains('tom_webwork_ui'),
        );
        expect(
          byCheck['D12-CI-2']!.single.message,
          contains('declares ForgeWebworkEditor'),
        );
        expect(
          byCheck['D12-CI-3']!.single.message,
          allOf(contains('kdbx'), contains('some_shared')),
        );
      },
    );

    test('WONEPRPB16-10: an empty tree fails both anti-vacuity guards rather '
        'than passing [0803]', () {
      // The failure this whole file exists to prevent: a guard that reports
      // "ok" because it found nothing to check. A wrong checkout path, a
      // renamed directory, or a CI job running from the wrong cwd all look
      // exactly like a clean tree unless the audit says otherwise.
      final empty = fixture({'.keep': ''});

      expect(
        auditContentTypeIndependence(empty).map((v) => v.message).join(),
        contains('no content-type package was found'),
      );
      expect(auditDependencyDirection(empty).single.seam, 'D12-CI-1');
      expect(
        auditDependencyDirection(empty).single.message,
        contains('unverified boundary is a failure, not a skip'),
      );

      // The interpreter seam has no such guard, deliberately: an empty tree
      // genuinely satisfies "at most one package depends on tom_d4rt", and the
      // one thing whose disappearance would matter — tom_webwork_core, whose
      // lib/ is walked for the stricter source-level form — is already
      // required to exist by the S26 entry-point rules above.
      expect(auditInterpreterConfinement(empty), isEmpty);
    });

    test('WONEPRPD69-1: the real tree asks one question where content is '
        'projected [0930]', () {
      expect(
        auditPasswordExclusion(webworkRoot),
        isEmpty,
        reason:
            'a tree that projects asks webworkWithholdsPasswordContent '
            'and does not compare a type against password',
      );
    });

    test('WONEPRPD69-2: a comparison in a projecting tree fires; a table key, '
        'a switch arm and a user interface do not [0930]', () {
      const home = 'bool webworkWithholdsPasswordContent(s) => true;\n';
      final offending = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        passwordExclusionHome: home,
        // The two spellings of the comparison, and the string form.
        'tom_webwork_core/lib/src/serialize/by_enum.dart':
            'bool a(s) => s.type == WebworkSectionType.password;\n',
        'tom_webwork_core/lib/src/agents/by_enum_reversed.dart':
            'bool b(s) => WebworkSectionType.password != s.type;\n',
        'tom_webwork_core/lib/src/search/by_name.dart':
            "bool c(s) => s.type.name == 'password';\n",
        'tom_webwork_scripts/pubspec.yaml': pubspec('tom_webwork_scripts'),
        'tom_webwork_scripts/lib/src/host.dart':
            'bool d(s) =>\n    s.type ==\n        WebworkSectionType.password;\n',
        // Asking the predicate is the design.
        'tom_webwork_core/lib/src/yaml/codec.dart':
            'bool e(s) => webworkWithholdsPasswordContent(s);\n',
        // A total table and an exhaustive switch state the type's projection.
        'tom_webwork_core/lib/src/search/table.dart':
            'final t = {WebworkSectionType.password: none};\n',
        'tom_webwork_core/lib/src/yaml/arms.dart':
            'Object f(s) => switch (s.type) {\n'
            '  WebworkSectionType.password => const {},\n};\n',
        // A comment may explain the rule.
        'tom_webwork_core/lib/src/ai/explained.dart':
            '// never write type == WebworkSectionType.password here\n'
            'void g() {}\n',
        // Outside the projecting trees the question is a different one.
        'tom_webwork_core/lib/src/kdbx/store.dart':
            'bool h(s) => s.type == WebworkSectionType.password;\n',
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'tom_webwork_ui/lib/src/shell/icon.dart':
            'bool i(s) => s.type == WebworkSectionType.password;\n',
      });

      final violations = auditPasswordExclusion(offending);
      final messages = violations.map((v) => v.message).join('\n');
      expect(violations.every((v) => v.seam == 'S9'), isTrue);
      expect(violations, hasLength(4), reason: messages);
      for (final name in [
        'by_enum.dart',
        'by_enum_reversed.dart',
        'by_name.dart',
        'host.dart',
      ]) {
        expect(messages, contains(name));
      }
      for (final name in [
        'codec.dart',
        'table.dart',
        'arms.dart',
        'explained.dart',
        'store.dart',
        'icon.dart',
      ]) {
        expect(messages, isNot(contains(name)));
      }
    });

    test('WONEPRPD69-3: a renamed predicate, a tree in which nothing asks it, '
        'and an empty tree each fail [0930]', () {
      final renamed = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        passwordExclusionHome: 'bool webworkIsSecret(s) => true;\n',
        'tom_webwork_core/lib/src/yaml/codec.dart':
            'bool e(s) => webworkWithholdsPasswordContent(s);\n',
      });
      expect(
        auditPasswordExclusion(renamed).single.message,
        contains('renamed or moved'),
      );

      final unasked = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        passwordExclusionHome:
            'bool webworkWithholdsPasswordContent(s) => true;\n',
        'tom_webwork_core/lib/src/yaml/codec.dart': 'void e() {}\n',
      });
      expect(
        auditPasswordExclusion(unasked).single.message,
        contains('no file in a projecting tree asks'),
      );

      final empty = fixture({'.keep': ''});
      expect(
        auditPasswordExclusion(empty).map((v) => v.message).join('\n'),
        allOf(contains('proved nothing'), contains('renamed or moved')),
      );
    });

    test('WONEQR49-5a: ops/ is a projecting tree — a comparison there fires, '
        'and the real ops/ asks the predicate [1004]', () {
      expect(passwordProjectingTrees, contains('tom_webwork_core/lib/src/ops'));
      final offending = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        passwordExclusionHome:
            'bool webworkWithholdsPasswordContent(s) => true;\n',
        'tom_webwork_core/lib/src/ops/instantiate.dart':
            'bool a(t) => t.type == WebworkSectionType.password;\n',
        'tom_webwork_core/lib/src/ops/integrate.dart':
            'bool b(s) => webworkWithholdsPasswordContent(s);\n',
      });
      final violations = auditPasswordExclusion(offending);
      expect(violations.single.message, contains('ops/instantiate.dart'));

      final ops = Directory(
        p.join(webworkRoot, 'tom_webwork_core', 'lib', 'src', 'ops'),
      );
      final instantiate = File(
        p.join(ops.path, 'instantiate.dart'),
      ).readAsStringSync();
      expect(
        RegExp(r'webworkWithholdsPasswordContent\(').allMatches(instantiate),
        hasLength(2),
        reason: 'the template refusal and the deep-copy walk both ask',
      );
    });

    test('WONEPRPD70-1: the real tree writes no block and no inline attribute '
        'outside the two declared sets [0930]', () {
      expect(auditClosedBlockSet(webworkRoot), isEmpty);
    });

    test('WONEPRPD70-2: the sets are read from the source that declares them '
        '[0930]', () {
      final source = File(
        p.join(webworkRoot, closedSetsHome),
      ).readAsStringSync();
      expect(declaredWireNames(source, 'WebworkBlockType'), {
        'paragraph',
        'heading',
        'bulleted_list',
        'numbered_list',
        'todo_list',
        'quote',
        'divider',
        'code',
        'table',
        'webwork_embed',
        'webwork_page_break',
        'webwork_image',
        'web_embed',
      });
      expect(declaredWireNames(source, 'WebworkDeltaAttribute'), {
        'bold',
        'italic',
        'underline',
        'strikethrough',
        'code',
        'href',
        'font_color',
        'bg_color',
      });
    });

    test('WONEPRPD70-3: a literal block, a literal attribute and a block of '
        "one's own each fire; naming a member does not [0930]", () {
      const home =
          "const String webworkEmbedBlockType = 'webwork_embed';\n"
          "enum WebworkBlockType {\n  paragraph('paragraph'),\n"
          "  code('code'),\n  embed(webworkEmbedBlockType);\n"
          '  final String wire;\n  const WebworkBlockType(this.wire);\n}\n'
          "enum WebworkDeltaAttribute {\n  bold('bold'),\n  code('code');\n"
          '  final String wire;\n  const WebworkDeltaAttribute(this.wire);\n}\n';
      final offending = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        closedSetsHome: home,
        // Core is not exempt outside the home file.
        'tom_webwork_core/lib/src/ops/make.dart':
            "Map m() => {'type': 'paragraph'};\n",
        'tom_webwork_documents/pubspec.yaml': pubspec('tom_webwork_documents'),
        'tom_webwork_documents/lib/src/draw.dart':
            "void d(t) { switch (t) { case 'webwork_embed': } }\n",
        'tom_webwork_documents/lib/src/compare.dart':
            "bool c(b) => b['type'] == 'code';\n",
        'tom_webwork_documents/lib/src/mark.dart':
            "void k(e) => e.toggleAttribute('bold');\n",
        'tom_webwork_documents/lib/src/mark_code.dart':
            "bool k(attributes) => attributes['code'] == true;\n",
        'tom_webwork_documents/lib/src/own_block.dart':
            "const String calloutBlockType = 'callout';\n",
        'tom_webwork_documents/lib/src/own_keys.dart':
            "class CalloutBlockKeys { static const type = 'callout'; }\n",
        'tom_webwork_documents/lib/src/own_builder.dart':
            'class CalloutBuilder extends BlockComponentBuilder {}\n',
        // Naming a member is the design.
        'tom_webwork_documents/lib/src/embed.dart':
            'class EmbedBuilder extends BlockComponentBuilder {\n'
            '  bool v(n) => n.type == webworkEmbedBlockType;\n}\n',
        'tom_webwork_documents/lib/src/named.dart':
            "Map m() => {'type': WebworkBlockType.paragraph.wire};\n",
        // A word that is also a block's name, where no type goes.
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'tom_webwork_ui/lib/src/toolbar.dart':
            "final ids = ['paragraph', 'code'];\n",
        // A comment may explain the rule, and a test may build a body.
        'tom_webwork_ui/lib/src/explained.dart':
            "// never write 'type': 'paragraph' or 'bold' here\nvoid f() {}\n",
        'tom_webwork_documents/test/body_test.dart':
            "final b = {'type': 'paragraph', 'a': 'bold'};\n",
      });

      final violations = auditClosedBlockSet(offending);
      final messages = violations.map((v) => v.message).join('\n');
      expect(violations.every((v) => v.seam == 'S20'), isTrue);
      expect(violations, hasLength(8), reason: messages);
      for (final name in [
        'make.dart',
        'draw.dart',
        'compare.dart',
        'mark.dart',
        'mark_code.dart',
        'own_block.dart',
        'own_keys.dart',
        'own_builder.dart',
      ]) {
        expect(messages, contains('/$name'));
      }
      for (final name in [
        'embed.dart',
        'named.dart',
        'toolbar.dart',
        'explained.dart',
        'body_test.dart',
      ]) {
        expect(messages, isNot(contains('/$name')));
      }
    });

    test('WONEPRPD70-4: a script block or a script attribute in the set fires '
        '(S33), and a set that cannot be read fails [0930]', () {
      final withScript = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        closedSetsHome:
            "enum WebworkBlockType {\n  paragraph('paragraph'),\n"
            "  script('script');\n}\n"
            "enum WebworkDeltaAttribute {\n  bold('bold'),\n"
            "  run('script_run');\n}\n",
      });
      final found = auditClosedBlockSet(withScript);
      expect(found.map((v) => v.seam), everyElement('S33'));
      expect(found, hasLength(2));

      final renamed = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        closedSetsHome: "enum WebworkBlocks {\n  paragraph('paragraph');\n}\n",
      });
      expect(
        auditClosedBlockSet(renamed).single.message,
        contains('proved nothing'),
      );
      expect(
        auditClosedBlockSet(fixture({'.keep': ''})).single.message,
        contains('proved nothing'),
      );
    });

    test('WONEPRPB16-20a: the real tree has exactly one walk [0918]', () {
      expect(
        auditSingleWalk(webworkRoot),
        isEmpty,
        reason:
            'only tom_webwork_core/lib/src/serialize may name the §7 '
            'visitor; every backend is handed a finished stream',
      );
    });

    test('WONEPRPB16-11: the real tree has exactly one write path [0810]', () {
      // The half that can be written by inspection — and the half that is
      // worth almost nothing on its own, which is why -12 and -13 follow.
      expect(
        auditWritePath(webworkRoot),
        isEmpty,
        reason:
            'only lib/src/model/section.dart and document.dart may name '
            'the @internal apply-hand; every other write goes through the '
            'D2 §2.3 mutation API',
      );
    });

    test('WONEPRPB16-12: a write outside the mutation API fires, in lib and in '
        'test alike [0810]', () {
      // Both directories, because the two failure modes are different and only
      // one of them is a compile-time nuisance. A *downstream* lib write gets
      // an `@internal` info and builds fine; a write inside core's own test
      // directory gets nothing at all, since `@internal` is package-scoped —
      // and a test that sets a field directly is precisely a test that would
      // keep passing after the mutation API stopped emitting.
      final offending = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/model/section.dart': declarer,
        'tom_webwork_todos/pubspec.yaml': pubspec('tom_webwork_todos'),
        'tom_webwork_todos/lib/src/board_view.dart':
            'void f(s) { s.${apply('Content')} = {}; }\n',
        'tom_webwork_core/test/some_test.dart':
            'void main() { s.${apply('Modified')} = DateTime.now(); }\n',
        // A doc comment naming the setter is prose about the seam, not a
        // crossing of it — the mutation API's own documentation has to be able
        // to say what it wraps.
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'tom_webwork_ui/lib/src/shell.dart':
            '/// Never calls [WebworkSection.${apply('Content')}].\n'
            'class A {}\n',
      });

      final violations = auditWritePath(offending);
      final messages = violations.map((v) => v.message).join('\n');
      expect(violations.every((v) => v.seam == 'S8'), isTrue);
      expect(violations, hasLength(2));
      expect(messages, contains('board_view.dart'));
      expect(messages, contains('some_test.dart'));
      expect(messages, isNot(contains('shell.dart')));
    });

    test('WONEPRPB16-13: a renamed apply-hand fails rather than passing '
        'vacuously [0810]', () {
      // The failure this guard exists for: rename the setters and every ban is
      // satisfied by a tree in which nothing is guarded at all. Same shape as
      // the `required` half of the S26 entry-point rules and the licence
      // seam's empty-tree failure.
      final renamed = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        // One member renamed, the rest intact — the case a wholesale check
        // would miss, and the realistic one: a hand is renamed a member at a
        // time, not all at once.
        'tom_webwork_core/lib/src/model/section.dart': declarer.replaceAll(
          apply('Content'),
          'setContent',
        ),
      });
      final violations = auditWritePath(renamed);
      expect(violations, hasLength(1));
      expect(
        violations.single.message,
        allOf(contains(apply('Content')), contains('passes vacuously')),
      );
    });

    test('WONEPRPB16-13a: a declared mutation sink fires, in any package, and '
        'a mutation *applied* does not [0918]', () {
      // Two discriminations, and the seam is worth nothing without either.
      //
      //  * A **declaration** fires. That is what a second reversal path is:
      //    a shape a caller can bind to. Six editors carried one between
      //    woneprpb3 and woneprpc8, and the defect it hid was invisible — the
      //    board assembled a group nobody could see while its two writes
      //    reached the undo stack as two entries.
      //  * *Applying* an inverse does not fire. `mutation.undo(document)` is a
      //    §2.3 write like any other, and the undo stack is built out of them.
      final offending = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/model/mutation.dart': recorderDeclarer,
        // Inside core's own model directory — the mechanism is exempt.
        'tom_webwork_core/lib/src/model/undo.dart':
            'typedef Sink = void Function(WebworkMutation m);',
        'tom_webwork_todos/pubspec.yaml': pubspec('tom_webwork_todos'),
        'tom_webwork_todos/lib/src/board_view.dart':
            'class V { final void Function(WebworkMutation m)? onEdit; }',
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        // Applies rather than hands out: not a second path.
        'tom_webwork_ui/lib/src/shell/undo_button.dart':
            'void run(WebworkMutation m, WebworkDocument d) => m.undo(d);',
      });

      final violations = auditReversalPath(offending);
      final messages = violations.map((v) => v.message).join('\n');
      expect(violations.every((v) => v.seam == 'S8-R'), isTrue);
      expect(violations, hasLength(1));
      expect(messages, contains('board_view.dart'));
      expect(
        messages,
        isNot(contains('undo_button.dart')),
        reason: 'applying an inverse is a write, not a second handle on one',
      );
      expect(
        messages,
        isNot(contains('undo.dart')),
        reason: 'the mechanism has to be able to name its own shape',
      );
    });

    test('WONECMPC28-S1: a frame or body that reaches the app state fails; one '
        'reaching its host passes; a missing host fails rather than passing '
        'vacuously', () {
      const host = 'abstract interface class WebworkSectionEditorHost {}';
      final offending = fixture({
        'tom_webwork_ui/lib/src/content/section_editor_hosting.dart': host,
        'tom_webwork_ui/lib/src/shell/section_editor.dart':
            "import 'app_state.dart';\n"
            'void f(Object c) => WebworkSectionEditorHost.of(c);',
        'tom_webwork_ui/lib/src/content/body.dart':
            '// WebworkAppState is mentioned only here, in a comment.\n'
            'void g() {}',
        'tom_webwork_calendars/lib/src/view.dart':
            'void h(c) => WebworkAppState.of(c).clock;',
      });
      final violations = auditSectionHost(offending);
      final messages = violations.map((v) => v.message).join('\n');
      expect(violations, hasLength(2));
      expect(messages, contains('section_editor.dart:1'));
      expect(messages, contains('view.dart:1'));
      expect(
        messages,
        isNot(contains('body.dart')),
        reason: 'a comment is not a dependency',
      );

      final gutted = fixture({
        'tom_webwork_ui/lib/src/shell/section_editor.dart': 'void f() {}',
      });
      expect(auditSectionHost(gutted).single.message, contains('vacuously'));
    });

    test('WONECMPC27-S1: a surface that type-tests the concrete undo stack '
        'fails; one using the recorder passes', () {
      final offending = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/model/mutation.dart':
            'abstract interface class WebworkMutationRecorder {\n'
            '  void record(WebworkMutation m);\n}',
        'tom_webwork_todos/pubspec.yaml': pubspec('tom_webwork_todos'),
        'tom_webwork_todos/lib/src/board_view.dart':
            'void f(Object h) { if (h is WebworkUndoStack) h.clear(); }',
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'tom_webwork_ui/lib/src/card.dart':
            'void g(WebworkMutationRecorder? h) => h?.group("x", () async {});',
      });
      final violations = auditReversalPath(offending);
      expect(violations, hasLength(1));
      expect(
        violations.single.message,
        allOf(contains('board_view.dart:1'), contains('WebworkUndoStack')),
      );
    });

    test('WONEPRPB16-13b: a removed recorder fails rather than passing '
        'vacuously [0918]', () {
      // Same shape as -13: delete the one legitimate receiver and every ban is
      // satisfied by a tree in which nothing records at all.
      final gutted = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/model/mutation.dart':
            '// the recorder used to be declared here',
      });
      final violations = auditReversalPath(gutted);
      expect(violations, hasLength(1));
      expect(
        violations.single.message,
        allOf(contains('WebworkMutationRecorder'), contains('vacuously')),
      );
    });

    test('WONEPRPB16-13c: a library that mints an inverse fires; a test that '
        'does not [0918]', () {
      // S8's other half. The apply-hand ban keeps a section's *fields* behind
      // the §2.3 API; this keeps the §7 *inverse* behind it too, and the two
      // are one property seen from either end — a mutation constructed outside
      // the API is an undo entry for a write the API never performed.
      //
      // Not hypothetical, which is why the fixture's offender is the real one:
      // `WebworkTodoIndex` synthesised a capture for its no-op branch until
      // woneprpc19, purely to satisfy a non-null return type, and the object
      // it produced described a write nobody made.
      //
      // Three discriminations:
      //
      //  * a `lib/` construction fires, in core as much as anywhere — the
      //    exemption is two files, not a package;
      //  * a **test** construction does not. A test that builds a mutation is
      //    testing the mutation type, which is what woneprpb4 legitimately
      //    does; this is the one seam that is narrower in test than in lib,
      //    the opposite of the apply-hand ban above, and for the opposite
      //    reason — a hand-set field makes a test that survives the API going
      //    silent, whereas a hand-built inverse is just an object;
      //  * naming the type does not. A signature that *returns* a mutation, or
      //    a caller that applies one, is the mechanism working.
      final offending = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/model/mutation.dart': mutationDeclarer,
        'tom_webwork_core/lib/src/model/document.dart': mutationApi,
        // Core is not exempt outside those two files.
        'tom_webwork_core/lib/src/model/todo_index.dart':
            'Object f(s) => WebworkSectionEdit.capture(s, label: null);',
        'tom_webwork_todos/pubspec.yaml': pubspec('tom_webwork_todos'),
        'tom_webwork_todos/lib/src/board_view.dart':
            'Object g() => WebworkMutationGroup(const []);',
        // Legitimate: names the type, mints nothing.
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'tom_webwork_ui/lib/src/shell/undo_button.dart':
            'void run(WebworkSectionEdit m, d) => m.undo(d);',
        // A test may build one; that is the type\'s own test.
        'tom_webwork_core/test/mutation_test.dart':
            'void main() { WebworkSectionEdit.capture(s, label: null); }',
        // An example may not: it is teaching the reader the anti-pattern.
        'tom_webwork_todos/example/board_example.dart':
            'void main() { WebworkSectionEdit.capture(s, label: null); }',
        // Build machinery is out of scope, and this audit itself lives there.
        'tom_webwork_core/tool/gen.dart':
            'void main() { WebworkSectionEdit.capture(s, label: null); }',
      });

      final violations = auditWritePath(offending);
      final messages = violations
          .where((v) => v.message.contains('WebworkMutation'))
          .map((v) => v.message)
          .join('\n');
      expect(violations.every((v) => v.seam == 'S8'), isTrue);
      expect(messages, contains('todo_index.dart'));
      expect(messages, contains('board_view.dart'));
      expect(
        messages,
        isNot(contains('undo_button.dart')),
        reason: 'naming a mutation is not minting one',
      );
      expect(
        messages,
        isNot(contains('mutation_test.dart')),
        reason: "the type's own test may construct the type",
      );
      expect(
        messages,
        contains('board_example.dart'),
        reason: 'an example that mints one is teaching the anti-pattern',
      );
      expect(
        messages,
        isNot(contains('gen.dart')),
        reason: 'build machinery is out of scope — this audit lives there',
      );
    });

    test('WONEPRPB16-13d: a renamed inverse family fails rather than passing '
        'vacuously [0918]', () {
      // The guard is keyed on the mutation API still minting them, so the ban
      // is known to be over a tree where construction happens at all.
      //
      // It fires only on a **rename**, deliberately. A *moved* API needs no
      // guard: whichever file hosts it next is not on the two-file exemption
      // list, so it trips the ban itself on its first line — and requiring a
      // document.dart here would make every fixture above carry one it has no
      // use for.
      final renamed = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/model/mutation.dart': mutationDeclarer,
        'tom_webwork_core/lib/src/model/document.dart': mutationApi.replaceAll(
          'WebworkSectionEdit',
          'WebworkFieldDelta',
        ),
      });
      final violations = auditWritePath(
        renamed,
      ).where((v) => v.message.contains('WebworkMutation')).toList();
      expect(violations, hasLength(1));
      expect(violations.single.seam, 'S8');
      expect(
        violations.single.message,
        allOf(contains('document.dart'), contains('vacuously')),
      );
    });

    test('WONEPRPB16-21: a backend that holds the §7 walker is caught, in any '
        'package [0918]', () {
      // S10. D5 §7's closing sentence — "backends MUST NOT re-implement the
      // walk" — was enforced only inside the visitor's own file until
      // `woneprpc20`, which kept the visitor honest and said nothing about the
      // four backends `WebworkSerializeTarget` enumerates.
      //
      // Three discriminations:
      //
      //  * naming the walker outside its directory fires, and *naming* is the
      //    rule rather than *constructing*: a backend holding a visitor is one
      //    edit from a second walk with a second profile, which is exactly how
      //    print output comes to differ from copy-paste output;
      //  * an **emitter** does not fire. Consuming the published IR is the
      //    design, and the type projections in `lib/src/model/` run the
      //    plain-text emitter over their own blocks for §3.1 search
      //    extraction — a ban that caught them would be a ban on the
      //    architecture;
      //  * a **test** does not. The visitor's own suite names it on every
      //    line; `lib/` only, like the S8 inverse ban.
      final offending = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/serialize/serialize_visitor.dart':
            'class WebworkSerializeVisitor {}',
        'tom_webwork_core/lib/src/serialize/print_job.dart':
            'Object r() => WebworkSerializeVisitor().serialize();',
        // Core is not exempt outside that directory.
        'tom_webwork_core/lib/src/model/todo_list.dart':
            'Object p() => const WebworkPlainTextEmitter().emit(const []);',
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'tom_webwork_ui/lib/src/export/print_flow.dart':
            'Object f(d) => WebworkSerializeVisitor().serialize(d);',
        'tom_webwork_ui/lib/src/export/clipboard_flow.dart':
            'String c(s) => const WebworkHtmlEmitter().emit(s.blocks);',
        'tom_webwork_core/test/visitor_test.dart':
            'void main() { WebworkSerializeVisitor(); }',
      });

      final violations = auditSingleWalk(offending);
      final messages = violations.map((v) => v.message).join('\n');
      expect(violations.every((v) => v.seam == 'S10'), isTrue);
      expect(violations, hasLength(1));
      expect(messages, contains('print_flow.dart'));
      expect(
        messages,
        isNot(contains('clipboard_flow.dart')),
        reason: 'consuming the IR through an emitter is the design',
      );
      expect(
        messages,
        isNot(contains('todo_list.dart')),
        reason: 'a projection may emit its own blocks (§3.1 extraction)',
      );
      expect(
        messages,
        isNot(contains('visitor_test.dart')),
        reason: "the walk's own test names the walker",
      );
    });

    test('WONEPRPB16-22: a renamed visitor fails rather than passing vacuously '
        '[0918]', () {
      // Same shape as -13/-13b/-18: rename the guarded thing and every ban is
      // satisfied by a tree in which nothing is guarded at all.
      final renamed = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/serialize/serialize_visitor.dart':
            'class WebworkStreamWalker {}',
      });
      final violations = auditSingleWalk(renamed);
      expect(violations, hasLength(1));
      expect(violations.single.seam, 'S10');
      expect(
        violations.single.message,
        allOf(contains('WebworkSerializeVisitor'), contains('vacuously')),
      );
    });

    test(
      'WONEPRPB16-14: containment wording fires in code, in any package, and '
      'only inside the scripting scope [0905]',
      () {
        // Three discriminations in one tree, because the seam is worth nothing
        // if any of them is wrong:
        //
        //  * a banned word in a *string* fires — that is the sentence a user
        //    reads, and the whole subject of D-D32-5;
        //  * the same word in a doc comment does not — the design notes that
        //    justify the rule have to be able to quote the thing they forbid,
        //    which is why the audit strips comments rather than grepping;
        //  * a `tom_webwork_ui` file fires too. woneprpb30 put the narrowing
        //    sentence on a Flutter panel, and the shell is where the temptation
        //    to write "restricted" actually lives; the old W9-19 list covered
        //    three files in core and would have missed it entirely.
        final offending = fixture({
          'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
          'tom_webwork_core/lib/src/scripting/script_permissions.dart':
              summaryDeclarer,
          ...riskDeclarer,
          'tom_webwork_core/lib/src/scripting/script_host.dart':
              '/// Never a sandbox: the host registers bridges, it does not\n'
              '/// confine anything.\n'
              "const note = 'This run was restricted by the document.';\n",
          'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
          'tom_webwork_ui/lib/src/scripting/result_panel.dart':
              "const headline = 'The document sandboxed this script.';\n",
          // Outside the scope by path, and deliberately so: "restricted" is an
          // honest word for a password field, and a product-wide ban would make
          // an unrelated feature's correct sentence a seam failure.
          'tom_webwork_ui/lib/src/collaboration/annotations.dart':
              "const hint = 'Password fields are restricted.';\n",
        });

        final violations = auditFramingVocabulary(offending);
        final messages = violations.map((v) => v.message).join('\n');
        expect(violations.every((v) => v.seam == 'D32-4.3.2'), isTrue);
        expect(violations, hasLength(2));
        expect(messages, contains('script_host.dart'));
        expect(messages, contains('result_panel.dart'));
        expect(messages, isNot(contains('annotations.dart')));
        // The message has to name the word, not just the file — "this line is
        // wrong" is not actionable when the line is a paragraph.
        expect(messages, allOf(contains('"restrict"'), contains('"sandbox"')));
      },
    );

    test('WONEPRPB16-15: a scope that found nothing fails rather than reporting '
        'a clean tree [0905]', () {
      // Same failure mode as WONEPRPB16-10, one seam over: a renamed folder or
      // a wrong cwd makes a word ban pass perfectly, because there is nothing
      // left to read.
      final thin = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/scripting/script_permissions.dart':
            summaryDeclarer,
        ...riskDeclarer,
      });

      final violations = auditFramingVocabulary(thin);
      expect(violations, hasLength(1));
      expect(
        violations.single.message,
        allOf(
          contains('resolved to 1 file(s)'),
          contains('cannot pass on a scope it did not find'),
        ),
      );
    });

    test('WONEPRPB16-16: a missing narrowing producer fails, because a silent '
        'panel satisfies every word ban [0905]', () {
      // The half of §4.3.2 a vocabulary check cannot see. Deleting the
      // sentence is the cheapest possible way to stop claiming containment,
      // and it is precisely the outcome the spec forbids: narrowing is
      // visible, not silent.
      final mute = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/scripting/script_permissions.dart':
            summaryDeclarer.replaceAll(
              'webworkDocumentNarrowingSummary',
              'webworkNarrowingSummary',
            ),
        'tom_webwork_core/lib/src/scripting/script_host.dart':
            'class Host {}\n',
        ...riskDeclarer,
      });

      final violations = auditFramingVocabulary(mute);
      expect(violations, hasLength(1));
      expect(
        violations.single.message,
        allOf(contains('has no producer'), contains('guards an empty surface')),
      );
    });

    test(
      'WONEPRPD138-A1: a softened residual-risk statement fails, and so does '
      'a missing one',
      () {
        // D35 §5.4 is the one sentence in the product that MUST use the words
        // this seam bans elsewhere. Exempting its holder alone would let the
        // statement be reworded into reassurance; so the audit exempts it only
        // while it still says what §5.4 requires.
        Map<String, String> tree(String? statement) => {
          'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
          'tom_webwork_core/lib/src/scripting/script_permissions.dart':
              summaryDeclarer,
          'tom_webwork_core/lib/src/scripting/script_host.dart':
              'class Host {}\n',
          'tom_webwork_core/lib/src/scripting/script_run.dart':
              'class Run {}\n',
          residualRiskHolder: ?statement,
        };

        final honest = auditFramingVocabulary(
          fixture(tree(riskDeclarer.values.single)),
        );
        expect(
          honest,
          isEmpty,
          reason: 'the holder may say "unsandboxed" and "containment"',
        );

        final softened = auditFramingVocabulary(
          fixture(
            tree(
              "const statement = 'Scripts run safely in their own space.';\n",
            ),
          ),
        );
        expect(
          softened.map((v) => v.message).join('\n'),
          contains('no longer says'),
        );

        final missing = auditFramingVocabulary(fixture(tree(null)));
        expect(
          missing.map((v) => v.message).join('\n'),
          contains('is missing'),
        );
      },
    );

    test('WONEPRPB16-17: a shell that builds its own sidecar store is caught '
        '(D11 §5) [0918]', () {
      // The one store S26 cannot catch: the plaintext sidecar is exported from
      // the DEFAULT core barrel, because a plaintext-only build needs it — so
      // the shell can name it without importing anything it is banned from,
      // and what it would be building is exactly the fallback §5 forbids.
      final offending = fixture({
        ...storeDeclarers(),
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'tom_webwork_ui/lib/src/collaboration/annotation_controller.dart':
            'final store = WebworkSidecarAnnotationStore(scope: scope);\n',
        'tom_webwork_todos/pubspec.yaml': pubspec('tom_webwork_todos'),
        'tom_webwork_todos/lib/src/board_view.dart': 'class Board {}\n',
        // A composition root naming all three is the point of a composition
        // root, and must not be reported.
        'tom_webwork_app/pubspec.yaml': pubspec('tom_webwork_app'),
        'tom_webwork_app/lib/src/annotation_stores.dart':
            'const a = WebworkSidecarAnnotationStore;\n'
            'const b = WebworkKdbxAnnotationStore;\n'
            'const c = WebworkGitHubIssueAnnotationStore;\n'
            'const d = WebworkKdbxCollaborationContainerCodec;\n',
      });

      final violations = auditAnnotationBackendChoice(offending);
      expect(violations, hasLength(1));
      expect(violations.single.seam, 'D11-5');
      expect(
        violations.single.message,
        allOf(
          contains('annotation_controller.dart'),
          contains('WebworkSidecarAnnotationStore'),
          contains('composition-root decision'),
        ),
      );
    });

    test('WONEPRPB16-18: a renamed store base fails rather than reporting a '
        'clean tree [0918]', () {
      // The discovery half. The class list is read from core rather than
      // written down, which is what keeps a fourth backend covered — and is
      // also what would make the ban silently stop reading anything at all if
      // the base class were renamed.
      final renamed = fixture({
        ...storeDeclarers(base: 'WebworkAnnotationSink'),
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'tom_webwork_ui/lib/src/collaboration/annotation_controller.dart':
            'final store = WebworkSidecarAnnotationStore(scope: scope);\n',
      });

      final violations = auditAnnotationBackendChoice(renamed);
      expect(violations, hasLength(1));
      expect(
        violations.single.message,
        allOf(
          contains('only 0 concrete annotation store(s) found'),
          contains('passes vacuously'),
        ),
      );
    });

    test(
      'WONEPRPB16-19: a renamed container-codec interface fails the same way '
      '[0918]',
      () {
        // The second discovered family. A codec chooses which *file* a folder
        // converges through, so an emptied set bans nothing while the hazard —
        // a shell converging a second collaboration file beside the real one —
        // is unchanged.
        final renamed = fixture({
          ...storeDeclarers(codecBase: 'WebworkContainerSerializer'),
          'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
          'tom_webwork_ui/lib/src/sync/units.dart':
              'final c = WebworkYamlCollaborationContainerCodec();\n',
        });

        final violations = auditAnnotationBackendChoice(renamed);
        expect(violations, hasLength(1));
        expect(
          violations.single.message,
          allOf(
            contains('only 0 collaboration container codec(s) found'),
            contains('passes vacuously'),
          ),
        );
      },
    );

    test('WONEPRPB16-20: a shell that builds a container codec is caught '
        '(D11 §2) [0918]', () {
      final offending = fixture({
        ...storeDeclarers(),
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'tom_webwork_ui/lib/src/sync/units.dart':
            'final c = WebworkYamlCollaborationContainerCodec();\n',
      });

      final violations = auditAnnotationBackendChoice(offending);
      expect(violations, hasLength(1));
      expect(
        violations.single.message,
        allOf(
          contains('WebworkYamlCollaborationContainerCodec'),
          contains('composition-root decision'),
        ),
      );
    });
  });
}
