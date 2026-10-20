/// wonetestb19 — D13 §12.8 on disk, in a synthetic quest folder: a quest
/// session's live trail and history pair land where the D36 quest view reads
/// them, the selector lists the session, and the quest folders a session can
/// be bound to are found under a Workspace root.
@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('wonetestb19-'));
  tearDown(() => root.deleteSync(recursive: true));

  Directory quest(String path) {
    final dir = Directory(p.join(root.path, path))..createSync(recursive: true);
    File(p.join(dir.path, 'overview.${p.basename(path)}.md'))
        .writeAsStringSync('# ${p.basename(path)}\n');
    return dir;
  }

  test('WONETESTB19-Q1: a quest session writes where the quest view reads, '
      'and the selector lists it [1019]', () async {
    final garden = quest('quests/garden');
    final trails = WebworkAiTrails();
    final writer = WebworkAiTrailFileWriter(
      trails: trails,
      medium: TomMemoryBundleMedium(),
      directory: '/trails',
      reason: 'r',
      coalesce: const Duration(milliseconds: 10),
    )..questTargetFor = (session) => session == 'research'
        ? WebworkAiQuestTarget(
            folder: garden.path,
            medium: TomDirectoryBundleMedium(garden),
          )
        : null;
    trails
      ..record('research',
          const WebworkAiRunStarted(
              task: WebworkAiTask.summarize, transportId: 't'),
          runId: 'r1')
      ..record('research', const WebworkAiUserPrompt(instruction: 'Plan it.'),
          runId: 'r1')
      ..record('research', const WebworkAiTextDelta('A plan.'), runId: 'r1')
      ..record('research',
          const WebworkAiRunEnded(WebworkAiRunOutcome.completed),
          runId: 'r1');
    await writer.dispose();

    final names = garden.listSync().map((e) => p.basename(e.path));
    final history = Directory(p.join(garden.path, 'history'))
        .listSync()
        .map((e) => p.basename(e.path));
    expect(
        webworkQuestSessions('garden', folder: names, history: history),
        contains('research'));
    final trail = webworkQuestLogFile(garden.path, WebworkQuestLogTab.mdTrail,
        session: 'research')!;
    final prompts = webworkQuestLogFile(
        garden.path, WebworkQuestLogTab.prompts, session: 'research')!;
    final answers = webworkQuestLogFile(
        garden.path, WebworkQuestLogTab.answers, session: 'research')!;
    expect(File(trail.path).readAsStringSync(), contains('> User: Plan it.'));
    expect(File(prompts.path).readAsStringSync(),
        startsWith('=== PROMPT r1 '));
    expect(File(answers.path).readAsStringSync(), contains('\n\nA plan.\n\n'));
  });

  test('WONETESTB19-Q2: quest folders are found under a root, not inside a '
      'quest, a hidden folder, history or node_modules, nor past the depth '
      '[1019]', () async {
    quest('notes/quests/garden');
    quest('notes/quests/kitchen');
    quest('notes/quests/garden/sub'); // inside a quest: not looked for
    quest('.hidden/quests/secret');
    quest('node_modules/pkg');
    quest('a/b/c/d/e/deep');
    final found = await webworkQuestFoldersUnder([root.path]);
    expect(found, [
      p.join(root.path, 'notes', 'quests', 'garden'),
      p.join(root.path, 'notes', 'quests', 'kitchen'),
    ]);
  });
}
