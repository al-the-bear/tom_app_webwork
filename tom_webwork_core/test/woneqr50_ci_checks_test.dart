/// woneqr50 item 5 — D12 §8's three CI checks, tightened where the ledger
/// found them loose (F14 row 15).
///
/// - **CI-1** walked the `tom_forge_*`-named packages only. The Forge
///   repository ships `tom_editors_shared`, `tom_md_editor`, `tom_yaml_editor`
///   and more under the same BSD-3 licence, so it now walks every package in
///   the Forge repository.
/// - **CI-2** banned the adapter symbols from Forge but never asserted they
///   exist in `tom_webwork_forge` — a rule that passes hardest when the
///   adapter is deleted. It now asserts both halves.
/// - **CI-3** followed path dependencies only. A hosted package can bring
///   `appflowy_editor` or `kdbx` in as surely as a path one, so it now follows
///   hosted dependencies through each root's resolved graph, and a root that
///   was never resolved is a failure rather than a pass.
///
/// No new CI job: these are the existing `auditDependencyDirection` checks, run
/// by the existing `Package Seams` workflow, which now resolves the Forge
/// packages before it audits.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';

import '../tool/package_seams.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'woneqr50-ci'));
  var counter = 0;

  String fixture(Map<String, String> files) {
    final root = p.join(scratch.path, 'f${counter++}');
    final dir = Directory(root);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    files.forEach((path, content) {
      final file = File(p.join(root, path));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(content);
    });
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    return root;
  }

  String pubspec(
    String name, {
    Map<String, String> hosted = const {},
    Map<String, String> paths = const {},
    Map<String, String> dev = const {},
    bool flutter = false,
  }) {
    final buffer = StringBuffer('name: $name\nenvironment:\n  sdk: ^3.10.8\n');
    if (hosted.isNotEmpty || paths.isNotEmpty || flutter) {
      buffer.writeln('dependencies:');
      if (flutter) buffer.writeln('  flutter:\n    sdk: flutter');
      hosted.forEach((n, c) => buffer.writeln('  $n: $c'));
      paths.forEach((n, path) => buffer.writeln('  $n:\n    path: $path'));
    }
    if (dev.isNotEmpty) {
      buffer.writeln('dev_dependencies:');
      dev.forEach((n, c) => buffer.writeln('  $n: $c'));
    }
    return buffer.toString();
  }

  /// The adapter where it belongs, so a fixture about something else does
  /// not also trip CI-2's declaration half.
  const adapter = {
    'app_webwork/tom_webwork_forge/pubspec.yaml': 'name: tom_webwork_forge\n',
    'app_webwork/tom_webwork_forge/lib/adapter.dart':
        'class ForgeWebworkEditor {}\nclass WebworkForgeModule {}\n',
  };

  Map<String, List<String>> bySeam(List<SeamViolation> violations) {
    final grouped = <String, List<String>>{};
    for (final v in violations) {
      grouped.putIfAbsent(v.seam, () => []).add(v.message);
    }
    return grouped;
  }

  group('WONEQR50-5 CI-1 walks every Forge root package', () {
    test('WONEQR50-5a: an edge from tom_editors_shared, tom_md_editor or '
        'tom_yaml_editor is caught, not only from tom_forge_* [1004]', () {
      final root = fixture({
        ...adapter,
        'tom_forge/tom_forge_ui/pubspec.yaml': pubspec('tom_forge_ui'),
        'tom_forge/tom_editors_shared/pubspec.yaml': pubspec(
          'tom_editors_shared',
          paths: {'tom_webwork_core': '../../app_webwork/tom_webwork_core'},
        ),
        'tom_forge/tom_md_editor/pubspec.yaml': pubspec('tom_md_editor'),
        'tom_forge/tom_md_editor/lib/md.dart':
            "import 'package:tom_webwork_ui/tom_webwork_ui.dart';\n",
        'tom_forge/tom_yaml_editor/pubspec.yaml': pubspec('tom_yaml_editor'),
        'tom_forge/tom_yaml_editor/lib/yaml.dart':
            'final class WebworkForgeModule {}\n',
      });
      final found = bySeam(auditDependencyDirection(root));
      expect(found['D12-CI-1']!.join('\n'),
          allOf(contains('tom_editors_shared declares tom_webwork_core'),
              contains('tom_md_editor/lib imports package:tom_webwork_ui')));
      expect(found['D12-CI-2']!.single,
          contains('tom_yaml_editor declares WebworkForgeModule'));
    });

    test('WONEQR50-5b: the real Forge roots include the editors that do not '
        'carry the tom_forge_ prefix, and the real tree holds [1004]', () {
      final names = forgeRootPackagesIn(workspaceRoot).map((r) => r.name);
      expect(names, containsAll(<String>[
        'tom_forge_core',
        'tom_forge_ui',
        'tom_editors_shared',
        'tom_md_editor',
        'tom_yaml_editor',
      ]));
      expect(names.where((n) => !n.startsWith('tom_forge_')), isNotEmpty);
      expect(auditDependencyDirection(workspaceRoot), isEmpty);
    });
  });

  group('WONEQR50-5 CI-2 asserts where the adapter is', () {
    test('WONEQR50-5c: tom_webwork_forge declaring only one adapter symbol '
        'fails [1004]', () {
      final root = fixture({
        'tom_forge/tom_forge_ui/pubspec.yaml': pubspec('tom_forge_ui'),
        'app_webwork/tom_webwork_forge/pubspec.yaml':
            pubspec('tom_webwork_forge'),
        'app_webwork/tom_webwork_forge/lib/editor.dart':
            'class ForgeWebworkEditor {}\n',
      });
      expect(bySeam(auditDependencyDirection(root))['D12-CI-2']!.single,
          contains('tom_webwork_forge does not declare WebworkForgeModule'));
    });

    test('WONEQR50-5d: no tom_webwork_forge at all fails [1004]', () {
      final root = fixture({
        'tom_forge/tom_forge_ui/pubspec.yaml': pubspec('tom_forge_ui'),
      });
      expect(bySeam(auditDependencyDirection(root))['D12-CI-2']!.single,
          contains('no tom_webwork_forge package found'));
    });

    test('WONEQR50-5e: another Webwork package declaring the adapter fails '
        '[1004]', () {
      final root = fixture({
        ...adapter,
        'tom_forge/tom_forge_ui/pubspec.yaml': pubspec('tom_forge_ui'),
        'app_webwork/tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'app_webwork/tom_webwork_ui/lib/copy.dart':
            'class ForgeWebworkEditor {}\n',
      });
      expect(bySeam(auditDependencyDirection(root))['D12-CI-2']!.single,
          contains('tom_webwork_ui declares ForgeWebworkEditor'));
    });
  });

  group('WONEQR50-5 CI-3 follows hosted dependencies', () {
    /// A Forge root whose resolution puts the hosted [hostedName] at a
    /// pub-cache-like directory holding [hostedPubspec].
    String resolvedRoot(String hostedName, String hostedPubspec) => fixture({
          ...adapter,
          'tom_forge/tom_forge_ui/pubspec.yaml':
              pubspec('tom_forge_ui', hosted: {hostedName: '^1.0.0'}),
          'tom_forge/tom_forge_ui/.dart_tool/package_config.json': jsonEncode({
            'configVersion': 2,
            'packages': [
              {'name': 'tom_forge_ui', 'rootUri': '../'},
              {
                'name': hostedName,
                'rootUri': '../../../cache/$hostedName-1.0.0/',
              },
            ],
          }),
          'cache/$hostedName-1.0.0/pubspec.yaml': hostedPubspec,
        });

    test('WONEQR50-5f: a hosted package that depends on appflowy_editor is a '
        'violation, with its chain [1004]', () {
      final root = resolvedRoot(
        'markdown_widgets',
        pubspec('markdown_widgets', hosted: {'appflowy_editor': '^5.0.0'}),
      );
      expect(bySeam(auditDependencyDirection(root))['D12-CI-3']!.single,
          allOf(contains('appflowy_editor'),
              contains('tom_forge_ui -> markdown_widgets')));
    });

    test('WONEQR50-5g: a hosted package\'s dev dependencies are not part of '
        'the graph and are not followed [1004]', () {
      final root = resolvedRoot(
        'markdown_widgets',
        pubspec('markdown_widgets', dev: {'kdbx': '^2.0.0'}),
      );
      expect(bySeam(auditDependencyDirection(root))['D12-CI-3'], isNull);
    });

    test('WONEQR50-5h: a root with hosted dependencies and no resolution '
        'cannot be verified, which fails; SDK dependencies need none [1004]',
        () {
      final root = fixture({
        ...adapter,
        'tom_forge/tom_forge_ui/pubspec.yaml':
            pubspec('tom_forge_ui', hosted: {'collection': '^1.18.0'}),
        'tom_forge/tom_forge_core/pubspec.yaml':
            pubspec('tom_forge_core', flutter: true),
      });
      final ci3 = bySeam(auditDependencyDirection(root))['D12-CI-3']!;
      expect(ci3.single,
          allOf(contains('tom_forge_ui has not been resolved'),
              contains('collection')));
    });

    test('WONEQR50-5i: every real Forge root is resolved, and its resolution '
        'reaches hosted packages outside the workspace [1004]', () {
      for (final root in forgeRootPackagesIn(workspaceRoot)) {
        final resolved = resolvedPackagesOf(root.directory);
        expect(resolved, isNotNull,
            reason: '${root.name} is not resolved, so CI-3 cannot follow '
                'its hosted dependencies');
        expect(
          resolved!.values.where((dir) => !p.isWithin(workspaceRoot, dir)),
          isNotEmpty,
          reason: '${root.name}\'s graph names no hosted package, so the '
              'hosted half of the walk would have nothing to read',
        );
      }
    });
  });
}
