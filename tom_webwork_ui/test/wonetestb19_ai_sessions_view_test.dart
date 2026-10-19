/// wonetestb19 — D13 §12.8 in the trail view: a session is created there, as
/// an internal one or bound to a quest folder; its tab's menu says which
/// gestures run in it and renames or removes it; a built-in session can be
/// neither renamed nor removed, and a running one cannot be removed.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

Widget _view(WebworkAiTrailController controller) => MaterialApp(
      home: Scaffold(body: WebworkAiTrailView(controller: controller)),
    );

WebworkAiTrailController _controller({List<String>? questFolders}) {
  final controller = WebworkAiTrailController(trails: WebworkAiTrails());
  if (questFolders != null) {
    controller.questFolders = () async => questFolders;
  }
  return controller;
}

Future<void> _create(WidgetTester tester, String name,
    {String? questFolder}) async {
  await tester.tap(find.byKey(const Key('webwork-ai-trail-new-session')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('webwork-ai-session-name')), name);
  await tester.pump();
  if (questFolder != null) {
    await tester.tap(find.byKey(const Key('webwork-ai-session-kind-quest')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-ai-session-quest-folder')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(questFolder).last);
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(const Key('webwork-ai-session-create')));
  await tester.pumpAndSettle();
}

Future<void> _menu(WidgetTester tester, String id, String item) async {
  await tester.tap(find.byKey(Key('webwork-ai-trail-tab-menu-$id')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key(item)));
  await tester.pumpAndSettle();
}

/// Frames enough for a menu to open or close where a running session's
/// spinner means the tree never settles.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('WONETESTB19-V1: an internal session is created from the trail '
      'view and its tab is shown and selected [1019]', (tester) async {
    final c = _controller();
    addTearDown(c.dispose);
    await tester.pumpWidget(_view(c));
    await _create(tester, 'Research notes');

    final session = c.registry.byId('research-notes')!;
    expect(session.kind, WebworkAiSessionKind.internal);
    expect(find.byKey(const Key('webwork-ai-trail-tab-research-notes')),
        findsOneWidget);
    expect(find.text('Research notes'), findsOneWidget);
    expect(c.selected, 'research-notes');
  });

  testWidgets('WONETESTB19-V2: a quest session is bound to a folder chosen '
      'from those offered; without a source the quest kind is off [1019]',
      (tester) async {
    final c = _controller(questFolders: ['/w/quests/garden']);
    addTearDown(c.dispose);
    await tester.pumpWidget(_view(c));
    await _create(tester, 'Garden', questFolder: '/w/quests/garden');
    final session = c.registry.byId('garden')!;
    expect(session.kind, WebworkAiSessionKind.quest);
    expect(session.questFolder, '/w/quests/garden');

    final none = _controller();
    addTearDown(none.dispose);
    await tester.pumpWidget(_view(none));
    await tester.tap(find.byKey(const Key('webwork-ai-trail-new-session')));
    await tester.pumpAndSettle();
    final quest = tester.widget<RadioListTile<bool>>(
        find.byKey(const Key('webwork-ai-session-kind-quest')));
    expect(quest.enabled, isFalse);
  });

  testWidgets('WONETESTB19-V3: the tab menu chooses the session for actions '
      'and the agent, renames and removes [1019]', (tester) async {
    final c = _controller();
    addTearDown(c.dispose);
    await tester.pumpWidget(_view(c));
    await _create(tester, 'Notes');

    await _menu(tester, 'notes', 'webwork-ai-trail-session-actions');
    expect(c.registry.actionSession, 'notes');
    await _menu(tester, 'notes', 'webwork-ai-trail-session-agent');
    expect(c.registry.agentSession, 'notes');

    await _menu(tester, 'notes', 'webwork-ai-trail-session-rename');
    await tester.enterText(
        find.byKey(const Key('webwork-ai-session-name')), 'Reading');
    await tester.tap(find.byKey(const Key('webwork-ai-session-ok')));
    await tester.pumpAndSettle();
    expect(find.text('Reading'), findsOneWidget);
    expect(c.registry.byId('notes')!.name, 'Reading');

    await _menu(tester, 'notes', 'webwork-ai-trail-session-remove');
    expect(c.registry.byId('notes'), isNull);
    expect(find.byKey(const Key('webwork-ai-trail-tab-notes')), findsNothing);
    expect(c.registry.actionSession, 'default');
    expect(c.registry.agentSession, 'chat');
  });

  testWidgets('WONETESTB19-V4: a built-in session\'s menu offers no rename or '
      'remove, and a running session is not removed [1019]', (tester) async {
    final c = _controller();
    addTearDown(c.dispose);
    c.trails!.record('default',
        const WebworkAiRunStarted(
            task: WebworkAiTask.summarize, transportId: 't'),
        runId: 'r1');
    await tester.pumpWidget(_view(c));
    await _frames(tester);
    await tester.tap(find.byKey(const Key('webwork-ai-trail-tab-menu-default')));
    await _frames(tester);
    expect(find.byKey(const Key('webwork-ai-trail-session-actions')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-ai-trail-session-rename')),
        findsNothing);
    expect(find.byKey(const Key('webwork-ai-trail-session-remove')),
        findsNothing);
    await tester.tapAt(Offset.zero);
    await _frames(tester);

    await c.createSession('Busy');
    c.trails!.record('busy',
        const WebworkAiRunStarted(
            task: WebworkAiTask.summarize, transportId: 't'),
        runId: 'r1');
    await expectLater(c.removeSession('busy'),
        throwsA(isA<WebworkAiSessionException>()));
    expect(c.registry.byId('busy'), isNotNull);
  });
}
