/// wonetesta20 — golden shots of the D36 §11 quest view in the real desktop
/// root: one per sub-tab over a synthetic quest folder, the trail and Todos
/// in the dark theme too, and the session selector open.
///
/// The fixture is written at a fixed path under `testlog/` and removed when
/// each case ends. Every case asserts what it shows before it compares
/// pixels. Run with the other goldens: `flutter test --tags golden
/// test/goldens`.
@Tags(['golden'])
@Timeout(Duration(minutes: 15))
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_agentic/agent_sdk.dart';
import 'package:tom_forge_quest_view/tom_forge_quest_view.dart' show ForgeQuestLogTab;
import 'package:tom_ui_testing/tom_ui_testing.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

import '../ui_flows/support/ui_flow.dart' show FakeAiTransport, settle;
import 'support/golden_harness.dart';

/// Relative to the package, so no shot names this machine (wonetestb20/b21).
final String _testlog = 'testlog';
final Directory _data = Directory('$_testlog/quest_goldens_data');
final Directory _ws = Directory('$_testlog/quest_goldens_root/ws');

final GlobalKey _boundary = GlobalKey();

const String _trail = '''<!-- tom-ai live-trail -->

## 🚀 PROMPT 20261012_143000 [hosted-cli / agent]

> User: Rename the plan section.
> Keep its children.

### 🧠 thinking

Let me look at the section first.

### 🔧 webwork_get_section [c1]

```json
{
  "sectionId": "7f3c9e21",
  "depth": 1
}
```

<details><summary>📤 result (18 chars)</summary>

```text
# Plan
Three beds.
```

</details>

### 💬 assistant

Renamed **Plan** to *Garden plan*.

### 📊 usage

- tokens: in 12,412 · out 318
- cost: \$0.0119 · api 5.2s


### ✅ DONE (rounds=3, toolCalls=1, 6400ms)
''';

const Map<String, String> _files = {
  'quests/garden/overview.garden.md':
      '# Garden quest\n\nPlan the beds, water them, and keep the herbs alive.\n',
  'quests/garden/progress.garden.md':
      '## 2026-10-12\n\n- Watered the south bed.\n- Moved the herbs.\n\n## 2026-10-11\n\n- Planned the beds.\n',
  'quests/garden/quest-notes.garden.md':
      '# Notes\n\nAsk about the north bed.\n',
  'quests/garden/quest_refresh.garden.md':
      '# Quest refresh\n\nNothing urgent; the herbs need repotting.\n',
  'quests/garden/quest_documentation_update.garden.md':
      '## 2026-10-12\n\n| Document | Change |\n|---|---|\n| overview | the beds |\n',
  'quests/garden/deferred.garden.md':
      '- Order compost.\n- Fix the hose reel.\n',
  'quests/garden/decisions.garden.md':
      '## 2026-10-12 — beds\n\n1. **Raised or flat?**\n   - **Decided:** raised.\n',
  'quests/garden/live-trail.default.md': _trail,
  'quests/garden/live-trail.chat.md': _trail,
  'quests/garden/history/garden.chat.prompts.md':
      '## 20261012_143000\n\nRename the plan section.\n',
  'quests/garden/history/garden.chat.answers.md':
      '## 20261012_143000\n\nRenamed **Plan** to *Garden plan*.\n',
  'quests/garden/todos.garden.todo.yaml': '''
quest: garden
todos:
  - id: gq1_ajlu-compost
    title: Order compost for the raised beds
    description: Two bags, delivered.
    status: in-progress
    priority: high
  - id: gq2_ajlu-hose
    title: Fix the hose reel
    description: The crank slips.
    status: not-started
''',
  'trail/anthropic/garden/current_prompt.chat.literal.md':
      'Rename the plan section.\nKeep its children.\n',
};

void _writeTree() {
  final parent = _ws.parent;
  if (parent.existsSync()) parent.deleteSync(recursive: true);
  addTearDown(() {
    if (parent.existsSync()) parent.deleteSync(recursive: true);
  });
  for (final e in _files.entries) {
    File(p.joinAll([_ws.path, ...e.key.split('/')]))
      ..createSync(recursive: true)
      ..writeAsStringSync(e.value);
  }
}

Future<void> _real(WidgetTester tester, [Future<void> Function()? work]) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(() async {
      if (i == 0) await work?.call();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump();
  }
  await settle(tester);
}

Future<void> _boot(
  WidgetTester tester, {
  Brightness brightness = Brightness.light,
}) async {
  _writeTree();
  if (_data.existsSync()) _data.deleteSync(recursive: true);
  _data.createSync(recursive: true);
  tester.view.physicalSize = goldenDesktopSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: WebworkApp(
        dataDirectory: _data.path,
        auditLog: AgentMemoryAuditLog(),
        secrets: TomInMemorySecretStore(),
        aiSessions: AgentSdkSessionManager(
          hosting: AgentSdkSessionHosting.inProcess,
        ),
        aiTransports: (_) => [FakeAiTransport()],
      ),
    ),
  );
  await _real(tester);
  final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
  final browser = (app.workspaceHost! as WebworkLocalWorkspaceHost).browser;
  // The root's path is shown from the package root, the same everywhere.
  browser.home = tomGoldenHome;
  await _real(tester, () => browser.addRoot(_ws.path));
  browser
    ..toggle('quests')
    ..toggle('quests/garden');
  await tester.tap(find.byKey(TomAreaLayout.leftTabKey(WebworkAreaIds.workspaceTab)));
  app.workspace.openView(
    viewId: webworkQuestViewId,
    root: _ws.path,
    path: 'quests/garden',
  );
  await _real(tester);
}

Future<void> _tab(WidgetTester tester, ForgeQuestLogTab tab) async {
  final strip = find.byKey(Key('forge-quest-tab-${tab.name}'));
  await tester.ensureVisible(strip);
  await tester.pump();
  await tester.tap(strip);
  await _real(tester);
}

Future<void> _shot(WidgetTester tester, String name) async {
  await settle(tester);
  expect(tester.takeException(), isNull);
  await expectTomGolden(tester, find.byKey(_boundary), 'macos/quest_$name.png');
}

String _shown(WidgetTester tester) {
  final source = find.byKey(const Key('forge-quest-source'));
  return source.evaluate().isEmpty
      ? ''
      : tester.widget<SelectableText>(source).textSpan!.toPlainText();
}

void _case(
  String id,
  String description,
  Future<void> Function(WidgetTester) body,
) => testWidgets('$id: $description [1012]', (tester) async {
  if (tomGoldenSkipReason case final reason?) {
    markTestSkipped(reason);
    return;
  }
  await body(tester);
}, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

/// What each file sub-tab must show before its shot is taken.
const Map<ForgeQuestLogTab, String> _markers = {
  ForgeQuestLogTab.trail: '> User: Rename the plan section.',
  ForgeQuestLogTab.prompts: 'Rename the plan section.',
  ForgeQuestLogTab.answers: 'Renamed **Plan**',
  ForgeQuestLogTab.progress: '- Watered the south bed.',
  ForgeQuestLogTab.overview: '# Garden quest',
  ForgeQuestLogTab.notes: 'Ask about the north bed.',
  ForgeQuestLogTab.refresh: 'the herbs need repotting',
  ForgeQuestLogTab.docUpdate: '| overview | the beds |',
  ForgeQuestLogTab.deferred: '- Fix the hose reel.',
  ForgeQuestLogTab.decisions: '**Decided:** raised.',
  ForgeQuestLogTab.currentPrompt: 'Keep its children.',
};

void main() {
  setUpAll(() async {
    await loadTomGoldenFonts();
    useTomTestlogComparator(
      'test/goldens/wonetesta20_quest_view_goldens_test.dart',
    );
  });

  for (final brightness in Brightness.values) {
    final dark = brightness == Brightness.dark;
    final suffix = dark ? '_dark' : '';
    _case(
      'WONETESTA20-G${dark ? 2 : 1}',
      'MD Trail: the default session\'s live trail rendered '
          '(${brightness.name})',
      (tester) async {
        await _boot(tester, brightness: brightness);
        expect(find.byKey(const Key('tom-markdown-rendered')), findsOneWidget);
        expect(
          find.textContaining('Garden plan', findRichText: true),
          findsWidgets,
        );
        await _shot(tester, 'md_trail$suffix');
      },
    );

    _case(
      'WONETESTA20-G${dark ? 4 : 3}',
      'Todos: the aggregate over the quest folder (${brightness.name})',
      (tester) async {
        await _boot(tester, brightness: brightness);
        await _tab(tester, ForgeQuestLogTab.todos);
        expect(
          find.textContaining('Order compost for the raised beds'),
          findsWidgets,
        );
        await _shot(tester, 'todos$suffix');
      },
    );
  }

  var n = 5;
  for (final entry in _markers.entries) {
    final tab = entry.key;
    _case('WONETESTA20-G${n++}', '${tab.name}: its file', (tester) async {
      await _boot(tester);
      await _tab(tester, tab);
      if (tab.isSessionScoped) {
        await tester.tap(find.byKey(const Key('forge-quest-session')));
        await settle(tester);
        await tester.tap(find.text('chat').last);
        await _real(tester);
      }
      // The tab reads its file from disk; wait for the text rather than a
      // fixed time, which a loaded machine outlasts.
      await tester.pumpUntilTrue(
        () => _shown(tester).contains(entry.value),
        what: '${tab.name} showing its file',
      );
      expect(_shown(tester), contains(entry.value));
      await _shot(tester, tab.name);
    });
  }

  _case(
    'WONETESTA20-G${n++}',
    'Questions: a missing file said, its sub-tab '
        'kept',
    (tester) async {
      await _boot(tester);
      await _tab(tester, ForgeQuestLogTab.questions);
      expect(
        find.text('questions.garden.md does not exist yet.'),
        findsOneWidget,
      );
      await _shot(tester, 'questions_missing');
    },
  );

  _case('WONETESTA20-G$n', 'the session selector open over the trail', (
    tester,
  ) async {
    await _boot(tester);
    await _tab(tester, ForgeQuestLogTab.trail);
    await tester.tap(find.byKey(const Key('forge-quest-session')));
    await settle(tester);
    expect(find.text('chat'), findsWidgets);
    await _shot(tester, 'sessions');
  });
}
