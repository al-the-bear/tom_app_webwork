/// woneqrb4 — the AI settings section carries the Node.js path and shows
/// what discovery finds (spec_ai_integration §9 `ai.nodePath`).
///
/// Unlike the workspace pin, a path is something a user can know, so the
/// field is typeable; beside it a Discover button shows what the search would
/// do without it, so an override is an informed one, and a Choose button
/// opens the host's file dialog — only where the host has one. The block is
/// absent in a build with no standalone transport: nothing would run on it.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

/// A host that offers no commands worth running but can put up the
/// executable dialog — the capability the Choose button turns on.
class _PickingHost implements WebworkShellActions, WebworkExecutablePicker {
  _PickingHost(this.answer);

  final String? answer;
  int picks = 0;

  @override
  Future<String?> pickExecutable(BuildContext context) async {
    picks++;
    return answer;
  }

  @override
  Future<void> newDocument(BuildContext context) async {}
  @override
  Future<void> openDocument(BuildContext context) async {}
  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async {}
  @override
  Future<void> importICalendar(BuildContext context) async {}
  @override
  Future<void> exportICalendar(BuildContext context) async {}
  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) async {}
  @override
  Future<void> copyWithFormatting(
    BuildContext context, {
    String? sectionId,
  }) async {}
}

const _found = LlmNodeResolution(
  executable: '/Users/alexis/.nvm/versions/node/v25.6.1/bin/node',
  version: 'v25.6.1',
  looked: [
    LlmNodeCandidate(
      path: '/Users/alexis/.nvm/versions/node/v25.6.1/bin/node',
      source: LlmNodeSource.nvm,
      outcome: LlmNodeLookOutcome.accepted,
      version: 'v25.6.1',
      major: 25,
    ),
  ],
  setting: null,
  pathEntries: ['/usr/bin'],
);

const _nothing = LlmNodeResolution(
  executable: null,
  version: null,
  looked: [
    LlmNodeCandidate(
      path: '/usr/local/bin/node',
      source: LlmNodeSource.usrLocal,
      outcome: LlmNodeLookOutcome.tooOld,
      version: 'v16.17.0',
      major: 16,
    ),
  ],
  setting: null,
  pathEntries: ['/usr/bin'],
);

WebworkAppState _state({
  Future<LlmNodeResolution> Function(WebworkAiSettings)? discoverNode,
  Future<bool> Function(WebworkAiSettings)? persist,
  WebworkAiSettings settings = WebworkAiSettings.defaults,
  WebworkShellActions? actions,
}) {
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
    actions: actions,
    ai: WebworkAiController(
      // The section exists only where a hosted transport does.
      discoverWorkspaces: () async => const [],
      discoverNode: discoverNode,
      persistSettings: persist,
      settings: settings,
    ),
  );
}

Widget _host(WebworkAppState state) => MaterialApp(
  home: WebworkAppScope(
    state: state,
    child: const Scaffold(body: SafeArea(child: WebworkSettingsPanel())),
  ),
);

const _field = Key('webwork-settings-ai-node');
const _pick = Key('webwork-settings-ai-node-pick');
const _discover = Key('webwork-settings-ai-node-discover');
const _result = Key('webwork-settings-ai-node-found');

void main() {
  group('woneqrb4 the Node.js path in the AI settings section', () {
    testWidgets('WONEQRB4-30: the field is shown where a standalone transport '
        'exists, and the Choose button only where the host can pick a file',
        (tester) async {
      final state = _state(discoverNode: (_) async => _found);
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      expect(find.byKey(_field), findsOneWidget);
      expect(find.byKey(_discover), findsOneWidget);
      expect(find.byKey(_pick), findsNothing,
          reason: 'no host capability is bound, so no button promises one');
      expect(find.byKey(_result), findsNothing,
          reason: 'nothing has been looked for yet');
    });

    testWidgets('WONEQRB4-31: without a standalone transport the block is '
        'absent, not empty', (tester) async {
      final state = _state();
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-settings-ai')), findsOneWidget);
      expect(find.byKey(_field), findsNothing);
      expect(find.byKey(_discover), findsNothing);
    });

    testWidgets('WONEQRB4-32: a typed path is applied on submit and '
        'persisted; a cleared field is "discover" again', (tester) async {
      final written = <WebworkAiSettings>[];
      final state = _state(
        discoverNode: (_) async => _found,
        persist: (settings) async {
          written.add(settings);
          return true;
        },
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(_field));
      await tester.enterText(find.byKey(_field), ' /opt/node22/bin/node ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(state.ai.settings.nodePath, '/opt/node22/bin/node',
          reason: 'trimmed, and applied as a setting');
      expect(written.single.nodePath, '/opt/node22/bin/node');
      expect(
        WebworkAiSettings.decode(written.single.encode()).nodePath,
        '/opt/node22/bin/node',
        reason: 'the value has to survive the fragment, not just the object',
      );

      await tester.enterText(find.byKey(_field), '');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(state.ai.settings.nodePath, isNull);
      expect(written.last.encode(), isEmpty,
          reason: 'discover states nothing, rather than stating ""');
    });

    testWidgets('WONEQRB4-33: Discover runs the search over the settings as '
        'typed and shows what it found', (tester) async {
      final asked = <String?>[];
      final state = _state(
        discoverNode: (settings) async {
          asked.add(settings.nodePath);
          return settings.nodePath == null ? _found : _nothing;
        },
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(_discover));
      await tester.tap(find.byKey(_discover));
      await tester.pumpAndSettle();

      expect(asked, [null]);
      expect(find.byKey(_result), findsOneWidget);
      expect(find.text('Node.js found'), findsOneWidget);
      expect(find.textContaining('v25.6.1'), findsOneWidget,
          reason: 'the user sees which Node the app will run');

      // Typed but not yet submitted: Discover applies the field first, so it
      // searches for what the user is looking at.
      await tester.enterText(find.byKey(_field), '/usr/local/bin/node');
      await tester.tap(find.byKey(_discover));
      await tester.pumpAndSettle();

      expect(asked, [null, '/usr/local/bin/node']);
      expect(state.ai.settings.nodePath, '/usr/local/bin/node');
      expect(find.textContaining('No Node.js 20 or newer found'), findsOneWidget);
      expect(find.textContaining('v16.17.0, below 20'), findsOneWidget,
          reason: 'THE POINT: the report names what was there');
    });

    testWidgets('WONEQRB4-34: Choose runs the host\'s picker and the chosen '
        'path becomes the setting', (tester) async {
      final host = _PickingHost('/opt/homebrew/bin/node');
      final written = <WebworkAiSettings>[];
      final state = _state(
        discoverNode: (_) async => _found,
        actions: host,
        persist: (settings) async {
          written.add(settings);
          return true;
        },
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(_pick));
      await tester.tap(find.byKey(_pick));
      await tester.pumpAndSettle();

      expect(host.picks, 1);
      expect(state.ai.settings.nodePath, '/opt/homebrew/bin/node');
      expect(written.single.nodePath, '/opt/homebrew/bin/node');
      expect(
        tester.widget<TextField>(find.byKey(_field)).controller!.text,
        '/opt/homebrew/bin/node',
        reason: 'the field follows the picker',
      );
    });

    testWidgets('WONEQRB4-35: a cancelled picker changes nothing', (tester) async {
      final host = _PickingHost(null);
      final state = _state(
        discoverNode: (_) async => _found,
        actions: host,
        settings: const WebworkAiSettings(nodePath: '/x/node'),
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(find.byKey(_field)).controller!.text,
        '/x/node',
        reason: 'the stored setting is what the field starts with',
      );
      await tester.ensureVisible(find.byKey(_pick));
      await tester.tap(find.byKey(_pick));
      await tester.pumpAndSettle();
      expect(host.picks, 1);
      expect(state.ai.settings.nodePath, '/x/node');
    });

    test('WONEQRB4-36: a search that throws is kept as nothing found, never '
        'as an error the panel has to catch', () async {
      final controller = WebworkAiController(
        discoverNode: (_) async => throw StateError('no machine'),
        settings: const WebworkAiSettings(nodePath: '/x/node'),
      );
      addTearDown(controller.dispose);
      await controller.refreshNode();
      expect(controller.isDiscoveringNode, isFalse);
      expect(controller.nodeDiscovery?.found, isFalse);
      expect(controller.nodeDiscovery?.setting, '/x/node');
    });
  });
}
