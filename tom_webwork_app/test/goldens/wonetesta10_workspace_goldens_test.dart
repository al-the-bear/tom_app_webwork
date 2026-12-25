/// wonetesta10 — golden shots of the D36 Workspace area: a folder tree under
/// each of the three built-in presets, the hidden-entries list, and a file
/// opened from the tree in a tab.
///
/// The shell is the real desktop root, `WebworkApp`, with the Workspace host
/// it registers; the root folder is a fixture tree written at a fixed path
/// under `testlog/`, so the paths and counts in a picture are the same on
/// every run. Every case asserts what the area shows before it compares
/// pixels. Run with the other goldens: `flutter test --tags golden
/// test/goldens`.
@Tags(['golden'])
@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_file_session/tom_file_session.dart' show ForgeBuiltInPresets;
import 'package:tom_ui_testing/tom_ui_testing.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';
import 'package:tom_core_agentic/agent_sdk.dart';

import '../ui_flows/support/ui_flow.dart' show FakeAiTransport, settle;
import 'support/golden_harness.dart';

/// Relative to the package, so no shot names this machine (wonetestb20/b21).
final String _testlog = 'testlog';
final Directory _data = Directory('$_testlog/workspace_goldens_data');

/// The root the shots show. Its parent is fixed, so the header's path is.
final Directory _root = Directory('$_testlog/workspace_goldens_root/notes');

final GlobalKey _boundary = GlobalKey();

/// A small second brain: a quest-shaped folder with its todo siblings and
/// history, Markdown notes, a `.env`, a gitignored build output, a hidden
/// folder and a Webwork document.
const Map<String, String> _files = {
  '.gitignore': 'build/\n*.log\n',
  '.git/HEAD': 'ref: refs/heads/main\n',
  '.hidden/settings.yaml': 'a: 1\n',
  'README.md': '# Notes\n',
  'journal.webwork/webwork.yaml': 'webwork:\n  version: "1.0"\n',
  'build/out.txt': 'built\n',
  'run.log': 'log\n',
  'scripts/sync.sh': 'echo sync\n',
  'scripts/data.bin': 'BINARY',
  'garden/overview.garden.md': '# Garden\n',
  'garden/quest-notes.garden.md': 'notes\n',
  'garden/progress.garden.md': '## 2026-10-11\n',
  'garden/todos.garden.todo.yaml': 'todos: []\n',
  'garden/todos-archived.garden.todo.yaml': 'todos: []\n',
  'garden/todos-deleted.garden.todo.yaml': 'todos: []\n',
  'garden/session-todo.mbp.garden.todo.yaml': 'todos: []\n',
  'garden/live-trail.md': '# trail\n',
  'garden/history/garden.anthropic.prompts.md': 'old\n',
  'garden/.env': 'TOKEN=secret\n',
  'garden/plants.yaml': 'roses: 3\n',
  'garden/photo.png': 'PNG',
};

/// Writes the fixture, and removes it when the case ends: its todo files are
/// real `*.todo.yaml` names, which the workspace's todo checks would
/// otherwise find lying in `testlog/` and report as stray.
void _writeTree() {
  final parent = _root.parent;
  if (parent.existsSync()) parent.deleteSync(recursive: true);
  addTearDown(() {
    if (parent.existsSync()) parent.deleteSync(recursive: true);
  });
  for (final e in _files.entries) {
    final f = File('${_root.path}/${e.key}')..createSync(recursive: true);
    if (e.key.endsWith('.bin') || e.key.endsWith('.png')) {
      f.writeAsBytesSync([...e.value.codeUnits, 0, 1, 2]);
    } else {
      f.writeAsStringSync(e.value);
    }
  }
}

/// The real IO the browser does completes only across these cycles.
Future<void> _real(WidgetTester tester, [Future<void> Function()? work]) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() async {
      if (i == 0) await work?.call();
      await Future<void>.delayed(const Duration(milliseconds: 40));
    });
    await settle(tester);
  }
}

Future<(WebworkAppState, WebworkWorkspaceBrowser)> _boot(
  WidgetTester tester, {
  required String preset,
}) async {
  _writeTree();
  if (_data.existsSync()) _data.deleteSync(recursive: true);
  _data.createSync(recursive: true);
  tester.view.physicalSize = goldenDesktopSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: WebworkApp(
        dataDirectory: _data.path,
        auditLog: AgentMemoryAuditLog(),
        secrets: TomInMemorySecretStore(),
        // The stand-in transport's state is the test's, so its sessions run here.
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
  await _real(tester, () async {
    await browser.addRoot(_root.path);
    await browser.selectPreset(preset);
  });
  for (final folder in ['garden', 'scripts']) {
    if ((browser.model?.children[''] ?? const []).any(
      (n) => n.path == folder,
    )) {
      browser.toggle(folder);
    }
  }
  await tester.tap(find.byKey(TomAreaLayout.leftTabKey(WebworkAreaIds.workspaceTab)));
  await _real(tester);
  return (app, browser);
}

Future<void> _shot(WidgetTester tester, String name) async {
  await settle(tester);
  expect(tester.takeException(), isNull);
  await expectTomGolden(
    tester,
    find.byKey(_boundary),
    'macos/workspace_$name.png',
  );
}

bool _row(String path) =>
    find.byKey(Key('webwork-workspace-row-$path')).evaluate().isNotEmpty;

void _case(
  String id,
  String description,
  Future<void> Function(WidgetTester) body,
) => testWidgets('$id: $description [1011]', (tester) async {
  if (tomGoldenSkipReason case final reason?) {
    markTestSkipped(reason);
    return;
  }
  await body(tester);
}, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

/// The [T] at or below [finder]: a key on a Tom component names the
/// component, the Flutter widget it draws is below it.
T _under<T extends Widget>(WidgetTester tester, Finder finder) =>
    tester.widget<T>(
      find
          .descendant(
            of: finder,
            matching: find.byWidgetPredicate((w) => w is T),
            matchRoot: true,
          )
          .first,
    );

void main() {
  setUpAll(() async {
    await loadTomGoldenFonts();
    useTomTestlogComparator(
      'test/goldens/wonetesta10_workspace_goldens_test.dart',
    );
  });

  _case(
    'WONETESTA10-G1',
    'All files: everything but hidden and gitignored '
        'entries, the todo siblings shown and badged',
    (tester) async {
      await _boot(tester, preset: ForgeBuiltInPresets.allFilesId);
      expect(_row('garden/todos-archived.garden.todo.yaml'), isTrue);
      expect(_row('scripts/data.bin'), isTrue);
      expect(_row('build'), isFalse);
      expect(_row('.hidden'), isFalse);
      expect(find.byKey(const Key('webwork-workspace-hidden')), findsOneWidget);
      await _shot(tester, 'all_files');
    },
  );

  _case('WONETESTA10-G2', 'Text files: binaries and images gone, text kept', (
    tester,
  ) async {
    await _boot(tester, preset: ForgeBuiltInPresets.textFilesId);
    expect(_row('scripts/sync.sh'), isTrue);
    expect(_row('scripts/data.bin'), isFalse);
    expect(_row('garden/photo.png'), isFalse);
    await _shot(tester, 'text_files');
  });

  _case(
    'WONETESTA10-G3',
    'Tom quest folder: quest documents, todo files and '
        'YAML, with siblings and history hidden',
    (tester) async {
      await _boot(tester, preset: ForgeBuiltInPresets.questFolderId);
      expect(_row('garden/overview.garden.md'), isTrue);
      expect(_row('garden/todos.garden.todo.yaml'), isTrue);
      expect(_row('garden/session-todo.mbp.garden.todo.yaml'), isTrue);
      expect(_row('garden/todos-archived.garden.todo.yaml'), isFalse);
      expect(_row('garden/history'), isFalse);
      expect(_row('scripts'), isFalse);
      await _shot(tester, 'quest_folder');
    },
  );

  _case('WONETESTA10-G4', 'the list of hidden entries, each with its reason', (
    tester,
  ) async {
    await _boot(tester, preset: ForgeBuiltInPresets.questFolderId);
    await tester.tap(find.byKey(const Key('webwork-workspace-hidden')));
    await _real(tester);
    expect(
      find.byKey(const Key('webwork-workspace-hidden-list')),
      findsOneWidget,
    );
    await _shot(tester, 'hidden_list');
  });

  _case(
    'WONETESTA10-G5',
    'a plain text file opened from the tree, in the '
        'text editor with its format named',
    (tester) async {
      final (app, _) = await _boot(tester, preset: ForgeBuiltInPresets.allFilesId);
      await tester.tap(
        find.byKey(const Key('webwork-workspace-row-scripts/sync.sh')),
      );
      await _real(tester);
      expect(app.workspace.activeItem, isA<WebworkFileTab>());
      expect(find.byKey(const Key('tom-text-editor')), findsOneWidget);
      expect(
        _under<Text>(tester, find.byKey(const Key('tom-text-format'))).data,
        'UTF-8 · LF',
      );
      await _shot(tester, 'file_tab');
    },
  );
}
