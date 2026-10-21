/// wonetesta19 — D13 §12.6: Settings → This device names where the trail
/// files go and why, and moves them: a directory typed and applied, or the
/// default restored.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

void main() {
  testWidgets('WONETESTA19-S1: the row shows the directory with its rule, '
      'applies a typed one and restores the default [1012]', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final applied = <String?>[];
    final trail = TomAiTrailController(trails: LlmTrails())
      ..showDirectory(const TomAiTrailDirectoryInfo(
          path: '/home/u/notes', reason: 'the directory the app was opened from'));
    trail.applyDirectory = (path) async {
      applied.add(path);
      trail.showDirectory(TomAiTrailDirectoryInfo(
        path: path ?? '/home/u/notes',
        reason: path == null
            ? 'the directory the app was opened from'
            : 'set in settings',
        setting: path,
      ));
      return true;
    };
    final keys = WebworkKeyController(
      provider: TomKdbxKeyProvider(),
      store: TomInMemoryKeyStore(),
    );
    final state = WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: WebworkLifecycleController(
        keys: keys,
        backends: [MemoryStorage(MemoryRemote())],
        codecs: const [WebworkBundleDocumentCodec()],
      ),
      keys: keys,
      aiTrail: trail,
    );
    addTearDown(state.dispose);
    await tester.pumpWidget(MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: WebworkShell()),
      ),
    ));
    state.workspace.setActivityArea(WebworkActivityArea.settings);
    await tester.pump();
    await tester.tap(find.text('This device'));
    await tester.pumpAndSettle();

    final row = find.byKey(const Key('webwork-settings-ai-trail-directory'));
    await tester.ensureVisible(row);
    expect(tester.widget<SelectableText>(row).data,
        '/home/u/notes (the directory the app was opened from)');
    expect(find.byKey(const Key('webwork-settings-ai-trail-directory-default')),
        findsNothing);

    await tester.enterText(
        find.byKey(const Key('webwork-settings-ai-trail-directory-field')),
        '/q/demo');
    await tester.tap(
        find.byKey(const Key('webwork-settings-ai-trail-directory-apply')));
    await tester.pumpAndSettle();
    expect(applied, ['/q/demo']);
    expect(tester.widget<SelectableText>(row).data,
        '/q/demo (set in settings)');

    await tester.tap(
        find.byKey(const Key('webwork-settings-ai-trail-directory-default')));
    await tester.pumpAndSettle();
    expect(applied, ['/q/demo', null]);
    expect(tester.widget<SelectableText>(row).data,
        '/home/u/notes (the directory the app was opened from)');
  });
}
