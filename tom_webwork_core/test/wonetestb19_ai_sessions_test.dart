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

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_core_storage/testing.dart';
import 'package:tom_llm/tom_llm.dart';

const _short = Duration(milliseconds: 20);

void _run(
  LlmTrails trails,
  String session,
  String run, {
  String instruction = 'Summarize the plan.',
  List<String> answer = const ['The plan ', 'is short.'],
  bool encrypted = false,
  LlmRunOutcome outcome = LlmRunOutcome.completed,
}) {
  trails
    ..record(
      session,
      const LlmRunStarted(purpose: 'summarize', providerId: 't'),
      runId: run,
    )
    ..record(
      session,
      LlmUserPrompt(
        instruction: instruction,
        drawsOnEncryptedDocument: encrypted,
      ),
      runId: run,
    );
  for (final text in answer) {
    trails.record(session, LlmTextDelta(text), runId: run);
  }
  trails.record(session, LlmRunEnded(outcome, report: _report, failure: _failure), runId: run);
}

void main() {
  group('WONETESTB19-R the registry', () {
    test('WONETESTB19-R1: ids are made from names, unique, never a reserved '
        'id, and match §12.1 [1019]', () {
      expect(llmSessionIdFor('Research notes'), 'research-notes');
      expect(llmSessionIdFor('42 things'), 's-42-things');
      expect(llmSessionIdFor('Default'), 'default-2');
      expect(llmSessionIdFor('Anthropic'), 'anthropic-2');
      expect(llmSessionIdFor('a', taken: {'a', 'a-2'}), 'a-3');
      final long = llmSessionIdFor('x' * 60, taken: {'x' * 32});
      expect(long.length, lessThanOrEqualTo(32));
      for (final id in ['research-notes', 's-42-things', long]) {
        expect(llmIsSessionId(id), isTrue, reason: id);
      }
    });

    test('WONETESTB19-R2: create, rename, choose and remove [1019]', () async {
      final registry = LlmSessionRegistry();
      final written = <List<Object?>>[];
      registry.persist = (s) async {
        written.add(s);
        return true;
      };
      expect(registry.sessions.map((s) => s.id), ['default', 'chat']);

      final notes = await registry.create('Notes');
      final quest = await registry.create('Garden', questFolder: '/w/garden');
      expect(notes.kind, LlmSessionKind.internal);
      expect(quest.kind, LlmSessionKind.quest);
      expect(quest.questFolder, '/w/garden');
      expect(registry.sessions.map((s) => s.id), [
        'default',
        'chat',
        'notes',
        'garden',
      ]);
      expect(
        () => registry.create('Again', questFolder: '/w/garden'),
        throwsA(isA<LlmSessionException>()),
      );
      expect(() => registry.create('  '), throwsA(isA<LlmSessionException>()));

      registry
        ..useForActions('notes')
        ..useForAgent('garden');
      expect(registry.sessionFor(WebworkAiTask.summarize.name), 'notes');
      expect(registry.sessionFor(WebworkAiTask.agent.name), 'garden');

      await registry.rename('notes', 'Reading notes');
      expect(registry.byId('notes')!.name, 'Reading notes');

      await registry.remove('notes');
      await registry.remove('default');
      expect(registry.byId('notes'), isNull);
      expect(
        registry.byId('default'),
        isNotNull,
        reason: 'a built-in session cannot be removed',
      );
      expect(registry.actionSession, 'default');
      expect(registry.agentSession, 'garden');
      expect(written.last, [
        {
          'id': 'garden',
          'name': 'Garden',
          'kind': 'quest',
          'folder': '/w/garden',
        },
      ]);
    });

    test('WONETESTB19-R3: the stored form is adopted without a write; what is '
        'not a session is dropped [1019]', () {
      final registry = LlmSessionRegistry();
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
      expect(registry.sessions.map((s) => s.id), [
        'default',
        'chat',
        'notes',
        'garden',
      ]);
      expect(writes, 0);
    });
  });

  group('WONETESTB19-H the history pair', () {
    test('WONETESTB19-H1: entries are prepended newest first, numbered on, '
        'in the extension\'s shape [1019]', () {
      final at = DateTime.utc(2026, 10, 19, 9, 5, 7, 42);
      var prompts = llmSummaryTrailPrepend(
        '',
        kind: LlmSummaryTrailKind.prompt,
        requestId: 'r1',
        at: at,
        body: 'First.',
      );
      prompts = llmSummaryTrailPrepend(
        prompts,
        kind: LlmSummaryTrailKind.prompt,
        requestId: 'r2',
        at: at,
        body: 'Second.',
      );
      expect(
        prompts,
        '=== PROMPT r2 2026-10-19T09:05:07.042Z 2 ===\n\nSecond.\n\n'
        'TEMPLATE: (none)\nANSWER-WRAPPER: no\n\n'
        '=== PROMPT r1 2026-10-19T09:05:07.042Z 1 ===\n\nFirst.\n\n'
        'TEMPLATE: (none)\nANSWER-WRAPPER: no\n\n',
      );
      final answers = llmSummaryTrailPrepend(
        '',
        kind: LlmSummaryTrailKind.answer,
        requestId: 'r1',
        at: at,
        body: 'Done.',
      );
      expect(
        answers,
        '=== ANSWER r1 2026-10-19T09:05:07.042Z 1 ===\n\nDone.\n\n',
      );
      expect(
        llmSummaryTrailFileName('garden', 'notes', LlmSummaryTrailKind.answer),
        'garden.notes.answers.md',
      );
    });

    test('WONETESTB19-H2: past the bound the oldest entry goes [1019]', () {
      var text = '';
      for (var i = 1; i <= 4; i++) {
        text = llmSummaryTrailPrepend(
          text,
          kind: LlmSummaryTrailKind.answer,
          requestId: 'r$i',
          at: DateTime.utc(2026),
          body: 'A$i',
          maxEntries: 3,
        );
      }
      expect('=== ANSWER'.allMatches(text), hasLength(3));
      expect(text, isNot(contains('r1 ')));
      expect(text, startsWith('=== ANSWER r4 '));
    });
  });

  group('WONETESTB19-W the writer', () {
    test('WONETESTB19-W1: a quest session writes into its quest folder, an '
        'internal one into the trail directory [1019]', () async {
      final trails = LlmTrails();
      final trailDir = TomMemoryBundleMedium();
      final quest = TomMemoryBundleMedium();
      final writer =
          LlmTrailFileWriter(
              trails: trails,
              medium: WebworkBundleTrailMedium(trailDir),
              directory: '/trails',
              reason: 'set in settings',
              coalesce: _short,
            )
            ..questTargetFor = (session) => session == 'garden'
                ? LlmQuestTarget(
                    folder: '/w/quests/garden',
                    medium: WebworkBundleTrailMedium(quest),
                  )
                : null;

      _run(trails, 'garden', 'r1');
      _run(trails, 'notes', 'r1', instruction: 'Elsewhere.');
      await writer.flush();

      expect(writer.fileFor('garden'),
          p.join('/w/quests/garden', 'live-trail.garden.md'));
      expect(writer.fileFor('notes'), p.join('/trails', 'live-trail.notes.md'));
      expect(
        await quest.readString('live-trail.garden.md'),
        contains('> User: Summarize the plan.'),
      );
      expect(
        await trailDir.readString('live-trail.notes.md'),
        contains('Elsewhere.'),
      );
      expect(await trailDir.exists('live-trail.garden.md'), isFalse);

      final prompts = await quest.readString(
        'history/garden.garden.prompts.md',
      );
      final answers = await quest.readString(
        'history/garden.garden.answers.md',
      );
      expect(prompts, startsWith('=== PROMPT r1 '));
      expect(prompts, contains('\n\nSummarize the plan.\n\n'));
      expect(answers, startsWith('=== ANSWER r1 '));
      expect(answers, contains('\n\nThe plan is short.\n\n'));
      expect(
        await trailDir.exists('history/garden.notes.prompts.md'),
        isFalse,
        reason: 'an internal session writes no history pair',
      );
      await writer.dispose();
    });

    test('WONETESTB19-W2: a second run is prepended; a cancelled run says '
        'so [1019]', () async {
      final trails = LlmTrails();
      final quest = TomMemoryBundleMedium();
      final writer =
          LlmTrailFileWriter(
              trails: trails,
              medium: WebworkBundleTrailMedium(TomMemoryBundleMedium()),
              directory: '/trails',
              reason: 'r',
              coalesce: _short,
            )
            ..questTargetFor = (_) => LlmQuestTarget(
              folder: '/q/garden',
              medium: WebworkBundleTrailMedium(quest),
            );
      _run(trails, 'garden', 'r1');
      await writer.flush();
      _run(
        trails,
        'garden',
        'r2',
        answer: const [],
        outcome: LlmRunOutcome.cancelled,
      );
      await writer.flush();
      final answers = await quest.readString(
        'history/garden.garden.answers.md',
      );
      expect(answers, startsWith('=== ANSWER r2 '));
      expect(answers, contains(' 2 ===\n\nThe run was cancelled.\n\n'));
      expect(answers, contains('=== ANSWER r1 '));
      await writer.dispose();
    });

    test('WONETESTB19-W3: a run drawing on an encrypted document reaches '
        'neither file until the session is kept on disk [1019]', () async {
      final trails = LlmTrails();
      final quest = TomMemoryBundleMedium();
      final writer =
          LlmTrailFileWriter(
              trails: trails,
              medium: WebworkBundleTrailMedium(TomMemoryBundleMedium()),
              directory: '/trails',
              reason: 'r',
              coalesce: _short,
            )
            ..questTargetFor = (_) => LlmQuestTarget(
              folder: '/q/garden',
              medium: WebworkBundleTrailMedium(quest),
            );
      _run(trails, 'garden', 'r1', encrypted: true);
      await writer.flush();
      expect(await quest.exists('history/garden.garden.prompts.md'), isFalse);
      expect(await quest.exists('live-trail.garden.md'), isFalse);

      await writer.keepOnDisk('garden');
      await writer.flush();
      expect(
        await quest.readString('history/garden.garden.prompts.md'),
        startsWith('=== PROMPT r1 '),
      );
      expect(await quest.exists('live-trail.garden.md'), isTrue);
      await writer.dispose();
    });
  });

  test('WONETESTB19-D1: the device key round-trips through the device file '
      'and an empty list removes it [1019]', () async {
    final remote = TomMemoryRemote();
    const locator = 'mem:/device/device.webwork.yaml';
    final device = TomDeviceSettings(
      locator: locator,
      storage: TomMemoryStorage(remote),
    );
    await device.load();
    device.aiSessions = [
      {'id': 'notes', 'name': 'Notes', 'kind': 'internal'},
    ];
    await device.save();
    final reread = TomDeviceSettings(
      locator: locator,
      storage: TomMemoryStorage(remote),
    );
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

const _report = LlmCallReport(
  providerId: 'fake',
  modelId: '',
  anchorHash: '',
  promptHash: '',
  tokensIn: 0,
  tokensOut: 0,
  retries: 0,
  wallClockMs: 0,
);

const _failure = LlmFailure(classCode: 'failed', message: 'The run failed.');
