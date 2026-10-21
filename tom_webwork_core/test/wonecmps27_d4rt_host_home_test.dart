/// wonecmps27 — the D4RT-HOST-HOME seam: the resident script worker lives in
/// `tom_d4rt_host`, the output transcript in `tom_basics`, and no Webwork
/// library or test declares them again; and `tom_d4rt_host`, which depends on
/// the interpreter, is confined like the interpreter (ARC5-R4).
///
/// Exercised against the real tree, where it holds, and against synthetic
/// trees built to cross it, including the anti-vacuity branch.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';

import '../tool/package_seams.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmps27'));
  var counter = 0;

  String fixture(Map<String, String> files) {
    final root = p.join(scratch.path, 'seam${counter++}');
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

  const homes = {
    'tom_ai/d4rt/tom_d4rt_host/lib/src/host.dart':
        'class D4rtHost {}\nclass D4rtProgramCache {}\n',
    'tom_ai/d4rt/tom_d4rt_host/lib/src/worker.dart':
        'class D4rtWorker {}\nclass D4rtRunRequest {}\n'
        'void d4rtWorkerMain(List<Object?> p) {}\n',
    'tom_ai/basics/tom_basics/lib/src/utilities/output_transcript.dart':
        'class TomOutputTranscript {}\nclass TomOutputLine {}\n',
  };

  group('D4RT-HOST-HOME', () {
    test('WONECMPS27-S1: the real tree holds, and the names are read from '
        'both homes', () {
      expect(auditD4rtHostHome(webworkRoot, workspaceRoot), isEmpty);
      final names = d4rtHostNames(workspaceRoot);
      expect(
        names.types,
        containsAll([
          'D4rtHost',
          'D4rtWorker',
          'D4rtWorkerDelegate',
          'D4rtRunRequest',
          'D4rtProgramCache',
          'D4rtInterpreterPool',
          'D4rtCapturedStdout',
          'TomOutputLine',
          'TomOutputStream',
          'TomOutputTranscript',
        ]),
      );
      expect(
        names.functions,
        containsAll(['d4rtRunCapturing', 'd4rtWorkerMain']),
      );
    });

    test('WONECMPS27-S2: a copy — bare, with Webwork in front, with Webwork '
        'in place of D4rt, or under the name Webwork\'s copy had — is '
        'reported', () {
      final root = fixture({
        ...homes,
        'app_webwork/tom_webwork_scripts/pubspec.yaml':
            'name: tom_webwork_scripts\n',
        'app_webwork/tom_webwork_scripts/lib/src/a.dart':
            'class WebworkProgramCache {}\n'
            'class WebworkResidentScriptWorker {}\n'
            'void webworkWorkerMain(List<Object?> p) {}\n',
        'app_webwork/tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'app_webwork/tom_webwork_core/lib/o.dart':
            'class WebworkScriptTranscript {}\n',
        'app_webwork/tom_webwork_core/test/t.dart': 'class D4rtHost {}\n',
      });
      final found = auditD4rtHostHome(p.join(root, 'app_webwork'), root);
      expect(found.map((v) => v.seam).toSet(), {'D4RT-HOST-HOME'});
      final text = found.map((v) => v.message).join('\n');
      expect(text, contains('declares WebworkProgramCache'));
      expect(
        text,
        contains(
          'declares WebworkResidentScriptWorker; the shared packages '
          'have it as D4rtWorker',
        ),
      );
      expect(text, contains('declares webworkWorkerMain'));
      expect(text, contains('as TomOutputTranscript'));
      expect(text, contains('test/t.dart declares D4rtHost'));
      expect(found, hasLength(5));
    });

    test('WONECMPS27-S3: using the worker, and Webwork names of its own, are '
        'the design', () {
      final root = fixture({
        ...homes,
        'app_webwork/tom_webwork_scripts/pubspec.yaml':
            'name: tom_webwork_scripts\n',
        'app_webwork/tom_webwork_scripts/lib/a.dart':
            'class WebworkScriptWorkerDelegate {}\n'
            'class WebworkScriptPayload {}\n'
            'final host = D4rtHost();\n',
      });
      expect(auditD4rtHostHome(p.join(root, 'app_webwork'), root), isEmpty);
    });

    test('WONECMPS27-S4: homes that declare none of the worker fail rather '
        'than passing empty', () {
      final root = fixture({
        'tom_ai/d4rt/tom_d4rt_host/lib/src/x.dart': 'class Unrelated {}\n',
        'app_webwork/tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'app_webwork/tom_webwork_core/lib/a.dart': 'class A {}\n',
      });
      expect(
        auditD4rtHostHome(p.join(root, 'app_webwork'), root).single.message,
        contains('prove nothing'),
      );
    });
  });

  group('ARC5-R4 covers tom_d4rt_host', () {
    test('WONECMPS27-S5: only the script host may declare tom_d4rt_host', () {
      final root = fixture({
        'app_webwork/tom_webwork_scripts/pubspec.yaml':
            'name: tom_webwork_scripts\n'
            'dependencies:\n  tom_d4rt_host:\n    path: x\n',
        'app_webwork/tom_webwork_ui/pubspec.yaml':
            'name: tom_webwork_ui\n'
            'dependencies:\n  tom_d4rt_host:\n    path: x\n',
        'app_webwork/tom_webwork_core/lib/tom_webwork_core.dart': '',
      });
      final found = auditInterpreterConfinement(p.join(root, 'app_webwork'));
      expect(found, hasLength(1));
      expect(
        found.single.message,
        contains('tom_webwork_ui declares tom_d4rt_host'),
      );
    });
  });
}
