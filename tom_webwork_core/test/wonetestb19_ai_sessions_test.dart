/// wonetestb19 — D13 §12.8: user-created and quest sessions in core.
///
///  R  the registry: ids made from names, reserved ids refused, rename keeps
///     the id, removing a session hands its gestures back to the built-in,
///     the stored form round-trips and what is not a session is dropped;
///  H  the history pair in the VS Code extension's format;
///  W  a quest session writes its live trail and its history pair into its
///     quest folder, an internal one into the trail directory, and a run
///     kept in memory reaches neither.
library;

import 'package:test/test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';

const _short = Duration(milliseconds: 20);

void _run(
  WebworkAiTrails trails,
  String session,
  String run, {
  String instruction = 'Summarize the plan.',
  List<String> answer = const ['The plan ', 'is short.'],
  bool encrypted = false,
  WebworkAiRunOutcome outcome = WebworkAiRunOutcome.completed,
}) {
  trails
    ..record(
        session,
        const WebworkAiRunStarted(
            task: WebworkAiTask.summarize, transportId: 't'),
        runId: run)
    ..record(
        session,
        WebworkAiUserPrompt(
            instruction: instruction, drawsOnEncryptedDocument: encrypted),
        runId: run);
  for (final text in answer) {
    trails.record(session, WebworkAiTextDelta(text), runId: run);
  }
  trails.record(session, WebworkAiRunEnded(outcome), runId: run);
}

void main() {
  group('WONETESTB19-R the registry', () {
    test('WONETESTB19-R1: ids are made from names, unique, never a reserved '
        'id, and match §12.1 [1019]', () {
      expect(webworkAiSessionIdFor('Research notes'), 'research-notes');
      expect(webworkAiSessionIdFor('42 things'), 's-42-things');
      expect(webworkAiSessionIdFor('Default'), 'default-2');
      expect(webworkAiSessionIdFor('Anthropic'), 'anthropic-2');
      expect(webworkAiSessionIdFor('a', taken: {'a', 'a-2'}), 'a-3');
      final long = webworkAiSessionIdFor('x' * 60, taken: {'x' * 32});
      expect(long.length, lessThanOrEqualTo(32));
      for (final id in ['research-notes', 's-42-things', long]) {
        expect(webworkIsAiSessionId(id), isTrue, reason: id);
      }
    });

    test('WONETESTB19-R2: create, rename, choose and remove [1019]', () async {
      final registry = WebworkAiSessionRegistry();
      final written = <List<Object?>>[];
      registry.persist = (s) async {
        written.add(s);
        return true;
      };
      expect(registry.sessions.map((s) => s.id), ['default', 'chat']);

      final notes = await registry.create('Notes');
      final quest = await registry.create('Garden', questFolder: '/w/garden');
      expect(notes.kind, WebworkAiSessionKind.internal);
      expect(quest.kind, WebworkAiSessionKind.quest);
      expect(quest.questFolder, '/w/garden');
      expect(registry.sessions.map((s) => s.id),
          ['default', 'chat', 'notes', 'garden']);
      expect(() => registry.create('Again', questFolder: '/w/garden'),
          throwsA(isA<WebworkAiSessionException>()));
      expect(() => registry.create('  '),
          throwsA(isA<WebworkAiSessionException>()));

      registry
        ..useForActions('notes')
        ..useForAgent('garden');
      expect(registry.sessionFor(WebworkAiTask.summarize), 'notes');
      expect(registry.sessionFor(WebworkAiTask.agent), 'garden');

      await registry.rename('notes', 'Reading notes');
      expect(registry.byId('notes')!.name, 'Reading notes');

      await registry.remove('notes');
      await registry.remove('default');
      expect(registry.byId('notes'), isNull);
      expect(registry.byId('default'), isNotNull,
          reason: 'a built-in session cannot be removed');
      expect(registry.actionSession, 'default');
      expect(registry.agentSession, 'garden');
      expect(written.last, [
        {'id': 'garden', 'name': 'Garden', 'kind': 'quest', 'folder': '/w/garden'},
      ]);
    });

    test('WONETESTB19-R3: the stored form is adopted without a write; what is '
        'not a session is dropped [1019]', () {
      final registry = WebworkAiSessionRegistry();
      var writes = 0;
      registry.persist = (_) async {
        writes++;
        return true;
      };
      registry.adopt([
        {'id': 'notes', 'name': 'Notes', 'kind': 'internal'},
        {'id': 'garden', 'name': 'Garden', 'kind': 'quest', 'folder': '/g'},
        {'id': 'chat', 'name': 'x', 'kind': 'internal'},
        {'id': 'Bad Id', 'name': 'x', 'kind': 'internal'},
        {'id': 'q', 'name': 'x', 'kind': 'quest'},
        'nonsense',
      ]);
      expect(registry.sessions.map((s) => s.id),
          ['default', 'chat', 'notes', 'garden']);
      expect(writes, 0);
    });
  });

  group('WONETESTB19-H the history pair', () {
    test('WONETESTB19-H1: entries are prepended newest first, numbered on, '
        'in the extension\'s shape [1019]', () {
      final at = DateTime.utc(2026, 10, 19, 9, 5, 7, 42);
      var prompts = webworkSummaryTrailPrepend('',
          kind: WebworkSummaryTrailKind.prompt,
          requestId: 'r1',
          at: at,
          body: 'First.');
      prompts = webworkSummaryTrailPrepend(prompts,
          kind: WebworkSummaryTrailKind.prompt,
          requestId: 'r2',
          at: at,
          body: 'Second.');
      expect(
        prompts,
        '=== PROMPT r2 2026-10-19T09:05:07.042Z 2 ===\n\nSecond.\n\n'
        'TEMPLATE: (none)\nANSWER-WRAPPER: no\n\n'
        '=== PROMPT r1 2026-10-19T09:05:07.042Z 1 ===\n\nFirst.\n\n'
        'TEMPLATE: (none)\nANSWER-WRAPPER: no\n\n',
      );
      final answers = webworkSummaryTrailPrepend('',
          kind: WebworkSummaryTrailKind.answer,
          requestId: 'r1',
          at: at,
          body: 'Done.');
      expect(answers,
          '=== ANSWER r1 2026-10-19T09:05:07.042Z 1 ===\n\nDone.\n\n');
      expect(
          webworkSummaryTrailFileName('garden', 'notes',
              WebworkSummaryTrailKind.answer),
          'garden.notes.answers.md');
    });

    test('WONETESTB19-H2: past the bound the oldest entry goes [1019]', () {
      var text = '';
      for (var i = 1; i <= 4; i++) {
        text = webworkSummaryTrailPrepend(text,
            kind: WebworkSummaryTrailKind.answer,
            requestId: 'r$i',
            at: DateTime.utc(2026),
            body: 'A$i',
            maxEntries: 3);
      }
      expect('=== ANSWER'.allMatches(text), hasLength(3));
      expect(text, isNot(contains('r1 ')));
      expect(text, startsWith('=== ANSWER r4 '));
    });
  });

  group('WONETESTB19-W the writer', () {
    test('WONETESTB19-W1: a quest session writes into its quest folder, an '
        'internal one into the trail directory [1019]', () async {
      final trails = WebworkAiTrails();
      final trailDir = TomMemoryBundleMedium();
      final quest = TomMemoryBundleMedium();
      final writer = WebworkAiTrailFileWriter(
        trails: trails,
        medium: trailDir,
        directory: '/trails',
        reason: 'set in settings',
        coalesce: _short,
      )..questTargetFor = (session) => session == 'garden'
          ? WebworkAiQuestTarget(folder: '/w/quests/garden', medium: quest)
          : null;

      _run(trails, 'garden', 'r1');
      _run(trails, 'notes', 'r1', instruction: 'Elsewhere.');
      await writer.flush();

      expect(writer.fileFor('garden'), '/w/quests/garden/live-trail.garden.md');
      expect(writer.fileFor('notes'), '/trails/live-trail.notes.md');
      expect(await quest.readString('live-trail.garden.md'),
          contains('> User: Summarize the plan.'));
      expect(await trailDir.readString('live-trail.notes.md'),
          contains('Elsewhere.'));
      expect(await trailDir.exists('live-trail.garden.md'), isFalse);

      final prompts =
          await quest.readString('history/garden.garden.prompts.md');
      final answers =
          await quest.readString('history/garden.garden.answers.md');
      expect(prompts, startsWith('=== PROMPT r1 '));
      expect(prompts, contains('\n\nSummarize the plan.\n\n'));
      expect(answers, startsWith('=== ANSWER r1 '));
      expect(answers, contains('\n\nThe plan is short.\n\n'));
      expect(await trailDir.exists('history/garden.notes.prompts.md'), isFalse,
          reason: 'an internal session writes no history pair');
      await writer.dispose();
    });

    test('WONETESTB19-W2: a second run is prepended; a cancelled run says '
        'so [1019]', () async {
      final trails = WebworkAiTrails();
      final quest = TomMemoryBundleMedium();
      final writer = WebworkAiTrailFileWriter(
        trails: trails,
        medium: TomMemoryBundleMedium(),
        directory: '/trails',
        reason: 'r',
        coalesce: _short,
      )..questTargetFor = (_) =>
          WebworkAiQuestTarget(folder: '/q/garden', medium: quest);
      _run(trails, 'garden', 'r1');
      await writer.flush();
      _run(trails, 'garden', 'r2',
          answer: const [], outcome: WebworkAiRunOutcome.cancelled);
      await writer.flush();
      final answers =
          await quest.readString('history/garden.garden.answers.md');
      expect(answers, startsWith('=== ANSWER r2 '));
      expect(answers, contains(' 2 ===\n\nThe run was cancelled.\n\n'));
      expect(answers, contains('=== ANSWER r1 '));
      await writer.dispose();
    });

    test('WONETESTB19-W3: a run drawing on an encrypted document reaches '
        'neither file until the session is kept on disk [1019]', () async {
      final trails = WebworkAiTrails();
      final quest = TomMemoryBundleMedium();
      final writer = WebworkAiTrailFileWriter(
        trails: trails,
        medium: TomMemoryBundleMedium(),
        directory: '/trails',
        reason: 'r',
        coalesce: _short,
      )..questTargetFor = (_) =>
          WebworkAiQuestTarget(folder: '/q/garden', medium: quest);
      _run(trails, 'garden', 'r1', encrypted: true);
      await writer.flush();
      expect(await quest.exists('history/garden.garden.prompts.md'), isFalse);
      expect(await quest.exists('live-trail.garden.md'), isFalse);

      await writer.keepOnDisk('garden');
      await writer.flush();
      expect(await quest.readString('history/garden.garden.prompts.md'),
          startsWith('=== PROMPT r1 '));
      expect(await quest.exists('live-trail.garden.md'), isTrue);
      await writer.dispose();
    });
  });

  test('WONETESTB19-D1: the device key round-trips through the device file '
      'and an empty list removes it [1019]', () async {
    final remote = MemoryRemote();
    const locator = 'mem:/device/device.webwork.yaml';
    final device =
        TomDeviceSettings(locator: locator, storage: MemoryStorage(remote));
    await device.load();
    device.aiSessions = [
      {'id': 'notes', 'name': 'Notes', 'kind': 'internal'},
    ];
    await device.save();
    final reread =
        TomDeviceSettings(locator: locator, storage: MemoryStorage(remote));
    await reread.load();
    expect(reread.aiSessions!.single, {
      'id': 'notes',
      'name': 'Notes',
      'kind': 'internal',
    });
    reread.aiSessions = const [];
    expect(reread.keys, isNot(contains(WebworkDeviceKeys.aiSessionsKey)));
  });
}
