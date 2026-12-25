/// Webforge offers the TomSpecs editor for a spec document (qim_none-9): a
/// `*.docspecs.yaml` or `*.tomspecs.yaml` opens in Forge's YAML editor, and
/// Open With offers the TomSpecs document editor beside it, which edits the
/// file over the spec model the editor package carries.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tom_forge_suite/forge_suite.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_specs_editor/tom_specs_editor.dart';
import 'package:tom_webwork_webforge/webforge.dart';

const _spec = '''
version: 2
document:
  SBP D00SolutionBlueprint:
    DOCTL documentControl:
      content: Harbour arrivals, written down.
''';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'QIMN9-W1: Open With offers the YAML editor and the TomSpecs editor for a '
    'spec document, the YAML editor alone for other YAML; the TomSpecs editor '
    'opens the file over the packaged spec model; a plain open stays YAML',
    (tester) async {
      final shell = DefaultShellApi.withDefaults(
        fileSystemSeed: const {
          '/ws/harbour.docspecs.yaml': _spec,
          '/ws/harbour.tomspecs.yaml': _spec,
          '/ws/config.yaml': 'name: harbour\n',
        },
        appName: webforgeAppName,
        navigatorKey: GlobalKey<NavigatorState>(),
      );
      addTearDown(shell.dispose);
      await tester.runAsync(
        () => composeForgeSuite(
          shell: shell,
          workspaceRoot: '/ws',
          extensions: [
            ForgeSuiteExtension(
              fileEditorAlternatives: (_) => [webforgeTomSpecsEditor()],
            ),
          ],
          restoreApplications: false,
        ),
      );
      final layout = shell.layout as DefaultLayoutController;
      final docspecs = Uri.parse('file:///ws/harbour.docspecs.yaml');

      for (final name in ['harbour.docspecs.yaml', 'harbour.tomspecs.yaml']) {
        await layout.openFileWith(Uri.parse('file:///ws/$name'));
        expect(
          layout.pendingEditorChoice.value?.$2.map((c) => (c.id, c.label)),
          [
            ('yaml', 'YAML Editor'),
            (webforgeTomSpecsEditorId, 'TomSpecs Editor'),
          ],
          reason: name,
        );
        layout.pendingEditorChoice.value = null;
      }
      await layout.openFileWith(Uri.parse('file:///ws/config.yaml'));
      expect(
        layout.pendingEditorChoice.value,
        isNull,
        reason: 'one editor: the file opens without a choice',
      );

      // The TomSpecs editor, chosen.
      await layout.openFileWith(docspecs);
      final tomspecs = layout.pendingEditorChoice.value!.$2.last;
      layout.resolveEditorChoice(tomspecs, docspecs);
      await tester.pump();
      final editor = shell.systemState.activeEditor;
      expect(editor, isA<SpecFileEditor>());
      final spec = editor! as SpecFileEditor;
      // The load reads the packaged model, real I/O whose continuations run
      // in the test's zone: real time passes and the zone is pumped by turns.
      var loaded = false;
      unawaited(spec.loaded.then((_) => loaded = true));
      for (var i = 0; i < 200 && !loaded; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(loaded, isTrue, reason: 'the spec file loaded');
      expect(spec.uri, docspecs);
      expect(
        spec.controller.content('SBP/documentControl/content'),
        'Harbour arrivals, written down.',
      );
      expect(spec.isDirty.value, isFalse);

      // A plain open of a spec document shows the editor of the module open
      // on it; a fresh one opens in the YAML editor.
      layout.openFile(Uri.parse('file:///ws/harbour.tomspecs.yaml'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(shell.systemState.activeEditor, isA<ForgeYamlEditor>());
      // The editors' own debounces end before the tree goes.
      await tester.pump(const Duration(seconds: 2));
    },
  );
}
