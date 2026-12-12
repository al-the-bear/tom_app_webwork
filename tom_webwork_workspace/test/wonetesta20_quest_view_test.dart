/// wonetesta20 — D36 §11: the quest view over a synthetic quest folder — the
/// @WS Logs sub-tabs in their order, each showing its file; the session
/// selector over per-session files and the extension's single-file shape;
/// Current Prompt in the trail bucket; the newest 256 KiB from the end a file
/// grows at; a missing file said, not hidden; Open file; a change seen.
@Timeout(Duration(seconds: 120))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_file_system/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

/// The synthetic workspace: a quest folder and its trail bucket, laid out as
/// the workspace lays them out — `quests/<q>/` and `trail/anthropic/<q>/`.
const Map<String, String> _files = {
  'quests/demo/overview.demo.md': '# Demo overview\n',
  'quests/demo/progress.demo.md': '## 2026-10-12\n\n- progress line\n',
  'quests/demo/quest-notes.demo.md': 'the user notes\n',
  'quests/demo/quest_refresh.demo.md': '# Refresh\n',
  'quests/demo/quest_documentation_update.demo.md': '# Doc update\n',
  'quests/demo/deferred.demo.md': '- deferred step\n',
  'quests/demo/decisions.demo.md': '## decided\n',
  'quests/demo/live-trail.default.md':
      '<!-- tom-ai live-trail -->\n\n## 🚀 PROMPT 20261012_140000 [t / summarize]\n\n> User: default run\n',
  'quests/demo/live-trail.chat.md':
      '<!-- tom-ai live-trail -->\n\n## 🚀 PROMPT 20261012_140100 [t / agent]\n\n> User: chat run\n',
  'quests/demo/live-trail.review.md':
      '<!-- tom-ai live-trail -->\n\n## 🚀 PROMPT 20261012_140200 [t / agent]\n\n> User: review run\n',
  'quests/demo/live-trail.md':
      '<!-- tom-ai live-trail -->\n\n## 🚀 PROMPT 20261012_140300 [anthropic / x]\n\n> User: extension run\n',
  'quests/demo/history/demo.chat.prompts.md': 'chat prompts\n',
  'quests/demo/history/demo.anthropic.prompts.md': 'extension prompts\n',
  'quests/demo/history/demo.anthropic.answers.md': 'extension answers\n',
  'quests/demo/todos.demo.todo.yaml': '''
quest: demo
todos:
  - id: qv1_ajlu-first
    title: Read the quest view
    description: A todo the aggregate lists.
    status: not-started
''',
  'trail/anthropic/demo/current_prompt.chat.literal.md': 'the literal prompt\n',
};

Directory _write() {
  final base = Directory(p.join(
      Directory.current.path, 'testlog', 'wonetesta20_quest_view', 'ws'));
  if (base.existsSync()) base.deleteSync(recursive: true);
  for (final e in _files.entries) {
    File(p.joinAll([base.path, ...e.key.split('/')]))
      ..createSync(recursive: true)
      ..writeAsStringSync(e.value);
  }
  return base;
}

WebworkAppState _state() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
  );
}

Future<void> _real(WidgetTester tester, [Future<void> Function()? work]) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump();
    await tester.runAsync(() async {
      if (i == 0) await work?.call();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
  }
  await tester.pump();
}

void main() {
  late Directory ws;
  setUp(() => ws = _write());
  tearDown(() {
    if (ws.existsSync()) ws.parent.deleteSync(recursive: true);
  });

  group('the catalogue', () {
    test('WONETESTA20-C1: the @WS Logs sub-tabs in their order, plus Todos, '
        'each at the end its file grows at [1012]', () {
      expect([for (final t in WebworkQuestLogTab.values) t.label], [
        'MD Trail', 'Trail', 'Prompts', 'Answers', 'Progress', 'Overview',
        'Notes', 'Refresh', 'DocUpdate', 'Deferred', 'Questions', 'Decisions',
        'Current Prompt', 'Todos',
      ]);
      expect([
        for (final t in WebworkQuestLogTab.values)
          if (t.newestAtEnd) t.name,
      ], ['mdTrail', 'trail', 'deferred', 'questions', 'decisions']);
      expect([
        for (final t in WebworkQuestLogTab.values)
          if (t.isSessionScoped) t.name,
      ], ['mdTrail', 'trail', 'prompts', 'answers']);
    });

    test('WONETESTA20-C2: every file is relative to the quest folder; the '
        'extension session reads its single-file shape; Current Prompt reads '
        'the bucket [1012]', () {
      // A quest folder of this host: the files are joined with its separator.
      final w = p.join(p.separator, 'w');
      final q = p.join(w, 'quests', 'demo');
      String f(WebworkQuestLogTab t,
              {String session = 'default',
              WebworkCurrentPromptVariant? variant}) =>
          webworkQuestLogFile(q, t,
                  session: session,
                  variant: variant ?? webworkCurrentPromptVariants.first)!
              .path;
      expect(f(WebworkQuestLogTab.mdTrail), p.join(q, 'live-trail.default.md'));
      expect(f(WebworkQuestLogTab.trail, session: 'chat'),
          p.join(q, 'live-trail.chat.md'));
      expect(
          f(WebworkQuestLogTab.trail, session: webworkQuestExtensionSession),
          p.join(q, 'live-trail.md'));
      expect(f(WebworkQuestLogTab.prompts, session: 'chat'),
          p.join(q, 'history', 'demo.chat.prompts.md'));
      expect(
          f(WebworkQuestLogTab.answers, session: webworkQuestExtensionSession),
          p.join(q, 'history', 'demo.anthropic.answers.md'));
      expect(f(WebworkQuestLogTab.progress), p.join(q, 'progress.demo.md'));
      expect(f(WebworkQuestLogTab.notes), p.join(q, 'quest-notes.demo.md'));
      expect(f(WebworkQuestLogTab.refresh), p.join(q, 'quest_refresh.demo.md'));
      expect(f(WebworkQuestLogTab.docUpdate),
          p.join(q, 'quest_documentation_update.demo.md'));
      expect(f(WebworkQuestLogTab.questions), p.join(q, 'questions.demo.md'));
      expect(
          f(WebworkQuestLogTab.currentPrompt,
              variant: const WebworkCurrentPromptVariant(
                  WebworkCurrentPromptSource.queue,
                  WebworkCurrentPromptPart.system)),
          p.join(w, 'trail', 'anthropic', 'demo',
              'current_prompt.queue.system.md'));
      expect(webworkQuestLogFile(q, WebworkQuestLogTab.todos), isNull);
      expect([for (final v in webworkCurrentPromptVariants) v.label], [
        'Chat Literal Prompt', 'Chat User Prompt', 'Chat System Prompt',
        'Queue Literal Prompt', 'Queue User Prompt', 'Queue System Prompt',
      ]);
    });

    test('WONETESTA20-C3: the sessions: chat and default always, others that '
        'have files, then the extension\'s [1012]', () {
      expect(
        webworkQuestSessions('demo',
            folder: ['live-trail.review.md', 'live-trail.md', 'x.md'],
            history: ['demo.planning.answers.md', 'demo.anthropic.prompts.md',
                'other.zzz.prompts.md', 'demo.chat.prompts.md']),
        ['chat', 'default', 'planning', 'review', '(extension)'],
      );
      expect(webworkQuestSessions('demo', folder: [], history: []),
          ['chat', 'default']);
    });
  });

  test('WONETESTA20-R1: a slice is the newest end the file grows at, cut at a '
      'whole line; a missing file is null [1012]', () async {
    final file = File(p.join(ws.path, 'lines.md'))
      ..writeAsStringSync([for (var i = 0; i < 100; i++) 'line $i'].join('\n'));
    final tree = TomLocalFileSystem(ws.path);
    final tail = (await tree.readSlice(tree.uriOf('lines.md'), maxBytes: 40, fromEnd: true))!;
    expect(tail.endsWith('line 99'), isTrue);
    expect(tail.startsWith('line '), isTrue);
    final head = (await tree.readSlice(tree.uriOf('lines.md'), maxBytes: 40, fromEnd: false))!;
    expect(head.startsWith('line 0\n'), isTrue);
    expect(head.endsWith('\n'), isTrue);
    expect(await tree.readSlice(tree.uriOf('lines.md'), maxBytes: 1 << 20, fromEnd: true),
        file.readAsStringSync());
    expect(await tree.readSlice(tree.uriOf('missing.md'), maxBytes: 10, fromEnd: true),
        isNull);
  });

  group('the view', () {
    Future<(WebworkAppState, WebworkWorkspaceBrowser)> open(
        WidgetTester tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = _state();
      addTearDown(state.dispose);
      final browser = WebworkWorkspaceBrowser();
      addTearDown(browser.dispose);
      registerWebworkWorkspace(state, browser: browser);
      await tester.pumpWidget(MaterialApp(
        home: WebworkAppScope(
          state: state,
          child: const Scaffold(body: WebworkShell()),
        ),
      ));
      await _real(tester, () => browser.addRoot(ws.path));
      state.workspace.openView(
          viewId: webworkQuestViewId, root: ws.path, path: 'quests/demo');
      await _real(tester);
      return (state, browser);
    }

    Future<void> tab(WidgetTester tester, WebworkQuestLogTab t) async {
      final strip = find.byKey(Key('webwork-quest-tab-${t.name}'));
      await tester.ensureVisible(strip);
      await tester.pump();
      await tester.tap(strip);
      await _real(tester);
    }

    Future<void> session(WidgetTester tester, String s) async {
      await tester.tap(find.byKey(const Key('webwork-quest-session')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(s).last);
      await _real(tester);
    }

    String shown(WidgetTester tester) {
      final source = find.byKey(const Key('webwork-quest-source'));
      if (source.evaluate().isNotEmpty) {
        return tester.widget<SelectableText>(source).textSpan!.toPlainText();
      }
      return '';
    }

    testWidgets('WONETESTA20-V1: the trail per session, the extension\'s '
        'shape, prompts and answers [1012]', (tester) async {
      await open(tester);
      expect(find.text('Quest: demo'), findsOneWidget);
      // MD Trail, rendered, session default.
      expect(find.textContaining('default run', findRichText: true),
          findsWidgets);

      await tab(tester, WebworkQuestLogTab.trail);
      expect(shown(tester), contains('> User: default run'));
      await tester.tap(find.byKey(const Key('webwork-quest-session')));
      await tester.pumpAndSettle();
      for (final s in ['chat', 'default', 'review', '(extension)']) {
        expect(find.text(s), findsWidgets);
      }
      await tester.tap(find.text('chat').last);
      await _real(tester);
      expect(shown(tester), contains('> User: chat run'));
      await session(tester, '(extension)');
      expect(shown(tester), contains('> User: extension run'));

      await tab(tester, WebworkQuestLogTab.prompts);
      expect(shown(tester), 'extension prompts\n');
      await tab(tester, WebworkQuestLogTab.answers);
      expect(shown(tester), 'extension answers\n');
      await session(tester, 'chat');
      expect(find.text('demo.chat.answers.md does not exist yet.'),
          findsOneWidget);
      await tab(tester, WebworkQuestLogTab.prompts);
      expect(shown(tester), 'chat prompts\n');
    });

    testWidgets('WONETESTA20-V2: every quest document in its sub-tab; a '
        'missing one said; Current Prompt by variant; Todos; Open file '
        '[1012]', (tester) async {
      final (state, _) = await open(tester);
      final expected = {
        WebworkQuestLogTab.progress: '- progress line',
        WebworkQuestLogTab.overview: '# Demo overview',
        WebworkQuestLogTab.notes: 'the user notes',
        WebworkQuestLogTab.refresh: '# Refresh',
        WebworkQuestLogTab.docUpdate: '# Doc update',
        WebworkQuestLogTab.deferred: '- deferred step',
        WebworkQuestLogTab.decisions: '## decided',
      };
      for (final e in expected.entries) {
        await tab(tester, e.key);
        expect(shown(tester), contains(e.value), reason: e.key.name);
      }
      await tab(tester, WebworkQuestLogTab.questions);
      expect(find.text('questions.demo.md does not exist yet.'),
          findsOneWidget);
      // Every sub-tab stays, missing file or not.
      expect(find.byKey(const Key('webwork-quest-tab-todos')), findsOneWidget);

      await tab(tester, WebworkQuestLogTab.currentPrompt);
      expect(shown(tester), 'the literal prompt\n');
      await tester.tap(find.byKey(const Key('webwork-quest-variant')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Queue System Prompt').last);
      await _real(tester);
      expect(find.text('current_prompt.queue.system.md does not exist yet.'),
          findsOneWidget);

      await tab(tester, WebworkQuestLogTab.todos);
      await _real(tester);
      expect(find.textContaining('Read the quest view'), findsWidgets);

      await tab(tester, WebworkQuestLogTab.progress);
      await tester.tap(find.byKey(const Key('webwork-quest-open-file')));
      await _real(tester);
      final active = state.workspace.activeItem;
      expect(active, isA<WebworkFileTab>());
      expect((active as WebworkFileTab).root, ws.path);
      expect(active.path, 'quests/demo/progress.demo.md');
    });

    testWidgets('WONETESTA20-V3: a change on disk is shown; a large file shows '
        'its newest 256 KiB from its growing end [1012]', (tester) async {
      await open(tester);
      await tab(tester, WebworkQuestLogTab.deferred);
      final deferred = File(p.join(ws.path, 'quests/demo/deferred.demo.md'));
      final big = StringBuffer();
      for (var i = 0; big.length < 300 * 1024; i++) {
        big.writeln('- deferred step number $i, with some padding to grow');
      }
      big.writeln('- the newest step');
      deferred.writeAsStringSync(big.toString());
      await tester.pump(const Duration(seconds: 3));
      await _real(tester);
      final text = shown(tester);
      expect(text, endsWith('- the newest step\n'));
      expect(text, startsWith('- deferred step number '));
      expect(text, isNot(contains('number 0,')));
      expect(
          tester
              .widget<Text>(find.byKey(const Key('webwork-quest-file')))
              .data,
          startsWith('deferred.demo.md — the newest 256 KiB of '));
    });

    testWidgets('WONETESTA20-V4: no trail bucket — Current Prompt says so and '
        'stays in its place [1012]', (tester) async {
      Directory(p.join(ws.path, 'trail')).deleteSync(recursive: true);
      await open(tester);
      await tab(tester, WebworkQuestLogTab.currentPrompt);
      expect(find.textContaining('This quest has no trail bucket yet'),
          findsOneWidget);
    });
  });
}
