/// woneprpd30 — nothing in this repository reaches into the AI-state layer.
///
/// The repository is code and can be cloned on its own. The workspace's
/// AI-state layer is another repository, mounted beside it on a workstation
/// and absent everywhere else. A test that reads it passes or skips depending
/// on where it ran; a build step that reads it does not build elsewhere. So
/// no code, test, tool or build file here names that folder, and a check that
/// needs both sides is a workspace script.
///
/// The fixtures spell the folder as `LAYER`. The audit reads this file too,
/// and it matches text.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/package_seams.dart';
import 'package:tom_test_support/roots.dart';

String snippet(String withPlaceholder) =>
    withPlaceholder.replaceAll('LAYER', aiStateFolder);

void main() {
  late Directory scratch;
  var counter = 0;

  setUp(() {
    scratch = Directory(
      p.join(tomWorkspaceZtmp().path, 'woneprpd30_seam_${counter++}'),
    )..createSync(recursive: true);
    File(p.join(scratch.path, 'tom_webwork_core', 'lib', 'core.dart'))
      ..createSync(recursive: true)
      ..writeAsStringSync('class Core {}\n');
  });
  tearDown(() => scratch.deleteSync(recursive: true));

  void write(String path, String text) => File(p.join(scratch.path, path))
    ..createSync(recursive: true)
    ..writeAsStringSync(snippet(text));

  List<String> messages() =>
      [for (final v in auditAiStateIndependence(scratch.path)) v.message];

  test(
      'WONEPRPD30-01: a test that reads a file out of the layer is reported, '
      'with its line [0929]', () {
    write('tom_webwork_core/test/spec_test.dart', '''
import 'dart:io';

void main() {
  File('LAYER/quests/webwork/spec.md').readAsStringSync();
}
''');
    expect(messages(), hasLength(1));
    // The audit names files with / on every host.
    expect(messages().single,
        contains('tom_webwork_core/test/spec_test.dart:4'));
    expect(messages().single, contains('workspace script'));
  });

  test(
      'WONEPRPD30-02: so is a library, a tool, a build file and a schema — '
      'and a comment that gives a path into it [0929]', () {
    write('tom_webwork_app/lib/main.dart', "const notes = 'LAYER/notes';\n");
    write('tom_webwork_app/tool/package.dart',
        "final d = Directory(join(root, 'LAYER'));\n");
    write('tom_webwork_app/pubspec.yaml',
        'name: tom_webwork_app\n# see LAYER/quests/webwork\n');
    write('.tom/json-schema/x.schema.json',
        '{"description": "Normative source: LAYER/quests/webwork/d1.md"}\n');
    write('tom_webwork_core/lib/src/model.dart',
        '/// Specified in `LAYER/quests/webwork/d2.md`.\nclass M {}\n');
    write('tom_webwork_app/linux/runner/clipboard.cc', '// LAYER mount\n');
    expect(messages(), hasLength(6));
  });

  test(
      'WONEPRPD30-03: an identifier or a package that merely contains the '
      'letters is not the folder [0929]', () {
    write('tom_webwork_app/lib/main.dart', '''
import 'package:tom_webwork_ai/tom_webwork_ai.dart';

class S {
  late final Object LAYERTransports;
  final Object hostedLAYER = 1;
  final path = 'tom_webworkLAYER/lib';
}
''');
    expect(messages(), isEmpty);
  });

  test(
      'WONEPRPD30-04: markdown may say where a specification lives, and '
      'generated directories are not read [0929]', () {
    write('tom_webwork_core/README.md', 'See `LAYER/quests/webwork/`.\n');
    write('tom_webwork_core/.dart_tool/package_config.json',
        '{"path": "LAYER/x"}\n');
    write('tom_webwork_app/build/flutter_assets/a.json', '{"p": "LAYER"}\n');
    write('tom_webwork_ai/server/node_modules/m/index.js',
        "require('LAYER');\n");
    expect(messages(), isEmpty);
  });

  test(
      'WONEPRPD30-05: a walk that read nothing fails rather than passing '
      'empty [0929]', () {
    final empty = Directory(p.join(scratch.path, 'nothing'))..createSync();
    final found = auditAiStateIndependence(empty.path);
    expect(found.single.message, contains('proved nothing'));
  });

  test(
      'WONEPRPD30-06: the seam is part of the whole audit, under its own '
      'name [0929]', () {
    write('tom_webwork_core/pubspec.yaml', 'name: tom_webwork_core\n');
    write('tom_webwork_core/test/spec_test.dart',
        "void main() { File('LAYER/x.md'); }\n");
    final seams = auditAllSeams(
      webworkRoot: scratch.path,
      workspaceRoot: scratch.path,
    ).where((v) => v.seam == 'AI-STATE');
    expect(seams, hasLength(1));
  });

  test(
      'WONEPRPD30-07: nothing in the repository names the folder [0929]', () {
    expect(
      auditAiStateIndependence(tomFindRepositoryRoot().path)
          .map((v) => v.message),
      isEmpty,
    );
  });
}
