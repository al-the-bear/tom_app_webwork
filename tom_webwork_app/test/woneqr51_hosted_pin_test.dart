/// woneqr51 (1) — D13 §2.3 / §9: the stored `ai.hostedWorkspace` pin reaches
/// the hosted transport.
///
/// The pin is a setting, the settings container is read after the first
/// frame, and the hosted transport takes its workspace at construction. So
/// the claim is about this root: it rebuilds the transport selector when the
/// settings load with a pin, and again when the user changes it — and leaves
/// the selector alone for a settings change that is not the pin.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_core_agent_sdk/tom_core_agent_sdk.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

/// Stands in for the hosted transport: records the workspace it was built
/// for, whether it was probed, and whether it was closed. Never touches a
/// socket.
class _PinnedTransport implements AgentSdkServerTransport {
  /// Lives only where it was made: its state is the test's.
  @override
  AgentSdkServerTransport Function()? get sessionCopy => null;

  _PinnedTransport(this.workspaceName);

  final String? workspaceName;
  int probes = 0;
  bool closed = false;
  bool _connected = false;

  @override
  String get id => 'pinned:${workspaceName ?? '<any>'}';

  @override
  LlmCapabilities get capabilities => const LlmCapabilities(
    canComplete: true,
    canEmbed: false,
    maxContextTokens: 1000,
  );

  @override
  bool get isConnected => _connected;

  @override
  String? get unavailableReason => null;

  @override
  String? get selectionNotice => null;

  @override
  Future<bool> probe() async {
    probes++;
    return !closed;
  }

  @override
  Future<void> connect() async => _connected = true;

  @override
  Stream<AgentSdkCompletionEvent> complete(AgentSdkCompletionRequest request) =>
      Stream.value(const AgentSdkTrailed(LlmTextDelta('ok')));

  @override
  Future<void> close() async {
    closed = true;
    _connected = false;
  }
}

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('webwork-pin-'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// Launches the app with a transport factory that records every transport
  /// it builds, in order.
  Future<({WebworkAppState app, List<_PinnedTransport> built})> launch(
    WidgetTester tester,
    TomSecretStore secrets,
  ) async {
    final built = <_PinnedTransport>[];
    await tester.pumpWidget(
      WebworkApp(
        auditLog: AgentMemoryAuditLog(),
        aiTransports: (settings) {
          final transport = _PinnedTransport(settings.hostedWorkspace);
          built.add(transport);
          return [transport];
        },
        secrets: secrets,
        dataDirectory: dir.path,
      ),
    );
    await tester.pumpAndSettle();
    final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
    return (app: app, built: built);
  }

  Future<void> seedPin(TomSecretStore secrets, String pin) async {
    final seed = await WebworkAppSettings.local(
      keys: TomKdbxKeyProvider(),
      secrets: secrets,
      directory: dir.path,
    );
    expect(
      await seed.persistAi(WebworkAiSettings(hostedWorkspace: pin)),
      isTrue,
    );
  }

  testWidgets('WONEQR51-1a: a pin stored in the settings container reaches '
      'the transport once the settings load', (tester) async {
    final secrets = TomInMemorySecretStore();
    await tester.runAsync(() => seedPin(secrets, 'webwork'));

    final run = await launch(tester, secrets);
    await tester.runAsync(() async {
      // The selector work is queued behind the start-up probe; let it drain.
      for (var i = 0; i < 20 && run.built.last.probes == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();

    expect(run.app.ai.settings.hostedWorkspace, 'webwork');
    expect(
      [for (final t in run.built) t.workspaceName],
      [null, 'webwork'],
      reason:
          'built unpinned for the first frame, rebuilt pinned when the '
          'container was read',
    );
    expect(
      run.built.first.closed,
      isTrue,
      reason: 'the unpinned selector is disposed, not left connected',
    );
    expect(run.built.last.probes, 1);
    expect(
      run.app.ai.isAvailable,
      isTrue,
      reason: 'the provider the shell reads is the rebuilt one',
    );
  });

  testWidgets('WONEQR51-1b: changing the pin rebuilds the selector over the '
      'new workspace; a change that is not the pin does not', (tester) async {
    final run = await launch(tester, TomInMemorySecretStore());
    expect(
      [for (final t in run.built) t.workspaceName],
      [null],
      reason: 'nothing stored: no rebuild at load',
    );

    run.app.ai.applySettings(
      run.app.ai.settings.copyWith(hostedWorkspace: 'other-window'),
    );
    await tester.runAsync(() async {
      for (var i = 0; i < 20 && run.built.last.probes == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    expect(
      [for (final t in run.built) t.workspaceName],
      [null, 'other-window'],
    );
    expect(run.built.first.closed, isTrue);
    expect(run.built.last.probes, 1);

    run.app.ai.applySettings(run.app.ai.settings.copyWith(enabled: false));
    run.app.ai.applySettings(
      run.app.ai.settings.copyWith(folderEnabled: {'/docs': false}),
    );
    await tester.pump();
    expect(
      run.built,
      hasLength(2),
      reason: 'only the pin is a property of the transport',
    );

    run.app.ai.applySettings(
      run.app.ai.settings.copyWith(hostedWorkspace: null),
    );
    await tester.pump();
    expect(
      [for (final t in run.built) t.workspaceName],
      [null, 'other-window', null],
      reason: 'unpinning is a change of pin too',
    );
  });
}
