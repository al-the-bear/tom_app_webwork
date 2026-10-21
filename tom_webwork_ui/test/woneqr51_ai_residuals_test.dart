/// woneqr51 — the D13 residuals that live in the shell.
///
///  * §2.1 / §7: the action dialog shows the completion as it streams, and
///    closing it cancels the request (5).
///  * §4.2 rule 2 / §5.5: a `$ref` into an opted-out document contributes
///    nothing to the request, which lists it as excluded (2, 4).
///  * §5.3: the categorization vocabulary is the folder's, not only the
///    document's (6).
///  * §7: an applied todo-execution answer is one undo unit; a rejected
///    proposal writes nothing (7, 10).
///  * §8: no AI request is ever queued in the offline journal (7).
///  * §9: `ai.semanticSearch` gates the §6 affordance together with the
///    provider (3).
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_testkit/fake_ai_run.dart';
import 'package:tom_core_llm/tom_core_llm.dart';
import 'package:tom_worktracker_core/todo.dart';

import 'support/ai_run_host.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idText = '00000000-0000-4000-8000-000000000002';
const idTodo = '00000000-0000-4000-8000-000000000003';
const idPrivateRoot = '00000000-0000-4000-8000-000000000011';
const idPrivateChapter = '00000000-0000-4000-8000-000000000012';
const locator = '/docs/handbook.webwork';
const privateLocator = '/docs/private.webwork';

/// A provider whose completion is driven by the test: each request gets a
/// fresh stream the test feeds, and cancelling it is recorded.
class _StreamingProvider extends LlmProvider {
  @override
  String get id => 'streaming-provider';

  _StreamingProvider({this.canEmbed = false});

  final bool canEmbed;
  final List<LlmRequest> requests = [];
  StreamController<String>? live;

  /// Subscriptions ended before their stream closed.
  int cancels = 0;

  /// When set, the next completion is answered at once with this text.
  String? reply;

  /// When set, the next completion fails with this error.
  Object? failWith;

  @override
  bool get isAvailable => true;

  @override
  String? get unavailableReason => null;

  @override
  LlmCapabilities get capabilities => LlmCapabilities(
        canComplete: true,
        canEmbed: canEmbed,
        maxContextTokens: 8000,
      );

  @override
  Stream<LlmEvent> run(LlmRequest request) =>
      fakeAiRun(request, _answer(request));

  Stream<String> _answer(LlmRequest request) {
    requests.add(request);
    final failure = failWith;
    if (failure != null) return Stream.error(failure);
    final canned = reply;
    if (canned != null) return Stream.value(canned);
    // A subscription also ends after a stream closes; only an end before
    // the close is a cancellation.
    late final StreamController<String> controller;
    controller = StreamController<String>(onCancel: () {
      if (!controller.isClosed) cancels++;
    });
    live = controller;
    return controller.stream;
  }

  @override
  Future<List<double>> embed(String text) =>
      throw UnsupportedError('embed() is not offered in wave 1');
}

WebworkSection _text(String id, String headline, String body,
        {List<WebworkChild>? children, List<String>? categories}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      children: children,
      categories: categories,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': body},
              ],
            },
          },
        ],
      },
    );

WebworkDocument _handbook() => WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Handbook',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: idText)),
          WebworkChild(ref: WebworkRef(sectionId: idTodo)),
          WebworkChild(
            ref: WebworkRef(
              documentLocator: 'private.webwork',
              sectionId: idPrivateChapter,
            ),
          ),
        ],
      ),
      _text(idText, 'Chapter 1', 'public body', categories: ['handbook']),
      WebworkSection(
        id: idTodo,
        headline: 'Tasks',
        type: WebworkSectionType.todo,
        content: {
          'items': [
            {'id': 'item-1', 'title': 'Draft the release note'},
          ],
        },
      ),
    ]);

WebworkDocument _single(String rootId, String chapterId, String headline,
        String body, {List<String>? categories}) =>
    WebworkDocument.of(rootId: rootId, sections: [
      WebworkSection(
        id: rootId,
        headline: '$headline root',
        type: WebworkSectionType.container,
        children: [WebworkChild(ref: WebworkRef(sectionId: chapterId))],
      ),
      _text(chapterId, headline, body, categories: categories),
    ]);

void _optOut(WebworkDocument document) => document.updatePreferences(
      WebworkPreferences.aiGroup,
      const {WebworkPreferences.aiEnabledKey: false},
    );

({WebworkAppState app, _StreamingProvider provider}) _harness({
  TomDiagnostics diagnostics = const TomNullDiagnostics(),
  WebworkSyncController? sync,
  WebworkAiSettings settings = WebworkAiSettings.defaults,
  bool canEmbed = false,
}) {
  final provider = _StreamingProvider(canEmbed: canEmbed);
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    sync: sync,
    ai: WebworkAiController(
      provider: provider,
      diagnostics: diagnostics,
      settings: settings,
    ),
  );
  app.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: _handbook()),
  );
  return (app: app, provider: provider);
}

Widget _host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: AiRunHost())),
      ),
    );

Future<void> _start(
  WidgetTester tester,
  WebworkAppState app,
  String sectionId,
  String menuKey,
) async {
  app.workspace.openSection(locator: locator, sectionId: sectionId);
  await tester.pumpWidget(_host(app));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-action-ai')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key(menuKey)));
  // Not pumpAndSettle: a streaming completion keeps a progress indicator
  // animating until it ends.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  group('WONEQR51-5 §2.1 / §7: streamed, and cancelled on close', () {
    testWidgets('WONEQR51-5a: the completion is shown as it arrives, and is '
        'acceptable only once it has ended', (tester) async {
      final h = _harness();
      await _start(tester, h.app, idText, 'webwork-ai-generate');

      h.provider.live!.add('first line');
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(const Key('webwork-ai-streaming'))).data,
        'first line',
      );
      expect(find.byKey(const Key('webwork-ai-apply')), findsNothing,
          reason: 'the decision is about the whole answer');

      h.provider.live!.add('\nsecond line');
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(const Key('webwork-ai-streaming'))).data,
        'first line\nsecond line',
      );

      await h.provider.live!.close();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-ai-streaming')), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const Key('webwork-ai-result'))).data,
        'first line\nsecond line',
      );
      expect(find.byKey(const Key('webwork-ai-apply')), findsOneWidget);
      expect(h.provider.cancels, 0,
          reason: 'anti-vacuity for 5b: a completed stream is not cancelled');
    });

    testWidgets('WONEQR51-5b: Close cancels a request still in flight, writes '
        'nothing and logs no failure', (tester) async {
      final log = TomInMemoryDiagnostics();
      final h = _harness(diagnostics: log);
      final document = h.app.workspace.documents[locator]!..markClean();
      await _start(tester, h.app, idText, 'webwork-ai-generate');
      h.provider.live!.add('half an ans');
      await tester.pump();

      await tester.tap(find.byKey(const Key('webwork-ai-cancel')));
      await tester.pumpAndSettle();

      expect(h.provider.cancels, 1,
          reason: 'cancelling the subscription is how a transport aborts the '
              'remote completion');
      expect(find.byKey(const Key('webwork-ai-streaming')), findsNothing);
      expect(document.sections[idText]!.content['blocks'], hasLength(1));
      expect(document.dirty, isFalse);
      expect(h.app.undoFor(locator)!.undoCount, 0);
      final operations = [for (final e in log.events) e.operation];
      expect(operations, contains('ai.request.cancelled'));
      expect(operations, isNot(contains('ai.request.failed')));
    });

    testWidgets('WONEQR51-5c: closing the run\'s session tab cancels it '
        'too [1019]', (tester) async {
      final h = _harness();
      await _start(tester, h.app, idText, 'webwork-ai-summarize');
      h.provider.live!.add('partial');
      await tester.pump();

      // wonetestb22: the run is docked in its session's trail tab, and closing
      // the tab is the rejection the barrier used to be.
      await tester.tap(
          find.byKey(const Key('tom-ai-trail-tab-close-default')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-ai-streaming')), findsNothing);
      expect(h.provider.cancels, 1);
    });
  });

  group('WONEQR51-2 / -4 §4.2: an opted-out document contributes nothing', () {
    testWidgets('WONEQR51-2e: a summarize over a \$ref into an opted-out open '
        'document sends none of it and names it as excluded', (tester) async {
      final h = _harness();
      final private = _single(
          idPrivateRoot, idPrivateChapter, 'Private chapter',
          'private-body-never-sent');
      _optOut(private);
      h.app.workspace.openDocument(
        WebworkOpenDocument(locator: privateLocator, document: private),
      );
      h.provider.reply = 'A summary.';
      await _start(tester, h.app, idRoot, 'webwork-ai-summarize');
      await tester.pumpAndSettle();

      final request = h.provider.requests.single;
      expect(request.prompt.system, contains('public body'),
          reason: 'anti-vacuity: the walk did run over the handbook');
      expect(request.prompt.system, isNot(contains('private-body-never-sent')));
      expect(request.prompt.system, isNot(contains('Private chapter')));
      expect(request.context.excludedCount, 1,
          reason: 'WONEQR51-4: the request carries the elision metadata');
      expect(request.prompt.system, contains(idPrivateChapter));
    });

    testWidgets('WONEQR51-2f: the same reference contributes when the '
        'document allows AI', (tester) async {
      final h = _harness();
      h.app.workspace.openDocument(WebworkOpenDocument(
        locator: privateLocator,
        document: _single(idPrivateRoot, idPrivateChapter, 'Private chapter',
            'private-body-never-sent'),
      ));
      h.provider.reply = 'A summary.';
      await _start(tester, h.app, idRoot, 'webwork-ai-summarize');
      await tester.pumpAndSettle();

      final request = h.provider.requests.single;
      expect(request.prompt.system, contains('private-body-never-sent'));
      expect(request.context.excludedCount, 0);
    });
  });

  group('WONEQR51-6 §5.3: the vocabulary is the folder\'s', () {
    testWidgets('WONEQR51-6a: categories of the open documents in the same '
        'folder are offered; another folder\'s and an opted-out document\'s '
        'are not', (tester) async {
      final h = _harness();
      void open(String where, String rootId, String chapterId, String cat,
          {bool optOut = false}) {
        final doc = _single(rootId, chapterId, 'Other', 'other body',
            categories: [cat]);
        if (optOut) _optOut(doc);
        h.app.workspace.openDocument(
          WebworkOpenDocument(locator: where, document: doc),
        );
      }

      open('/docs/sibling.webwork', '00000000-0000-4000-8000-000000000031',
          '00000000-0000-4000-8000-000000000032', 'from-sibling');
      open('/elsewhere/far.webwork', '00000000-0000-4000-8000-000000000041',
          '00000000-0000-4000-8000-000000000042', 'from-elsewhere');
      open('/docs/closed.webwork', '00000000-0000-4000-8000-000000000051',
          '00000000-0000-4000-8000-000000000052', 'from-opted-out',
          optOut: true);
      h.provider.reply = 'from-sibling, new-one';

      expect(webworkCategoryVocabulary(h.app, locator),
          ['from-sibling', 'handbook']);

      await _start(tester, h.app, idText, 'webwork-ai-categorize');
      await tester.pumpAndSettle();
      final prompt = h.provider.requests.single.prompt.user;
      expect(prompt, contains('Existing categories: from-sibling, handbook'));
      expect(prompt, isNot(contains('from-elsewhere')));
      expect(prompt, isNot(contains('from-opted-out')));
    });
  });

  group('WONEQR51-7 / -10 §7: one undo unit, or nothing at all', () {
    testWidgets('WONEQR51-7a: an applied todo-execution answer is one undo '
        'unit', (tester) async {
      final h = _harness();
      h.provider.reply = 'Release 1.2 ships the new importer.';
      final document = h.app.workspace.documents[locator]!;
      await _start(tester, h.app, idTodo, 'webwork-ai-todo');
      await tester.pumpAndSettle();
      expect(h.provider.requests.single.prompt.user,
          contains('Task: Draft the release note'));

      await tester.tap(find.byKey(const Key('webwork-ai-apply')));
      await tester.pumpAndSettle();

      TomTodo item() => const WebworkTodoCodec()
          .listFromSection(document.sections[idTodo]!)
          .items
          .single;
      expect(item().description, 'Release 1.2 ships the new importer.');
      final undo = h.app.undoFor(locator)!;
      expect(undo.undoCount, 1);

      await undo.undo();
      expect(item().description, anyOf(isNull, isEmpty));
      expect(undo.undoCount, 0);
    });

    testWidgets('WONEQR51-10h: an answer the user closes is a rejected '
        'proposal — nothing written, nothing recorded, still clean',
        (tester) async {
      final h = _harness();
      h.provider.reply = 'generated';
      final document = h.app.workspace.documents[locator]!..markClean();
      await _start(tester, h.app, idText, 'webwork-ai-generate');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-ai-apply')), findsOneWidget);

      await tester.tap(find.byKey(const Key('webwork-ai-cancel')));
      await tester.pumpAndSettle();
      expect(document.sections[idText]!.content['blocks'], hasLength(1));
      expect(document.dirty, isFalse);
      expect(h.app.undoFor(locator)!.undoCount, 0);
    });
  });

  group('WONEQR51-7c §8: AI requests are never journalled', () {
    testWidgets('WONEQR51-7c-1: a failed and a completed request leave the '
        'offline journal empty', (tester) async {
      final journal = TomMemoryCommitJournal();
      final scheduler = TomSyncScheduler();
      addTearDown(scheduler.dispose);
      final h = _harness(
        sync: WebworkSyncController(scheduler: scheduler, journal: journal),
      );

      h.provider.failWith = const LlmTransportException(
        LlmErrorKind.unreachable,
        'The AI server went away.',
        transportId: 'fixture',
      );
      await _start(tester, h.app, idText, 'webwork-ai-generate');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-ai-error')), findsOneWidget);
      await tester.tap(find.byKey(const Key('webwork-ai-cancel')));
      await tester.pumpAndSettle();

      h.provider
        ..failWith = null
        ..reply = 'generated';
      await tester.tap(find.byKey(const Key('webwork-action-ai')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-ai-generate')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-ai-cancel')));
      await tester.pumpAndSettle();

      expect(h.provider.requests, hasLength(2),
          reason: 'anti-vacuity: both requests were made');
      final pending = await tester.runAsync(journal.pending);
      expect(pending, isEmpty,
          reason: 'a stale generation has no value; the user re-issues it');
    });

    test('WONEQR51-7c-2: no AI layer names the journal', () {
      // The rule holds by absence, so the absence is what is pinned: neither
      // the provider package nor the shell's AI layer can reach a journal to
      // queue into.
      final root = findWebworkRepoRoot().path;
      final offenders = <String>[];
      for (final dir in [
        '$root/tom_webwork_ai/lib',
        '$root/tom_webwork_ui/lib/src/ai',
      ]) {
        for (final entity in Directory(dir).listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          if (RegExp(r'Journal|journal').hasMatch(entity.readAsStringSync())) {
            offenders.add(entity.path);
          }
        }
      }
      expect(offenders, isEmpty);
    });
  });

  group('WONEQR51-3 §9: ai.semanticSearch gates §6 with the provider', () {
    test('WONEQR51-3c: the affordance needs a provider that embeds AND the '
        'setting', () {
      final wave1 = WebworkAiController(
        provider: _StreamingProvider(),
        settings: const WebworkAiSettings(semanticSearch: true),
      );
      addTearDown(wave1.dispose);
      expect(wave1.canEmbed, isFalse,
          reason: 'inert in wave 1: no provider embeds');

      final embedsOff = WebworkAiController(
        provider: _StreamingProvider(canEmbed: true),
      );
      addTearDown(embedsOff.dispose);
      expect(embedsOff.canEmbed, isFalse, reason: 'the setting defaults off');

      final both = WebworkAiController(
        provider: _StreamingProvider(canEmbed: true),
        settings: const WebworkAiSettings(semanticSearch: true),
      );
      addTearDown(both.dispose);
      expect(both.canEmbed, isTrue);
    });
  });
}
