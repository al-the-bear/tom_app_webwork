/// wonetesta19 — D13 §12.6 in the real desktop root: each session's trail is
/// written to `live-trail.<session>.md` in the trail directory — here a
/// synthetic quest folder named by `--trail-dir`, which is where the D36
/// quest view looks — in the extension's format; the panel's header names the
/// file and the rule; the Settings row moves the directory.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_agentic/agent_sdk.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_app/src/launch_arguments.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'ui_flows/support/ui_flow.dart' show FakeAiTransport, waitFor;
import 'package:tom_webwork_export/tom_webwork_export.dart';

void main() {
  test('WONETESTA19-A1: --trail-dir names the trail directory, the last one '
      'winning [1012]', () {
    expect(webworkLaunchTrailDirectory(['--trail-dir', '/q']), '/q');
    expect(
      webworkLaunchTrailDirectory(['--trail-dir=/a', '--trail-dir', '/b']),
      '/b',
    );
    expect(webworkLaunchTrailDirectory(['--open', 'x', '--trail-dir']), isNull);
    expect(webworkLaunchTrailDirectory([]), isNull);
  });

  testWidgets('WONETESTA19-A2: two sessions write their own files into the '
      'quest folder; the header names the file; Settings moves the directory '
      '[1012]', (tester) async {
    // Joined with the host's separator: the header names the file as the
    // writer joins it, `\` on Windows.
    final base = Directory(
      p.join(Directory.current.path, 'testlog', 'wonetesta19_trail_files'),
    );
    if (base.existsSync()) base.deleteSync(recursive: true);
    addTearDown(() {
      if (base.existsSync()) base.deleteSync(recursive: true);
    });
    final data = Directory(p.join(base.path, 'data'))..createSync(recursive: true);
    // A quest-shaped folder (D36 §11): `overview.<folder>.md` beside the trail.
    final quest = Directory(p.join(base.path, 'quests', 'demo'))
      ..createSync(recursive: true);
    File(p.join(quest.path, 'overview.demo.md')).writeAsStringSync('# Demo\n');
    final moved = Directory(p.join(base.path, 'elsewhere'));

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final transport = FakeAiTransport()
      ..answers.addAll(['A summary.', 'Headlines tidied.']);
    await tester.pumpWidget(
      WebworkApp(
        dataDirectory: data.path,
        auditLog: AgentMemoryAuditLog(),
        secrets: TomInMemorySecretStore(),
        aiSessions: AgentSdkSessionManager(
          hosting: AgentSdkSessionHosting.inProcess,
        ),
        aiTransports: (_) => [transport],
        trailDirectory: quest.path,
      ),
    );
    final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
    await waitFor(
      tester,
      () => app.ai.isAvailable && app.aiTrail.directory != null,
      what: 'AI and the trail directory',
    );
    expect(app.aiTrail.directory!.reason, 'from the command line');

    var ended = 0;
    unawaited(
      app.ai
          .start(
            webworkAiRequest(
              task: WebworkAiTask.summarize,
              instruction: 'Summarize the notes.',
            ),
          )
          .done
          .then((_) => ended++),
    );
    unawaited(
      app.ai.provider
          .run(
            webworkAiRequest(
              task: WebworkAiTask.agent,
              instruction: 'Tidy the headlines.',
            ),
          )
          .toList()
          .then((_) => ended++),
    );
    final defaultFile = File(p.join(quest.path, 'live-trail.default.md'));
    final chatFile = File(p.join(quest.path, 'live-trail.chat.md'));
    await waitFor(
      tester,
      () =>
          ended == 2 &&
          defaultFile.existsSync() &&
          chatFile.existsSync() &&
          defaultFile.readAsStringSync().contains('### ✅ DONE') &&
          chatFile.readAsStringSync().contains('### ✅ DONE'),
      what: 'both trail files',
    );
    final defaultText = defaultFile.readAsStringSync();
    expect(
      defaultText,
      startsWith('<!-- tom-ai live-trail -->\n\n## 🚀 PROMPT '),
    );
    expect(defaultText, contains('[ui-flow-fake / summarize]'));
    expect(defaultText, contains('> User: Summarize the notes.'));
    // Which answer reached which session is the stand-in's order, not ours.
    expect(defaultText, contains('### 💬 assistant\n\n'));
    expect(defaultText, isNot(contains('Tidy the headlines.')));
    final chatText = chatFile.readAsStringSync();
    expect(chatText, contains('[ui-flow-fake / agent]'));
    expect(chatText, contains('### 💬 assistant\n\n'));
    expect(chatText, isNot(contains('Summarize the notes.')));

    // The header names the session's file and why that directory.
    app.aiTrail.select('chat');
    await tester.pump();
    expect(
      tester.widget<Text>(find.descendant(
            of: find.byKey(const Key('tom-ai-trail-file')),
            matching: find.byType(Text),
          )).data,
      'Written to ${chatFile.path} (from the command line).',
    );

    // The Settings row: a directory set on this device wins over the command
    // line, and later runs are written there.
    bool? saved;
    unawaited(app.aiTrail.applyDirectory!(moved.path).then((v) => saved = v));
    await waitFor(tester, () => saved != null, what: 'the directory change');
    expect(saved, isTrue);
    expect(app.aiTrail.directory!.path, moved.path);
    expect(app.aiTrail.directory!.reason, 'set in settings');
    transport.answers.add('Moved.');
    var movedEnded = false;
    unawaited(
      app.ai
          .start(
            webworkAiRequest(
              task: WebworkAiTask.summarize,
              instruction: 'Again.',
            ),
          )
          .done
          .then((_) => movedEnded = true),
    );
    final movedFile = File(p.join(moved.path, 'live-trail.default.md'));
    await waitFor(
      tester,
      () =>
          movedEnded &&
          movedFile.existsSync() &&
          movedFile.readAsStringSync().contains('### ✅ DONE'),
      what: 'the moved trail file',
    );
    expect(defaultFile.readAsStringSync(), isNot(contains('Again.')));
    expect(
      File(p.join(data.path, WebworkDeviceKeys.fileName)).readAsStringSync(),
      contains('aiTrailDirectory'),
    );
  });
}
