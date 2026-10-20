/// woneprpc84 — the AI settings section offers what is answering, never a
/// free-text box.
///
/// The value at stake is `hostedWorkspace`, and it is not guessable: a VS Code
/// window reports the basename of its open `.code-workspace` file without the
/// extension, falling back to the workspace's reported name and then to the
/// root folder's basename. This workspace's folder is `tom_agent_container`
/// and it answers `webwork`. A user typing what they can see would miss, and
/// the miss reports as `unreachable` — which reads as "the editor is not
/// running" and sends them looking in the wrong place.
///
/// So the section's contract is: list what is answering, keep "whichever
/// answers" as the default, and **never silently drop a pin that is not
/// currently answering** — settings are routinely edited with the editor
/// closed, and erasing a correct configuration for being momentarily
/// unverifiable is worse than the problem it tidies.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

WebworkAppState _state({
  Future<List<WebworkAiWorkspaceCandidate>> Function()? discover,
  Future<bool> Function(WebworkAiSettings)? persist,
  WebworkAiSettings settings = WebworkAiSettings.defaults,
}) {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    ai: WebworkAiController(
      discoverWorkspaces: discover,
      persistSettings: persist,
      settings: settings,
    ),
  );
}

Widget _host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(
          body: SafeArea(child: WebworkSettingsPanel()),
        ),
      ),
    );

const _webwork = WebworkAiWorkspaceCandidate(identity: 'webwork', port: 19900);
const _other = WebworkAiWorkspaceCandidate(identity: 'other', port: 19901);

void main() {
  group('woneprpc84 the ai settings section', () {
    testWidgets('C84-10: the section lists the identities that answered',
        (tester) async {
      final state = _state(discover: () async => [_webwork, _other]);
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-settings-ai')), findsOneWidget);
      expect(
        find.byKey(const Key('webwork-settings-ai-workspace-webwork')),
        findsOneWidget,
        reason: 'THE POINT: the value the user could not have guessed is '
            'offered rather than asked for',
      );
      expect(
        find.byKey(const Key('webwork-settings-ai-workspace-other')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('webwork-settings-ai-any')), findsOneWidget);
      expect(find.textContaining('19900'), findsOneWidget,
          reason: 'the port is shown so two windows are distinguishable');
    });

    testWidgets('C84-11: choosing one round-trips through the settings',
        (tester) async {
      final written = <WebworkAiSettings>[];
      final state = _state(
        discover: () async => [_webwork, _other],
        persist: (settings) async {
          written.add(settings);
          return true;
        },
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      // Below the groups above it on the My settings tab (D4 §5).
      await tester.ensureVisible(
          find.byKey(const Key('webwork-settings-ai-workspace-webwork')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const Key('webwork-settings-ai-workspace-webwork')));
      await tester.pumpAndSettle();

      expect(state.ai.settings.hostedWorkspace, 'webwork');
      expect(written.single.hostedWorkspace, 'webwork');
      expect(
        WebworkAiSettings.decode(written.single.encode()).hostedWorkspace,
        'webwork',
        reason: 'the value has to survive the fragment, not just the object',
      );
      // The section is on stage, so a notice that is not found is not there.
      expect(find.byKey(const Key('webwork-settings-ai-workspace-webwork')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-settings-ai-unsaved')), findsNothing);
    });

    testWidgets('C84-12: "whichever answers" unpins, and is the default',
        (tester) async {
      final written = <WebworkAiSettings>[];
      final state = _state(
        discover: () async => [_webwork],
        persist: (settings) async {
          written.add(settings);
          return true;
        },
        settings: const WebworkAiSettings(hostedWorkspace: 'webwork'),
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('webwork-settings-ai-any')));
      await tester.pumpAndSettle();

      expect(state.ai.settings.hostedWorkspace, isNull);
      expect(written.single.hostedWorkspace, isNull);
      expect(written.single.encode(), isEmpty,
          reason: 'unpinned states nothing, rather than stating null');
    });

    testWidgets(
        'C84-13: a pin nothing is answering to is KEPT and named as stale',
        (tester) async {
      // The clause this todo turns on. A configuration made while the editor
      // was closed must not be erased for being unverifiable, and the user has
      // to be told WHY AI will not work — otherwise the answer arrives later
      // as `unreachable`, which reads as "VS Code is not running".
      final state = _state(
        discover: () async => [_other],
        settings: const WebworkAiSettings(hostedWorkspace: 'webwork'),
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-settings-ai-stale')), findsOneWidget);
      expect(find.textContaining('Not answering now'), findsOneWidget);
      expect(state.ai.settings.hostedWorkspace, 'webwork',
          reason: 'kept, not dropped');
    });

    testWidgets('C84-14: a workspace that comes back is no longer stale',
        (tester) async {
      var answering = <WebworkAiWorkspaceCandidate>[_other];
      final state = _state(
        discover: () async => answering,
        settings: const WebworkAiSettings(hostedWorkspace: 'webwork'),
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-settings-ai-stale')), findsOneWidget);

      answering = [_other, _webwork];
      await tester.tap(find.byKey(const Key('webwork-settings-ai-rescan')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-settings-ai-stale')), findsNothing);
      expect(
        find.byKey(const Key('webwork-settings-ai-workspace-webwork')),
        findsOneWidget,
      );
    });

    testWidgets('C84-15: nothing answering says so, and is not an empty list',
        (tester) async {
      final state = _state(discover: () async => const []);
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-settings-ai-none')), findsOneWidget);
      expect(find.textContaining('Start CLI Server'), findsOneWidget,
          reason: 'the remedy, not just the symptom — the CLI server does not '
              'start with the editor');
    });

    testWidgets('C84-16: two windows on one workspace offer ONE row',
        (tester) async {
      // A pin selects a workspace and cannot tell two windows apart, so
      // offering the name twice would promise a choice it cannot express.
      // Which one is used, and that it was ambiguous, is the transport's own
      // notice to give (woneprpc83).
      final state = _state(discover: () async => const [
            WebworkAiWorkspaceCandidate(identity: 'webwork', port: 19900),
            WebworkAiWorkspaceCandidate(identity: 'webwork', port: 19901),
          ]);
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('webwork-settings-ai-workspace-webwork')),
        findsOneWidget,
      );
      expect(find.textContaining('19900, 19901'), findsOneWidget);
      expect(find.textContaining('a pin cannot tell them apart'),
          findsOneWidget);
    });

    testWidgets('C84-17: a build with no hosted transport shows no section',
        (tester) async {
      // The browser root starts no local process, so there is nothing to
      // discover and a picker would be a control that can never act.
      final state = _state();
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-settings-ai')), findsNothing);
      expect(find.byKey(const Key('webwork-settings-ai-none')), findsNothing);
    });

    testWidgets('C84-18: a refused write is said, and the choice still applies',
        (tester) async {
      // D3 §1.3 permits no plaintext copy, so before a P8 key exists there is
      // nowhere to keep settings. The edit is live and will not survive a
      // restart, which the user is entitled to know now rather than next
      // launch.
      final state = _state(
        discover: () async => [_webwork],
        persist: (_) async => false,
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      // Below the groups above it on the My settings tab (D4 §5).
      await tester.ensureVisible(
          find.byKey(const Key('webwork-settings-ai-workspace-webwork')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const Key('webwork-settings-ai-workspace-webwork')));
      await tester.pumpAndSettle();

      expect(state.ai.settings.hostedWorkspace, 'webwork',
          reason: 'applied regardless');
      expect(
        find.byKey(const Key('webwork-settings-ai-unsaved')),
        findsOneWidget,
      );
    });

    testWidgets('C84-19: a scan that throws reads as "nothing answering"',
        (tester) async {
      // Discovery is a question. A machine with no editor running is the
      // ordinary answer, and a probe that failed looks the same to the user.
      final state = _state(discover: () async => throw StateError('no'));
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-settings-ai-none')), findsOneWidget);
    });
  });
}
