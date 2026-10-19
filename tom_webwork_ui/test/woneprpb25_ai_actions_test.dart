/// woneprpb25 — the D13 §5 integration points, wired to the D4 shell.
///
/// woneprp8 delivered the provider and its two transports. Nothing consumed
/// them: the §8 discipline ("affordances hidden or disabled, never a failing
/// call") is a statement about widgets, and no widget read the gate. These
/// tests are the missing half.
///
/// They are written against three rules a plausible implementation gets wrong
/// in the same three ways:
///
///  1. **Unavailable is disabled, not broken.** The temptation is to leave the
///     action live and let the call fail with a message. §8 forbids that, so
///     the tests tap the action while unavailable and assert the provider was
///     never asked.
///  2. **Meaningless is absent, not disabled.** A generate action on a
///     spreadsheet, or any AI action on a password section, is not a temporary
///     condition — it never becomes available, so it is not shown at all. The
///     distinction matters: a permanently disabled control teaches nothing
///     about when it would work.
///  3. **Semantic search is an absence.** The only wave-1 provider reports
///     `canEmbed = false` (D-WONEPRP8-5), and the §6 amendment makes the
///     no-embed branch *the* wave-1 branch rather than a fallback. So the
///     affordance must not exist — not exist-and-degrade.
///
/// The fourth rule is §7: an accepted result is one undo unit. The mutation
/// API does not exist yet (woneprpb27), so acceptance emits exactly one
/// [WebworkSectionEdit] through the same §2.3 write path the other six editors
/// use, so the document's own recorder holds it and no private undo exists.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
// The key controller is built over the kdbx-side `WebworkKeyProvider`; the
// lifecycle controller wants one whether or not this test opens a kdbx file.
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_testkit/fake_ai_run.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idText = '00000000-0000-4000-8000-000000000002';
const idPassword = '00000000-0000-4000-8000-000000000003';
const idSheet = '00000000-0000-4000-8000-000000000004';
const idTodo = '00000000-0000-4000-8000-000000000005';
const locator = '/docs/handbook.webwork';

/// A provider that records what it was asked, so "never a failing call" can be
/// asserted as "never a call".
class _FakeProvider extends WebworkAiProvider {
  _FakeProvider({this.available = true});

  bool available;

  /// False for every wave-1 provider (D-WONEPRP8-5), so the fake is faithful
  /// only if it says so too — a fake that could embed would let the §6
  /// affordance pass a test the real product would fail.
  final bool canEmbed = false;

  String reply = 'generated line one\ngenerated line two';

  /// When set, the next completion fails its stream with this error, as a
  /// transport does once a request is under way.
  Object? failWith;

  final List<WebworkAiRequest> requests = [];

  @override
  bool get isAvailable => available;

  /// Settable, so the tooltip test can assert the sentence reaches the user
  /// rather than that *some* sentence does.
  String? reason = 'the fixture provider is switched off';

  @override
  String? get unavailableReason => available ? null : reason;

  @override
  WebworkAiCapabilities get capabilities => WebworkAiCapabilities(
        canComplete: available,
        canEmbed: canEmbed,
        canUseTools: false,
        maxContextTokens: 8000,
      );

  /// A transport failure is reported as the port reports one, from that
  /// transport; any other error is raised from the run itself — a provider
  /// that breaks the port's contract, which the shell must still survive.
  @override
  Stream<WebworkAiTrailEvent> run(WebworkAiRequest request) {
    final failure = failWith;
    if (failure != null && failure is! WebworkAiTransportException) {
      requests.add(request);
      return Stream.error(failure);
    }
    return fakeAiRun(
      request,
      _answer(request),
      transportId: failure is WebworkAiTransportException
          ? failure.transportId
          : 'fake',
    );
  }

  Stream<String> _answer(WebworkAiRequest request) {
    requests.add(request);
    if (!available) {
      throw UnsupportedError('complete() on an unavailable provider');
    }
    final failure = failWith;
    if (failure != null) return Stream.error(failure);
    return Stream.value(reply);
  }

  @override
  Future<List<double>> embed(String text) =>
      throw UnsupportedError('embed() is not offered in wave 1');
}

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idText)),
        WebworkChild(ref: WebworkRef(sectionId: idPassword)),
        WebworkChild(ref: WebworkRef(sectionId: idSheet)),
        WebworkChild(ref: WebworkRef(sectionId: idTodo)),
      ],
    ),
    WebworkSection(
      id: idText,
      headline: 'Chapter 1',
      type: WebworkSectionType.text,
      categories: ['handbook'],
      content: {'format': webworkDocFormat, 'blocks': <Object?>[]},
    ),
    WebworkSection(
      id: idPassword,
      headline: 'Router login',
      type: WebworkSectionType.password,
      content: {'username': 'admin', 'password': WebworkProtectedValue.of('hunter2-not-for-a-model')},
    ),
    WebworkSection(
      id: idSheet,
      headline: 'Budget',
      type: WebworkSectionType.spreadsheet,
      content: {'cells': <String, Object?>{}},
    ),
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
  return d;
}

({WebworkAppState app, _FakeProvider provider})
    _harness({
  bool available = true,
  Stream<String>? notices,
  Future<bool> Function(WebworkAiSettings)? persistAi,
  WebworkDiagnostics diagnostics = const WebworkNullDiagnostics(),
}) {
  final provider = _FakeProvider(available: available);
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: WebworkInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [WebworkLocalFileSystemStorage()],
    ),
    keys: keys,
    ai: WebworkAiController(
      provider: provider,
      notices: notices,
      persistSettings: persistAi,
      diagnostics: diagnostics,
      // The settings section needs something to discover for, or it is absent.
      discoverWorkspaces: () async => const [],
    ),
  );
  app.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: _doc()),
  );
  return (app: app, provider: provider);
}

Widget _host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: _ActiveEditor())),
      ),
    );

/// The full shell, for the notice tests: the §8 notice is reported by
/// [WebworkShell] rather than by an editor, because a transport drops while
/// nobody is looking at a section.
Widget _shellHost(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

class _ActiveEditor extends StatelessWidget {
  const _ActiveEditor();

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final tab = app.workspace.activeTab;
    if (tab == null) return const SizedBox.shrink();
    return WebworkSectionEditor(tab: tab);
  }
}

/// Hosts the settings panel, for the group's own controls.
Widget _settingsHost(WebworkAppState app) => MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(body: SafeArea(child: WebworkSettingsPanel())),
      ),
    );

Future<void> _open(
  WidgetTester tester,
  WebworkAppState app,
  String sectionId,
) async {
  app.workspace.openSection(locator: locator, sectionId: sectionId);
  await tester.pumpWidget(_host(app));
  await tester.pumpAndSettle();
}

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('webwork-action-ai')));
  await tester.pumpAndSettle();
}

void main() {
  group('woneprpb25 §8 gate — the affordance never fails', () {
    testWidgets('available: the action is offered and enabled', (tester) async {
      final h = _harness();
      await _open(tester, h.app, idText);

      final button = find.byKey(const Key('webwork-action-ai'));
      expect(button, findsOneWidget);
      await _openMenu(tester);
      expect(find.byKey(const Key('webwork-ai-generate')), findsOneWidget);
    });

    testWidgets('unavailable: offered, disabled, and never called',
        (tester) async {
      final h = _harness(available: false);
      await _open(tester, h.app, idText);

      final button = find.byKey(const Key('webwork-action-ai'));
      expect(button, findsOneWidget,
          reason: 'a transport that may come back is a disabled control, not '
              'an absent one');

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-ai-generate')), findsNothing,
          reason: 'the menu does not open while the gate is shut');
      expect(h.provider.requests, isEmpty,
          reason: '§8: hidden or disabled, never a failing call');
    });

    testWidgets(
        'WONEPRPC85-6: the disabled control says WHY, in the transport\'s own '
        'words', (tester) async {
      // Before this the tooltip read "AI is unavailable — no provider is
      // reachable", which is a restatement of the gate rather than a reason.
      // It was true of a missing Node runtime, an unstarted CLI server and a
      // build with no AI at all, and actionable for none of them — and the
      // wave-1 default is the case it served worst: a CLI server does not
      // start with VS Code, so the ordinary developer machine has a running
      // editor, ten closed ports and a greyed-out button that blamed "no
      // provider".
      final h = _harness(available: false);
      h.provider.reason = 'VS Code is not serving AI on 127.0.0.1:19900-19909. '
          'The CLI server does not start with the editor.';
      await _open(tester, h.app, idText);

      final button = tester.widget<PopupMenuButton<WebworkAiAction>>(
        find.byKey(const Key('webwork-action-ai')),
      );
      expect(button.enabled, isFalse);
      expect(button.tooltip, contains('does not start with the editor'),
          reason: 'THE POINT: the sentence that names the remedy reaches the '
              'control it explains');
    });

    testWidgets('WONEPRPC85-7: an available control says nothing about why',
        (tester) async {
      // Anti-vacuity for C85-6: a tooltip wired to always show the reason
      // would also pass it.
      final h = _harness();
      await _open(tester, h.app, idText);

      final button = tester.widget<PopupMenuButton<WebworkAiAction>>(
        find.byKey(const Key('webwork-action-ai')),
      );
      expect(button.enabled, isTrue);
      expect(button.tooltip, 'AI actions');
    });

    testWidgets(
        'WONEPRPC85-8: a provider with no reason still produces a tooltip',
        (tester) async {
      // The fallback is a whole sentence rather than an empty string: a
      // tooltip is rendered, and an empty one is a box with nothing in it.
      final h = _harness(available: false);
      h.provider.reason = null;
      await _open(tester, h.app, idText);

      final button = tester.widget<PopupMenuButton<WebworkAiAction>>(
        find.byKey(const Key('webwork-action-ai')),
      );
      expect(button.tooltip, isNotNull);
      expect(button.tooltip, isNotEmpty);
    });

    testWidgets('password sections offer no AI at all', (tester) async {
      final h = _harness();
      await _open(tester, h.app, idPassword);

      expect(find.byKey(const Key('webwork-action-ai')), findsNothing,
          reason: '§4 is structural: there is no surface from which a secret '
              'could be sent, not merely a disabled one');
    });

    testWidgets('semantic search is absent, not degrading', (tester) async {
      final h = _harness();
      await _open(tester, h.app, idText);
      await _openMenu(tester);

      expect(find.byKey(const Key('webwork-ai-semantic-search')), findsNothing);
    });
  });

  group('woneprpb25 §5 points — offered where they mean something', () {
    testWidgets('generation is hidden on a type with no text-bearing body',
        (tester) async {
      final h = _harness();
      await _open(tester, h.app, idSheet);
      await _openMenu(tester);

      expect(find.byKey(const Key('webwork-ai-generate')), findsNothing);
      expect(find.byKey(const Key('webwork-ai-categorize')), findsOneWidget,
          reason: 'categorization is type-independent');
    });

    testWidgets('todo execution is offered on a todo section only',
        (tester) async {
      final h = _harness();
      await _open(tester, h.app, idTodo);
      await _openMenu(tester);
      expect(find.byKey(const Key('webwork-ai-todo')), findsOneWidget);

      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await _open(tester, h.app, idText);
      await _openMenu(tester);
      expect(find.byKey(const Key('webwork-ai-todo')), findsNothing);
    });

    testWidgets('summarization previews but never auto-writes', (tester) async {
      final h = _harness();
      await _open(tester, h.app, idText);
      await _openMenu(tester);
      await tester.tap(find.byKey(const Key('webwork-ai-summarize')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-ai-result')), findsOneWidget);
      expect(find.byKey(const Key('webwork-ai-copy')), findsOneWidget);
      expect(find.byKey(const Key('webwork-ai-apply')), findsNothing,
          reason: '§5.5: the summary is not auto-written; the user copies it '
              'out. Insertion as a section needs a structural inverse the '
              'mutation API owns (woneprpb27).');
      expect(h.app.undoFor(locator)!.undoCount, 0);
    });
  });

  group('woneprpc138 a failed request is explained, not dumped', () {
    // The §5 panel used to render `Text('$error')`. For the failure a first-run
    // user is most likely to meet — a backend that accepts the request and then
    // goes quiet — that put a Dart class name, an internal transport id and an
    // enum member into a document editor. The message half is written for a
    // user; the rest belongs in the D3 §7 log, and has to reach it, or it is
    // simply lost.
    Future<void> summarizeFailing(
      WidgetTester tester,
      ({WebworkAppState app, _FakeProvider provider}) h,
      Object failure,
    ) async {
      h.provider.failWith = failure;
      await _open(tester, h.app, idText);
      await _openMenu(tester);
      await tester.tap(find.byKey(const Key('webwork-ai-summarize')));
      await tester.pumpAndSettle();
    }

    const stalled = WebworkAiTransportException(
      WebworkAiTransportErrorKind.timeout,
      'The AI server accepted the request and then sent nothing for 120s.',
      transportId: 'standalone-node',
    );

    testWidgets('WONEPRPC138-1: a stalled backend shows its sentence and no '
        'type name', (tester) async {
      final h = _harness();
      await summarizeFailing(tester, h, stalled);

      final shown = find.byKey(const Key('webwork-ai-error'));
      expect(shown, findsOneWidget);
      final text = tester.widget<Text>(shown).data!;
      expect(text, stalled.message);
      for (final leak in [
        'WebworkAiTransportException',
        'standalone-node',
        'timeout)',
        'Exception',
      ]) {
        expect(text, isNot(contains(leak)), reason: 'leaked "$leak"');
      }
      // §8: a stalled request says nothing about reachability.
      expect(text.toLowerCase(), isNot(contains('unavailable')));
    });

    testWidgets('WONEPRPC138-2: the transport id and kind reach diagnostics',
        (tester) async {
      final log = WebworkInMemoryDiagnostics();
      final h = _harness(diagnostics: log);
      await summarizeFailing(tester, h, stalled);

      final events =
          log.events.where((e) => e.operation == 'ai.request.failed').toList();
      expect(events, hasLength(1));
      expect(events.single.level, WebworkDiagnosticLevel.warn);
      expect(events.single.fields, {
        'task': WebworkAiTask.summarize.name,
        'transport': 'standalone-node',
        'kind': 'timeout',
        'message': stalled.message,
      });
    });

    testWidgets('WONEPRPC138-3: an unexpected error shows a generic sentence '
        'and logs only its type', (tester) async {
      final log = WebworkInMemoryDiagnostics();
      final h = _harness(diagnostics: log);
      // A toString that carries content, as an arbitrary error may.
      await summarizeFailing(
          tester, h, StateError('leaked prompt text: Chapter 1'));

      final text =
          tester.widget<Text>(find.byKey(const Key('webwork-ai-error'))).data!;
      expect(text, isNot(contains('StateError')));
      expect(text, isNot(contains('leaked prompt text')));
      expect(text, isNot(contains('Bad state')));

      final event = log.events
          .singleWhere((e) => e.operation == 'ai.request.failed');
      expect(event.level, WebworkDiagnosticLevel.error);
      expect(event.fields, {
        'task': WebworkAiTask.summarize.name,
        'error': 'StateError',
      });
    });
  });

  group('woneprpb25 §7 application — one undo unit per acceptance', () {
    testWidgets('nothing mutates until the result is accepted', (tester) async {
      final h = _harness();
      await _open(tester, h.app, idText);
      await _openMenu(tester);
      await tester.tap(find.byKey(const Key('webwork-ai-generate')));
      await tester.pumpAndSettle();

      final section = h.app.workspace.documents[locator]!.sections[idText]!;
      expect(section.content['blocks'], isEmpty);
      expect(h.app.undoFor(locator)!.undoCount, 0);

      await tester.tap(find.byKey(const Key('webwork-ai-apply')));
      await tester.pumpAndSettle();

      expect((section.content['blocks'] as List), hasLength(2));
      expect(h.app.undoFor(locator)!.undoCount, 1,
          reason: 'the §2.3 write is recorded by the document itself — the AI '
              'controller hands nothing out (woneprpc8)');
    });

    testWidgets('an accepted categorization is one reversible edit',
        (tester) async {
      final h = _harness();
      h.provider.reply = 'api-docs, project-alpha';
      await _open(tester, h.app, idText);
      await _openMenu(tester);
      await tester.tap(find.byKey(const Key('webwork-ai-categorize')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-ai-apply')));
      await tester.pumpAndSettle();

      final section = h.app.workspace.documents[locator]!.sections[idText]!;
      expect(section.categories, containsAll(['api-docs', 'project-alpha']));
      expect(h.app.undoFor(locator)!.undoCount, 1);

      await h.app.undo(locator);
      expect(section.categories, ['handbook'],
          reason: 'the entry must cover categories, or §5.3 is not undoable');

      // WONEPRPC99-4: and forward again. §5's applied result goes through the
      // same `WebworkSectionEditSink` the six in-place editors use, so it is
      // redoable for the same reason they are — and if it were not, an
      // accepted suggestion undone by accident would be unrecoverable.
      expect(h.app.undoFor(locator)!.redoCount, 1);
      await h.app.redo(locator);
      expect(section.categories, containsAll(['api-docs', 'project-alpha']));
    });

    testWidgets('a password body is never in the assembled context',
        (tester) async {
      // Summarize the *root* container, so the password section is genuinely
      // inside the assembler's walk. Focusing a leaf would pass by accident.
      final h = _harness();
      await _open(tester, h.app, idRoot);
      await _openMenu(tester);
      await tester.tap(find.byKey(const Key('webwork-ai-summarize')));
      await tester.pumpAndSettle();

      expect(h.provider.requests, hasLength(1));
      final context = h.provider.requests.single.context;
      expect(context, contains('Router login'),
          reason: 'a headline is a label, not a secret — eliding it would '
              'misdescribe the shape of the document being summarized');
      expect(context, isNot(contains('hunter2')),
          reason: '§4 is structural: no field value reaches a model, however '
              'the context was asked for');
      expect(context, isNot(contains('admin')));
    });
  });

  group('wonetestb19 the session an action runs in (D13 §12.8)', () {
    testWidgets('WONETESTB19-A1: an action runs in the session chosen for '
        'actions, and the dialog names it [1019]', (tester) async {
      final h = _harness();
      final registry = h.app.aiTrail.registry;
      await registry.create('Research');
      registry.useForActions('research');
      await _open(tester, h.app, idText);
      await _openMenu(tester);
      await tester.tap(find.byKey(const Key('webwork-ai-summarize')));
      await tester.pumpAndSettle();

      expect(h.provider.requests.single.sessionId, 'research');
      expect(
          tester.widget<Text>(find.byKey(const Key('webwork-ai-session-line'))).data,
          'Runs in the Research session.');
    });

    testWidgets('WONETESTB19-A2: with nothing chosen an action runs in '
        'default [1019]', (tester) async {
      final h = _harness();
      await _open(tester, h.app, idText);
      await _openMenu(tester);
      await tester.tap(find.byKey(const Key('webwork-ai-summarize')));
      await tester.pumpAndSettle();
      expect(h.provider.requests.single.sessionId, 'default');
    });
  });

  group('woneprpc87 the D13 §4.2 switch — a decision, not a report', () {
    testWidgets(
        'WONEPRPC87-1: a document that opts out disables every §5 affordance '
        'while the transport is perfectly reachable', (tester) async {
      // §4.2's whole point: the opt-out is a DECISION by the user, and the §8
      // gate is a REPORT about the network. Before this the only way AI was
      // off was that nothing answered.
      final h = _harness();
      final document = h.app.workspace.documents[locator]!;
      document.updatePreferences(
        WebworkPreferences.aiGroup,
        const {WebworkPreferences.aiEnabledKey: false},
      );
      await _open(tester, h.app, idText);

      final button = tester.widget<PopupMenuButton<WebworkAiAction>>(
        find.byKey(const Key('webwork-action-ai')),
      );
      expect(button.enabled, isFalse,
          reason: 'the provider is available; the document said no');
      expect(button.tooltip, contains('document'),
          reason: 'and the tooltip names the layer that said it, or the user '
              'goes looking at their editor');

      await tester.tap(find.byKey(const Key('webwork-action-ai')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-ai-generate')), findsNothing);
      expect(h.provider.requests, isEmpty,
          reason: '§4.2: no context is assembled from an opted-out document');
    });

    testWidgets('WONEPRPC87-2: the global switch disables it everywhere',
        (tester) async {
      final h = _harness();
      h.app.ai.applySettings(
        h.app.ai.settings.copyWith(enabled: false),
      );
      await _open(tester, h.app, idText);

      final button = tester.widget<PopupMenuButton<WebworkAiAction>>(
        find.byKey(const Key('webwork-action-ai')),
      );
      expect(button.enabled, isFalse);
      expect(button.tooltip, contains('settings'),
          reason: 'the layer the user can change from the panel');
    });

    testWidgets('WONEPRPC87-3: with neither switched off, nothing changes',
        (tester) async {
      // Anti-vacuity: a gate wired to always refuse would pass the two above.
      final h = _harness();
      await _open(tester, h.app, idText);

      final button = tester.widget<PopupMenuButton<WebworkAiAction>>(
        find.byKey(const Key('webwork-action-ai')),
      );
      expect(button.enabled, isTrue);
      expect(button.tooltip, 'AI actions');
    });

    test(
        'WONEPRPC87-5: the APP-WIDE gate honours the switch too, not only the '
        'per-document one', () {
      // Asked of the controller directly rather than through the action
      // button, and that is the point: the button ANDs `isAvailableFor`, which
      // carries its own settings check, so a widget test cannot see whether
      // `isAvailable` honours the switch. `canEmbed` and every caller that has
      // no document in hand read the app-wide gate, and a second copy of the
      // answer there would disagree silently.
      final controller = WebworkAiController(
        provider: _FakeProvider(available: true),
        settings: const WebworkAiSettings(enabled: false),
      );
      addTearDown(controller.dispose);

      expect(controller.isAvailable, isFalse);
      expect(controller.canEmbed, isFalse);
      expect(controller.unavailableReason, contains('settings'));
    });

    testWidgets(
        'WONEPRPC87-4: the settings switch round-trips through the container',
        (tester) async {
      final written = <WebworkAiSettings>[];
      final h = _harness(persistAi: (settings) async {
        written.add(settings);
        return true;
      });
      await tester.pumpWidget(_settingsHost(h.app));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('webwork-settings-ai-enabled')));
      await tester.pumpAndSettle();

      expect(h.app.ai.settings.enabled, isFalse);
      expect(written.single.enabled, isFalse);
      expect(
        WebworkAiSettings.decode(written.single.encode()).enabled,
        isFalse,
        reason: 'it has to survive the fragment, not just the object',
      );
    });
  });

  group('woneprpd109 the folder layer of the §4.2 AND', () {
    testWidgets(
        'D109-U1: a folder rule greys out AI for its documents with the global '
        'switch and the document both on, and says why [0930]', (tester) async {
      final h = _harness();
      h.app.ai.applySettings(const WebworkAiSettings(
        folderEnabled: {'/docs': false},
      ));
      await _open(tester, h.app, idText);

      final button = tester.widget<PopupMenuButton<WebworkAiAction>>(
          find.byKey(const Key('webwork-action-ai')));
      expect(button.enabled, isFalse);
      expect(button.tooltip, 'AI is switched off for this folder in settings.');
      expect(h.app.ai.isAvailable, isTrue,
          reason: 'the app-wide gate is open; only this folder is off');
    });

    testWidgets(
        'D109-U2: the settings switch for an open document\'s folder writes '
        'the rule, and switching it back removes the rule [0930]',
        (tester) async {
      final written = <WebworkAiSettings>[];
      final h = _harness(persistAi: (settings) async {
        written.add(settings);
        return true;
      });
      h.app.workspace.openSection(locator: locator, sectionId: idText);
      await tester.pumpWidget(_settingsHost(h.app));
      await tester.pumpAndSettle();

      final folder = find.byKey(const Key('webwork-settings-ai-folder-/docs'));
      await tester.ensureVisible(folder);
      await tester.pumpAndSettle();
      await tester.tap(folder);
      await tester.pumpAndSettle();
      expect(h.app.ai.settings.folderEnabled, {'/docs': false});
      expect(
          WebworkAiSettings.decode(written.last.encode()).folderEnabled,
          {'/docs': false},
          reason: 'it has to survive the fragment');

      await tester.tap(folder);
      await tester.pumpAndSettle();
      expect(h.app.ai.settings.folderEnabled, isEmpty,
          reason: 'back to what the container says: no rule, not a '
              'restatement of it');
    });
  });

  group('woneprpc86 §5.5 — the summary is inserted, not written in place', () {
    testWidgets(
        'WONEPRPC86-1: "Insert as section" creates a SIBLING after the '
        'summarized section', (tester) async {
      // Sibling rather than child, and the reason is what summarize means:
      // §5.5 summarizes "this section and everything beneath it", so a child
      // would make the summary part of its own subject and a second summarize
      // would fold the first one back in.
      final h = _harness();
      h.provider.reply = 'Chapter 1 covers the router and the budget.';
      await _open(tester, h.app, idText);
      final document = h.app.workspace.documents[locator]!;
      final before = document.sections[idRoot]!.children.length;

      await _openMenu(tester);
      await tester.tap(find.byKey(const Key('webwork-ai-summarize')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-ai-insert')));
      await tester.pumpAndSettle();

      final children = document.sections[idRoot]!.children;
      expect(children, hasLength(before + 1));
      // idText is the root's FIRST child, so the summary must be the second.
      expect(children[1].ref.sectionId, isNot(idText));
      final created = document.sections[children[1].ref.sectionId]!;
      expect(created.type, WebworkSectionType.text,
          reason: '§5.5 inserts the summary as a text section');
      expect(created.headline, 'Summary of Chapter 1');
      expect(
        created.content['blocks'],
        isA<List<Object?>>().having((b) => b.length, 'blocks', greaterThan(0)),
        reason: 'the answer has to arrive in the body, not only in a headline',
      );
    });

    testWidgets(
        'D107-S1: the insert leaves the view on the summarized section and '
        'names what it made, with Open (woneprpd107) [0930]', (tester) async {
      final h = _harness();
      h.provider.reply = 'Chapter 1 covers the router and the budget.';
      await _open(tester, h.app, idText);
      final document = h.app.workspace.documents[locator]!;

      await _openMenu(tester);
      await tester.tap(find.byKey(const Key('webwork-ai-summarize')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-ai-insert')));
      await tester.pumpAndSettle();

      expect(h.app.workspace.activeTab!.sectionId, idText,
          reason: 'the rule: the view stays where it is');
      expect(find.byKey(const Key('webwork-created-section-notice')),
          findsOneWidget);
      expect(find.text('Created "Summary of Chapter 1" after "Chapter 1".'),
          findsOneWidget);

      final created = document.sections[idRoot]!.children[1].ref.sectionId;
      await tester.tap(find.byKey(const Key('webwork-created-section-open')));
      await tester.pumpAndSettle();
      expect(h.app.workspace.activeTab!.sectionId, created);
    });

    testWidgets('WONEPRPC86-2: one undo restores the document exactly',
        (tester) async {
      // The creation and the body it carries are one `runGroup`, which records
      // as a single mutation — a half-undone insert would leave an empty
      // section behind.
      final h = _harness();
      h.provider.reply = 'A summary.';
      await _open(tester, h.app, idText);
      final document = h.app.workspace.documents[locator]!;
      final undo = h.app.undoFor(locator)!;
      final beforeChildren = document.sections[idRoot]!.children.length;
      final beforeSections = document.sections.length;

      await _openMenu(tester);
      await tester.tap(find.byKey(const Key('webwork-ai-summarize')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-ai-insert')));
      await tester.pumpAndSettle();
      expect(document.sections.length, beforeSections + 1);

      await undo.manager.undo();
      await tester.pumpAndSettle();

      expect(document.sections.length, beforeSections,
          reason: 'the created section is gone, not merely detached');
      expect(document.sections[idRoot]!.children, hasLength(beforeChildren),
          reason: 'and so is the child slot that pointed at it');
    });

    testWidgets(
        'WONEPRPC86-3: the button is ABSENT where a section can take no '
        'sibling', (tester) async {
      // The root has no parent, so it has no slot to sit beside. A control
      // that can never act is absent rather than disabled — the same §8
      // discipline the menu itself keeps.
      final h = _harness();
      await _open(tester, h.app, idRoot);

      await _openMenu(tester);
      await tester.tap(find.byKey(const Key('webwork-ai-summarize')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-ai-result')), findsOneWidget,
          reason: 'summarize still works — only the insert is impossible');
      expect(find.byKey(const Key('webwork-ai-copy')), findsOneWidget,
          reason: 'copy-out is the half that always applies');
      expect(find.byKey(const Key('webwork-ai-insert')), findsNothing);
    });

    testWidgets('WONEPRPC86-4: summarize never writes into its own section',
        (tester) async {
      // `isApplicable` stays false for §5.5, so the generic Apply button is
      // not offered: a summary is *about* a section and is never written into
      // the one it describes.
      final h = _harness();
      await _open(tester, h.app, idText);
      final document = h.app.workspace.documents[locator]!;
      final blocksBefore =
          (document.sections[idText]!.content['blocks'] as List).length;

      await _openMenu(tester);
      await tester.tap(find.byKey(const Key('webwork-ai-summarize')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-ai-apply')), findsNothing);
      await tester.tap(find.byKey(const Key('webwork-ai-insert')));
      await tester.pumpAndSettle();

      expect((document.sections[idText]!.content['blocks'] as List).length,
          blocksBefore,
          reason: 'the summarized section is untouched');
    });
  });

  group('woneprpb25 notices — once per episode, not per rebuild', () {
    testWidgets('the shell shows a notice once and does not repeat it',
        (tester) async {
      final notices = StreamController<String>.broadcast();
      final h = _harness(available: false, notices: notices.stream);
      addTearDown(notices.close);

      await tester.pumpWidget(_shellHost(h.app));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-ai-notice')), findsNothing);

      notices.add('No AI transport is reachable.');
      await tester.pumpAndSettle();
      expect(find.text('No AI transport is reachable.'), findsOneWidget);
      expect(h.app.ai.pendingNotice, isNull,
          reason: 'consumed on display — a notice nobody clears is a notice '
              'that reappears on the next rebuild');

      // Dismiss and force rebuilds. An episode reported twice is the exact
      // failure §8 warns about, and it is invisible until something else makes
      // the shell rebuild.
      ScaffoldMessenger.of(
        tester.element(find.byType(WebworkShell)),
      ).removeCurrentSnackBar();
      await tester.pumpAndSettle();
      h.app.workspace.openSection(locator: locator, sectionId: idText);
      await tester.pumpAndSettle();
      expect(find.text('No AI transport is reachable.'), findsNothing);
    });

    testWidgets('a notice raised before the shell mounts is still shown',
        (tester) async {
      // The selector probes at start-up, which is exactly when no transport is
      // reachable — so the first notice of a session routinely predates the
      // widget that reports it.
      final notices = StreamController<String>.broadcast();
      final h = _harness(available: false, notices: notices.stream);
      addTearDown(notices.close);

      notices.add('No AI transport is reachable.');
      await tester.pumpAndSettle();
      await tester.pumpWidget(_shellHost(h.app));
      await tester.pumpAndSettle();

      expect(find.text('No AI transport is reachable.'), findsOneWidget);
    });
  });
}
