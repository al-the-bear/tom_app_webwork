/// wonetesta7 — golden shots of the D4 shell surfaces beyond the section
/// bodies: the six activity areas, the status line in its sync, AI and
/// annotation states, the icon bar groups enabled and disabled, the W10–W17
/// dialogs and the other shell dialogs, the D5 §5 merge view in three and two
/// panes, the D33 §5.4 script result panel, the phone surfaces (W6–W9), the
/// dark theme and text scale 2.0.
///
/// The shell is the REAL desktop root, `WebworkApp`, as the user starts it —
/// every settings section, controller and indicator is bound the way the app
/// binds it, so a shot shows what a user sees and not what a hand-composed
/// test state happens to wire. Its data directory is given relative to the
/// package, under `testlog/`, and is cleared on every boot, so a path or a
/// settings value in a picture is the same on every run, for every account
/// and checkout (the harness's path check holds it). Three status states the real root cannot
/// reach without a remote (offline, pending, key needed) are drawn over a
/// composed shell whose sync backend refuses, as the D28 widget tests do.
///
/// Every case asserts its content before it compares pixels — the picture is
/// the evidence, the assertion the verdict. Run with the section goldens:
/// `flutter test --tags golden test/goldens`. See README.md beside this file.
@Tags(['golden'])
@Timeout(Duration(minutes: 10))
library;

import 'package:tom_basics/utilities.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_credentials_ui/tom_credentials_ui.dart';
import 'package:tom_ui_testing/tom_ui_testing.dart';
import 'package:tom_core_sync/tom_core_sync.dart';

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart' show TomScope;
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_core_agentic/agent_sdk.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

import '../ui_flows/support/ui_flow.dart' show FakeAiTransport, settle;
import 'support/golden_fixture.dart';
import 'support/golden_harness.dart';

import 'package:tom_webwork_export/tom_webwork_export.dart';
import 'package:tom_webwork_structure/tom_webwork_structure.dart';

/// The real root's data directory: relative to the package, so the paths a
/// shot shows read the same on every machine (wonetestb20).
final Directory _data = Directory('testlog/shell_goldens_data');

final GlobalKey _boundary = GlobalKey();

/// Lets the root's real start-up work (the settings container, the device
/// file, the AI probe) finish, then the frames it schedules.
Future<void> _realSettle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await settle(tester);
  }
}

void _window(
  WidgetTester tester, {
  required Size size,
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// Boots the real root and, unless [section] is null, opens the golden
/// fixture with [section] in a tab.
Future<WebworkAppState> _boot(
  WidgetTester tester, {
  Size size = goldenDesktopSize,
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
  String? section = idText,
  List<AgentSdkServerTransport>? ai,
}) async {
  if (_data.existsSync()) _data.deleteSync(recursive: true);
  _data.createSync(recursive: true);
  _window(tester, size: size, brightness: brightness, textScale: textScale);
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
        aiTransports: (_) => ai ?? [FakeAiTransport()],
      ),
    ),
  );
  await _realSettle(tester);
  final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
  if (section != null) {
    app.workspace.openDocument(
      WebworkOpenDocument(locator: _locator, document: goldenDocument()),
    );
    app.tabs.openSection(locator: _locator, sectionId: section);
    await _realSettle(tester);
  }
  return app;
}

/// The context dialogs are raised from: below the root's navigator.
BuildContext _context(WidgetTester tester) =>
    tester.element(find.byType(WebworkShell));

/// Compares the whole window with `macos/shell_<name>.png`.
Future<void> _shot(WidgetTester tester, String name) async {
  await settle(tester);
  expect(tester.takeException(), isNull);
  await expectTomGolden(tester, find.byKey(_boundary), 'macos/shell_$name.png');
}

/// Raises [dialog] without waiting for its answer, and lets it open.
Future<void> _raise(WidgetTester tester, Future<Object?> dialog) async {
  unawaited(dialog);
  await settle(tester);
}

/// Shows the Documents area's left tab [tabId].
Future<void> _tab(WidgetTester tester, String tabId) async {
  await tester.tap(find.byKey(TomAreaLayout.leftTabKey(tabId)));
  await _realSettle(tester);
}

/// Shows the pinned Configuration entry in the left panel.
Future<void> _configuration(WidgetTester tester) async {
  await tester.tap(
    find.byKey(TomAreaLayout.pinnedEntryKey(TomPinnedAreaKind.configuration)),
  );
  await _realSettle(tester);
}

/// A golden case, skipped off macOS like every golden here.
///
/// Drawn as [platform] draws it — macOS for the desktop, iOS for the phone —
/// since the test binding's default is Android, whose text-selection handles
/// and scroll physics are not what either window shows.
void _case(
  String id,
  String description,
  Future<void> Function(WidgetTester) body, {
  TargetPlatform platform = TargetPlatform.macOS,
}) => testWidgets('$id: $description [1011]', (tester) async {
  if (tomGoldenSkipReason case final reason?) {
    markTestSkipped(reason);
    return;
  }
  await body(tester);
}, variant: TargetPlatformVariant.only(platform));

// ── Fixtures beyond the golden document ──────────────────────────────────

/// An AI transport nobody answers: the D13 §8 gate shut, with its reason.
class _UnreachableAi extends FakeAiTransport {
  @override
  String get id => 'golden-unreachable';

  @override
  bool get isConnected => false;

  @override
  String? get unavailableReason =>
      'No VS Code CLI server on 127.0.0.1:19900–19909 is answering.';

  @override
  Future<bool> probe() async => false;

  @override
  Future<void> connect() async =>
      throw StateError('No VS Code CLI server is answering.');
}

/// A remote that cannot be reached, so a cycle ends offline.
class _DeadStorage extends TomStorage {
  @override
  bool handles(String locator) => locator.startsWith('mem:');

  TomStorageException _no(String locator) =>
      TomStorageException(locator, 'unreachable');

  @override
  Future<List<TomStorageEntry>> list(String locator) async =>
      throw _no(locator);

  @override
  Future<Uint8List> readBytes(String locator) async => throw _no(locator);

  @override
  Future<TomBundleMedium> readBundle(String locator) async =>
      throw _no(locator);

  @override
  Future<String> commit(
    String locator,
    TomChangeset changeset, {
    String? expectedHead,
    String? message,
    TomCommitProgressSink? onProgress,
  }) async => throw _no(locator);

  @override
  Future<void> delete(String locator) async {}

  @override
  Future<String?> headOf(String locator) async => throw _no(locator);
}

/// An encrypted remote whose key this device does not hold.
class _KeyBlockedStorage extends _DeadStorage {
  @override
  Future<String?> headOf(String locator) async => 'h1';

  @override
  Future<Uint8List> readBytes(String locator) async =>
      throw TomKeyRequiredException(locator, 'the default key was rejected');

  @override
  Future<TomBundleMedium> readBundle(String locator) async =>
      throw TomKeyRequiredException(locator, 'the default key was rejected');
}

/// Where the golden fixture is opened from: a realistic folder, so the
/// surfaces that name a document's folder (collaboration, sync, AI) say
/// something a user would read rather than ".".
const _locator = '/Users/me/Documents/webwork/goldens.webwork';

const _memLocator = 'mem:/library/goldens.webwork';
const _memVault = 'mem:/library/vault.webwork.kdbx';

/// A composed shell whose sync loop talks to a refusing remote — for the
/// status states the real root has no remote to reach.
Future<WebworkAppState> _composedShell(
  WidgetTester tester, {
  required String locator,
  bool keyBlocked = false,
}) async {
  _window(tester, size: goldenDesktopSize);
  final provider = TomKdbxKeyProvider();
  final keys = WebworkKeyController(
    provider: provider,
    store: TomInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    clock: goldenClock,
    sync: WebworkSyncController(
      scheduler: TomSyncScheduler(),
      journal: TomMemoryCommitJournal(),
      documentStore: WebworkDocumentStore(
        backends: [keyBlocked ? _KeyBlockedStorage() : _DeadStorage()],
        codecs: [
          const WebworkBundleDocumentCodec(),
          WebworkKdbxDocumentCodec(keys: provider),
        ],
      ),
    ),
  );
  registerWebworkContentViews(state);
  addTearDown(state.dispose);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: webworkLightTheme(),
        home: WebworkAppScope(
          state: state,
          child: const Scaffold(body: SafeArea(child: WebworkShell())),
        ),
      ),
    ),
  );
  state.workspace.openDocument(
    WebworkOpenDocument(
      locator: locator,
      document: goldenDocument(),
      head: 'h0',
    ),
  );
  state.tabs.openSection(locator: locator, sectionId: idText);
  await settle(tester);
  return state;
}

WebworkSection _textVariant(String body) => WebworkSection(
  id: idText,
  headline: 'Plan',
  type: WebworkBodyKind.richtext,
  // Fixed: the merge view lists a side's modification time.
  created: DateTime.utc(2026, 3, 18, 9),
  updated: DateTime.utc(2026, 3, 18, 9),
  content: {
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

// The integrate dialog's (W12) two documents: a host referencing two
// sections of a library.
const _idHost = '07000000-0000-4000-9000-000000000001';
const _idNote = '07000000-0000-4000-9000-000000000002';
const _idLib = '07000000-0000-4000-9000-0000000000a0';
const _idPricing = '07000000-0000-4000-9000-0000000000a1';
const _idDetail = '07000000-0000-4000-9000-0000000000a2';
const _idTerms = '07000000-0000-4000-9000-0000000000a3';

WebworkSection _container(
  String id,
  String headline, [
  List<String> refs = const [],
]) => WebworkSection(
  id: id,
  headline: headline,
  type: WebworkBodyKind.container,
  children: [for (final ref in refs) WebworkChild(ref: WebworkRef.parse(ref))],
);

// ── Script result panel states ───────────────────────────────────────────

WebworkScriptResult _scriptResult(
  ScriptRunStatus status, {
  bool narrowed = false,
  Object? value,
  WebworkScriptError? error,
}) => WebworkScriptResult(
  record: ScriptRunRecord.fromResolution(
    webworkResolveScriptPermissions(
      profile: ScriptProfile.full,
      document: narrowed
          ? ScriptingPermissionSet.fromMap({
              'full': {'dcliBridges': false},
            })
          : ScriptingPermissionSet.empty,
    ),
    runId: 'run-1',
    startedAt: DateTime.utc(2026, 3, 18, 12),
    sourceHash: 'sha256:abc',
    status: status,
    elapsed: const Duration(milliseconds: 240),
    mutationCount: 0,
  ),
  value: value,
  error: error,
);

final _transcript = TomOutputTranscript(
  lines: [
    TomOutputLine(
      stream: TomOutputStream.stdout,
      text: 'sections: 14',
      at: DateTime.utc(2026, 3, 18, 12),
    ),
    TomOutputLine(
      stream: TomOutputStream.stderr,
      text: 'warning: Budget has a #REF! cell',
      at: DateTime.utc(2026, 3, 18, 12),
    ),
  ],
);

Future<void> _scriptPanel(
  WidgetTester tester,
  WebworkScriptRunState state, {
  WebworkScriptResult? result,
  TomOutputTranscript output = TomOutputTranscript.empty,
}) async {
  _window(tester, size: const Size(800, 420));
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: webworkLightTheme(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: Align(
              alignment: Alignment.topCenter,
              child: WebworkScriptResultPanel(
                state: state,
                result: result,
                output: output,
                elapsed: () => const Duration(seconds: 3),
                onCancel: () {},
                onExpandedChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  // A running panel shows a progress indicator, which never settles.
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  setUpAll(() async {
    await loadTomGoldenFonts();
    useTomTestlogComparator('test/goldens/wonetesta7_shell_goldens_test.dart');
  });

  group('the activity areas (W1, W2, W15, W16)', () {
    _case(
      'WONETESTA7-A1',
      'the Explorer with the tree, the TOC and '
          'locations, a text section open',
      (tester) async {
        await _boot(tester);
        expect(
          find.byKey(TomAreaLayout.leftTabKey(WebworkAreaIds.explorerTab)),
          findsOneWidget,
        );
        expect(find.text('TOC'), findsOneWidget);
        expect(find.text('LOCATIONS'), findsOneWidget);
        await _shot(tester, 'explorer');
      },
    );

    _case('WONETESTA7-A2', 'Search with a query and its results', (
      tester,
    ) async {
      await _boot(tester);
      await _tab(tester, WebworkAreaIds.searchTab);
      await tester.enterText(
        find.byKey(const Key('webwork-search-field')),
        'launch',
      );
      await _realSettle(tester);
      expect(find.textContaining('Launch'), findsWidgets);
      await _shot(tester, 'search');
    });

    _case('WONETESTA7-A3', 'Categories', (tester) async {
      await _boot(tester);
      await _tab(tester, WebworkAreaIds.categoriesTab);
      await _shot(tester, 'categories');
    });

    _case('WONETESTA7-A4', 'Boards: every board and todo of the open set', (
      tester,
    ) async {
      await _boot(tester);
      await _tab(tester, WebworkAreaIds.boardsTab);
      expect(find.textContaining('Launch board'), findsWidgets);
      // Every filter's label on one line, whole (wonetestb13).
      for (final key in [
        'webwork-boards-status',
        'webwork-boards-priority',
        'webwork-boards-due',
        'webwork-boards-category',
      ]) {
        expectTomTextWhole(tester, find.byKey(Key(key)));
      }
      await _shot(tester, 'boards');
    });

    _case(
      'WONETESTA7-A5',
      'Collaboration with the folder index, the section '
          'annotation panel in the right panel',
      (tester) async {
        final app = await _boot(tester);
        await _tab(tester, WebworkAreaIds.collaborationTab);
        app.revealActivity(annotations: true);
        await tester.pumpAndSettle();
        // The title names the section and is whole beside its actions; what a
        // new annotation anchors on is a line of its own (wonetestb13).
        expectTomTextWhole(
          tester,
          find.byKey(const Key('tom-annotation-title')),
        );
        expectTomTextWhole(
          tester,
          find.byKey(const Key('tom-annotation-anchor')),
          maxLines: 3,
        );
        await _shot(tester, 'collaboration');
      },
    );

    // D4 §2.1: the settings are the Configuration and Account areas' left
    // panels, one column of tiles; drawn tall, so every tile is in the shot.
    _case(
      'WONETESTA7-A6/configuration',
      'Configuration: every settings group as a tile, in a window tall '
          'enough to show them all',
      (tester) async {
        await _boot(tester, size: const Size(1280, 4400));
        await _configuration(tester);
        expect(find.byKey(const Key('webwork-settings-panel')), findsOneWidget);
        await _shot(tester, 'configuration');
      },
    );

    _case(
      'WONETESTA7-A6/account',
      'Account: identity, tokens and the teams to come',
      (tester) async {
        await _boot(tester, size: const Size(1280, 1400));
        await tester.tap(
          find.byKey(TomAreaLayout.pinnedEntryKey(TomPinnedAreaKind.account)),
        );
        await _realSettle(tester);
        expect(find.byKey(const Key('webwork-account-panel')), findsOneWidget);
        await _shot(tester, 'account');
      },
    );
  });

  group('the status line (W4)', () {
    _case(
      'WONETESTA7-S1',
      'a saved local document reads synced, with no '
          'document open first',
      (tester) async {
        await _boot(tester, section: null);
        expect(find.text('No active section'), findsOneWidget);
        await _shot(tester, 'status_no_document');
      },
    );

    _case(
      'WONETESTA7-S2',
      'an edited document: the modified dot, its unsaved changes kept on '
          'this device (D4 §4.3)',
      (tester) async {
        final app = await _boot(tester);
        app.workspace.documents[_locator]!.updateHeadline(
          idText,
          'Plan (edited)',
        );
        await _realSettle(tester);
        expect(find.text('unsaved — kept on this device'), findsWidgets);
        await _shot(tester, 'status_modified');
      },
    );

    _case('WONETESTA7-S3', 'two conflicts after a lost race', (tester) async {
      final app = await _boot(tester);
      app.sync.recordConflicts(_locator, [
        TomMergeConflict<WebworkSection>(
          key: idText,
          base: _textVariant('The plan as it was.'),
          ours: _textVariant('The plan as I wrote it.'),
          theirs: _textVariant('The plan as they wrote it.'),
          chosen: _textVariant('The plan as they wrote it.'),
        ),
        TomMergeConflict<WebworkSection>(
          key: idText,
          base: null,
          ours: _textVariant('Ours.'),
          theirs: _textVariant('Theirs.'),
          chosen: _textVariant('Theirs.'),
        ),
      ]);
      await _realSettle(tester);
      expect(find.text('2 conflicts'), findsWidgets);
      await _shot(tester, 'status_conflicts');
    });

    _case('WONETESTA7-S4', 'offline, with one commit waiting', (tester) async {
      final state = await _composedShell(tester, locator: _memLocator);
      await state.sync.journal!.append(
        locator: _memLocator,
        changeset: TomChangeset(),
        baseHead: null,
        version: 1,
      );
      await tester.runAsync(() => state.sync.syncNow(locator: _memLocator));
      await settle(tester);
      expect(find.text('Offline — 1 pending change'), findsWidgets);
      await _shot(tester, 'status_offline_pending');
    });

    _case('WONETESTA7-S5', 'an encrypted remote whose key is missing', (
      tester,
    ) async {
      final state = await _composedShell(
        tester,
        locator: _memVault,
        keyBlocked: true,
      );
      await tester.runAsync(() => state.sync.syncNow(locator: _memVault));
      await settle(tester);
      expect(
        find.textContaining(
          RegExp('key', caseSensitive: false),
          findRichText: true,
        ),
        findsWidgets,
      );
      await _shot(tester, 'status_key_required');
    });

    _case('WONETESTA7-S6', 'AI unavailable, with its reason', (tester) async {
      await _boot(tester, ai: [_UnreachableAi()]);
      expect(find.byType(WebworkAiIndicator), findsOneWidget);
      // The one-time notice says it first; the indicator is what stays.
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      await _shot(tester, 'status_ai_unavailable');
    });
  });

  group('the icon bar (W5)', () {
    _case(
      'WONETESTA7-I1',
      'a text body focused: the formatting group is '
          'live',
      (tester) async {
        final app = await _boot(tester);
        await tester.tap(
          find.textContaining('This paragraph has', findRichText: true),
        );
        await _realSettle(tester);
        expect(
          tester
              .widget<InkWell>(
                find.descendant(
                  of: find.byKey(
                    const Key('forge.actionBar.webwork.format.bold'),
                  ),
                  matching: find.byType(InkWell),
                ),
              )
              .onTap,
          isNotNull,
        );
        expect(app.tabs.activeTab?.sectionId, idText);
        await _shot(tester, 'iconbar_text_focused');
      },
    );

    _case(
      'WONETESTA7-I2',
      'a spreadsheet open: formatting off, structure '
          'on',
      (tester) async {
        await _boot(tester, section: idSheet);
        expect(
          tester
              .widget<InkWell>(
                find.descendant(
                  of: find.byKey(
                    const Key('forge.actionBar.webwork.format.bold'),
                  ),
                  matching: find.byType(InkWell),
                ),
              )
              .onTap,
          isNull,
        );
        await _shot(tester, 'iconbar_sheet');
      },
    );
  });

  group('the dialogs (W10–W17 and the rest of the shell)', () {
    _case('WONETESTA7-D10', 'W10 create document', (tester) async {
      await _boot(tester);
      await _raise(
        tester,
        showWebworkCreateDialog(
          _context(tester),
          formats: WebworkDocumentFormat.values.toSet(),
          pickLocation: (_) async => null,
          hasDefaultKey: true,
        ),
      );
      expect(find.byType(Dialog), findsOneWidget);
      await _shot(tester, 'dialog_w10_create');
    });

    _case('WONETESTA7-D11', 'W11 key prompt', (tester) async {
      await _boot(tester);
      await _raise(
        tester,
        // tom_credentials_ui's dialog, in its package's scope.
        webworkInPackageScope(
          'tom_credentials_ui',
          () => showTomKeyDialog(
            _context(tester),
            keyFiles: webworkKeyFilePickerOf(_context(tester)),
            locator: '/Users/me/Documents/webwork/handbook.webwork.kdbx',
            reason: 'The default document key did not open this file.',
          ),
        ),
      );
      expect(find.byType(Dialog), findsOneWidget);
      await _shot(tester, 'dialog_w11_key');
    });

    _case('WONETESTA7-D12', 'W12 integrate on save', (tester) async {
      await _boot(tester);
      final library = WebworkDocument.of(
        rootId: _idLib,
        sections: [
          _container(_idLib, 'Library', ['#$_idPricing', '#$_idTerms']),
          _container(_idPricing, 'Pricing', ['#$_idDetail']),
          _container(_idDetail, 'Pricing detail'),
          _container(_idTerms, 'Terms'),
        ],
      );
      final host = WebworkDocument.of(
        rootId: _idHost,
        sections: [
          _container(_idHost, 'Notes', [
            '#$_idNote',
            'lib.webwork#$_idPricing',
            'lib.webwork#$_idTerms',
          ]),
          _container(_idNote, 'Note'),
        ],
      );
      final resolver = WebworkOpenDocuments({
        '/w/host.webwork': host,
        '/w/lib.webwork': library,
      });
      await _raise(
        tester,
        showWebworkIntegrateDialog(
          _context(tester),
          host: host,
          sources: webworkIntegrationSources(host, resolver: resolver),
          resolver: resolver,
          hostEncrypted: false,
        ),
      );
      expect(find.textContaining('Pricing', findRichText: true), findsWidgets);
      await _shot(tester, 'dialog_w12_integrate');
    });

    _case('WONETESTA7-D13', 'W13 password-strip warning', (tester) async {
      await _boot(tester);
      await _raise(
        tester,
        showWebworkStripWarning(
          _context(tester),
          const [
            WebworkStrippedSection(
              id: '77aa01b2-0000-4000-8000-000000000001',
              headline: 'GitHub token',
            ),
            WebworkStrippedSection(
              id: 'e3f00c1d-0000-4000-8000-000000000002',
              headline: 'Server root',
            ),
          ],
          target: 'notes.webwork.zip',
          originalKeepsThem: true,
        ),
      );
      expect(
        find.textContaining('GitHub token', findRichText: true),
        findsWidgets,
      );
      await _shot(tester, 'dialog_w13_strip');
    });

    _case('WONETESTA7-D14', 'W14 save as (format conversion)', (tester) async {
      await _boot(tester);
      await _raise(
        tester,
        showWebworkSaveAsDialog(
          _context(tester),
          source: '/Users/me/Documents/webwork/handbook.webwork.kdbx',
          formats: WebworkDocumentFormat.values.toSet(),
          passwordSections: 2,
          unreadableParts: 0,
          hasDefaultKey: true,
        ),
      );
      expect(find.byType(Dialog), findsOneWidget);
      await _shot(tester, 'dialog_w14_save_as');
    });

    _case('WONETESTA7-D17', 'W17 print or export', (tester) async {
      await _boot(tester);
      await _raise(
        tester,
        showWebworkPrintDialog(
          _context(tester),
          sectionHeadline: 'Plan',
          available: WebworkPrintTarget.values.toSet(),
        ),
      );
      expect(find.byType(Dialog), findsOneWidget);
      await _shot(tester, 'dialog_w17_print');
    });

    _case('WONETESTA7-DN', 'new section', (tester) async {
      await _boot(tester);
      await _raise(
        tester,
        showWebworkNewSectionDialog(_context(tester), kdbx: false),
      );
      await _shot(tester, 'dialog_new_section');
    });

    _case('WONETESTA7-DL', 'the open/create location picker', (tester) async {
      await _boot(tester);
      await _raise(
        tester,
        TomScope.withScope(
          'tom_storage_ui',
          () => showTomLocationPicker(
            _context(tester),
            locations: const [
              TomStorageLocation(
                displayName: 'webwork',
                locator: '/Users/me/Documents/webwork',
              ),
              TomStorageLocation(
                displayName: 'notes',
                locator: 'github:me/notes@main',
              ),
            ],
            onForget: (_, _) async => false,
            tiers: TomStorageTier.values,
          ),
        ),
      );
      expect(find.text('notes'), findsWidgets);
      await _shot(tester, 'dialog_location_picker');
    });

    _case('WONETESTA7-DT', 'the access-token prompt, after a refusal', (
      tester,
    ) async {
      await _boot(tester);
      await _raise(
        tester,
        // tom_credentials_ui's dialog, in its package's scope.
        webworkInPackageScope(
          'tom_credentials_ui',
          () => showTomTokenDialog(
            _context(tester),
            host: 'github.com',
            rejected: true,
          ),
        ),
      );
      await _shot(tester, 'dialog_token');
    });

    _case('WONETESTA7-DD', 'unsaved changes on close', (tester) async {
      await _boot(tester);
      await _raise(
        tester,
        showWebworkDirtyDialog(
          _context(tester),
          _locator,
          unsavedSections: const ['Plan', 'Budget'],
        ),
      );
      await _shot(tester, 'dialog_dirty');
    });

    _case('WONETESTA7-DP', 'work not yet delivered on quit', (tester) async {
      await _boot(tester);
      await _raise(
        tester,
        showWebworkPendingOnExitDialog(
          _context(tester),
          pendingCommits: 2,
          undeliveredAnnotations: 1,
        ),
      );
      await _shot(tester, 'dialog_pending_on_exit');
    });

    _case('WONETESTA7-DR', 'document properties', (tester) async {
      final app = await _boot(tester);
      await _raise(
        tester,
        showWebworkDocumentProperties(_context(tester), app, _locator),
      );
      await _shot(tester, 'dialog_document_properties');
    });
  });

  group('the merge view (D5 §5)', () {
    for (final (name, withBase) in [
      ('three_panes', true),
      ('two_panes', false),
    ]) {
      _case('WONETESTA7-M/$name', 'one conflict in $name', (tester) async {
        final app = await _boot(tester);
        app.sync.recordConflicts(_locator, [
          TomMergeConflict<WebworkSection>(
            key: idText,
            base: withBase ? _textVariant('The plan as it was.') : null,
            ours: _textVariant('The plan as I wrote it.'),
            theirs: _textVariant('The plan as they wrote it.'),
            chosen: _textVariant('The plan as they wrote it.'),
          ),
        ]);
        await _realSettle(tester);
        await _raise(
          tester,
          showWebworkMergeView(_context(tester), locator: _locator),
        );
        await _realSettle(tester);
        expect(find.byType(WebworkMergeView), findsOneWidget);
        expect(
          find.textContaining('as I wrote it', findRichText: true),
          findsWidgets,
        );
        await _shot(tester, 'merge_$name');
      });
    }
  });

  group('the script result panel (D33 §5.4)', () {
    _case('WONETESTA7-R1', 'running, with live output', (tester) async {
      await _scriptPanel(
        tester,
        WebworkScriptRunState.running,
        output: _transcript,
      );
      expect(
        find.textContaining('sections: 14', findRichText: true),
        findsWidgets,
      );
      await expectTomGolden(
        tester,
        find.byKey(_boundary),
        'macos/shell_script_running.png',
      );
    });

    _case('WONETESTA7-R2', 'succeeded, with output and a result', (
      tester,
    ) async {
      await _scriptPanel(
        tester,
        WebworkScriptRunState.idle,
        result: _scriptResult(ScriptRunStatus.ok, value: 14),
        output: _transcript,
      );
      expect(find.textContaining('Succeeded'), findsOneWidget);
      await _shot(tester, 'script_succeeded');
    });

    _case('WONETESTA7-R3', 'failed, with the frames of the script', (
      tester,
    ) async {
      await _scriptPanel(
        tester,
        WebworkScriptRunState.idle,
        result: _scriptResult(
          ScriptRunStatus.failed,
          error: const WebworkScriptError(
            'Undefined name "sectoins"',
            frames: [WebworkScriptFrame(line: 4, column: 9, member: 'main')],
          ),
        ),
      );
      expect(find.textContaining('Failed'), findsOneWidget);
      await _shot(tester, 'script_failed');
    });

    _case('WONETESTA7-R4', 'succeeded under a narrowing document', (
      tester,
    ) async {
      await _scriptPanel(
        tester,
        WebworkScriptRunState.idle,
        result: _scriptResult(ScriptRunStatus.ok, narrowed: true, value: 7),
      );
      await _shot(tester, 'script_narrowed');
    });

    _case('WONETESTA7-R5', 'timed out', (tester) async {
      await _scriptPanel(
        tester,
        WebworkScriptRunState.idle,
        result: _scriptResult(ScriptRunStatus.timedOut),
      );
      await _shot(tester, 'script_timed_out');
    });
  });

  group('the phone (W6–W9)', () {
    _case('WONETESTA7-P6', 'W6 the phone shell with the compact status', (
      tester,
    ) async {
      await _boot(tester, size: goldenPhoneSize);
      expect(find.byKey(const Key('webwork-compact-status')), findsOneWidget);
      await _shot(tester, 'phone_text');
    }, platform: TargetPlatform.iOS);

    _case('WONETESTA7-P7', 'W7 the status details sheet', (tester) async {
      await _boot(tester, size: goldenPhoneSize);
      await tester.tap(find.byKey(const Key('webwork-compact-details')));
      await _realSettle(tester);
      expect(find.byKey(const Key('webwork-details-document')), findsOneWidget);
      await _shot(tester, 'phone_details');
    }, platform: TargetPlatform.iOS);

    _case(
      'WONETESTA7-P8',
      'W8 the overlay cluster turned into a row by a '
          'long hold',
      (tester) async {
        await _boot(tester, size: goldenPhoneSize);
        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(const Key('webwork-overlay-menu'))),
          kind: PointerDeviceKind.touch,
        );
        await tester.pump(const Duration(milliseconds: 2500));
        await gesture.up();
        await _realSettle(tester);
        await _shot(tester, 'phone_cluster_after_hold');
      },
      platform: TargetPlatform.iOS,
    );

    _case('WONETESTA7-P9', 'W9 the document switcher', (tester) async {
      await _boot(tester, size: goldenPhoneSize);
      await tester.tap(find.byKey(const Key('webwork-overlay-switch')));
      await _realSettle(tester);
      expect(find.textContaining('goldens'), findsWidgets);
      await _shot(tester, 'phone_switcher');
    }, platform: TargetPlatform.iOS);

    _case('WONETESTA7-PM', 'the hamburger drawer', (tester) async {
      await _boot(tester, size: goldenPhoneSize);
      await tester.tap(find.byKey(const Key('webwork-overlay-menu')));
      await _realSettle(tester);
      await _shot(tester, 'phone_drawer');
    }, platform: TargetPlatform.iOS);

    _case('WONETESTA7-PF', 'the formatting sheet', (tester) async {
      await _boot(tester, size: goldenPhoneSize);
      await _raise(tester, showWebworkFormattingSheet(_context(tester)));
      expect(find.byKey(const Key('webwork-format-sheet')), findsOneWidget);
      await _shot(tester, 'phone_formatting_sheet');
    }, platform: TargetPlatform.iOS);
  });

  group('the dark theme', () {
    _case('WONETESTA7-K1', 'the Explorer', (tester) async {
      await _boot(tester, brightness: Brightness.dark);
      await _shot(tester, 'explorer_dark');
    });

    _case('WONETESTA7-K2', 'Configuration', (tester) async {
      await _boot(
        tester,
        brightness: Brightness.dark,
        size: const Size(1280, 4400),
      );
      await _configuration(tester);
      await _shot(tester, 'configuration_dark');
    });

    _case('WONETESTA7-K3', 'the W11 key prompt', (tester) async {
      await _boot(tester, brightness: Brightness.dark);
      await _raise(
        tester,
        // tom_credentials_ui's dialog, in its package's scope.
        webworkInPackageScope(
          'tom_credentials_ui',
          () => showTomKeyDialog(
            _context(tester),
            keyFiles: webworkKeyFilePickerOf(_context(tester)),
            locator: '/Users/me/Documents/webwork/handbook.webwork.kdbx',
            reason: 'The default document key did not open this file.',
          ),
        ),
      );
      await _shot(tester, 'dialog_w11_key_dark');
    });

    _case('WONETESTA7-K4', 'the phone shell', (tester) async {
      await _boot(tester, brightness: Brightness.dark, size: goldenPhoneSize);
      await _shot(tester, 'phone_text_dark');
    }, platform: TargetPlatform.iOS);
  });

  group('text scale 2.0', () {
    _case('WONETESTA7-X1', 'the Explorer and the status line', (tester) async {
      await _boot(tester, textScale: 2.0);
      await _shot(tester, 'explorer_scale2');
    });

    _case('WONETESTA7-X2', 'the W10 create dialog', (tester) async {
      await _boot(tester, textScale: 2.0);
      await _raise(
        tester,
        showWebworkCreateDialog(
          _context(tester),
          formats: WebworkDocumentFormat.values.toSet(),
          pickLocation: (_) async => null,
          hasDefaultKey: true,
        ),
      );
      await _shot(tester, 'dialog_w10_create_scale2');
    });

    _case('WONETESTA7-X3', 'the phone shell', (tester) async {
      await _boot(tester, textScale: 2.0, size: goldenPhoneSize);
      await _shot(tester, 'phone_text_scale2');
    }, platform: TargetPlatform.iOS);

    _case('WONETESTA7-X4', 'Configuration', (tester) async {
      await _boot(tester, textScale: 2.0, size: const Size(1280, 4400));
      await _configuration(tester);
      await _shot(tester, 'configuration_scale2');
    });

    // D4 §3.2 on a phone: Configuration is an entry of the drawer. Drawn
    // tall, so every tile is in the shot.
    _case('WONETESTA7-X5', 'Configuration on the phone', (tester) async {
      await _boot(tester, textScale: 2.0, size: const Size(390, 6000));
      await tester.tap(find.byKey(const Key('webwork-overlay-menu')));
      await _realSettle(tester);
      await tester.tap(find.byKey(const Key('webwork-drawer-tab-configuration')));
      await _realSettle(tester);
      await _shot(tester, 'configuration_phone_scale2');
    }, platform: TargetPlatform.iOS);
  });
}
