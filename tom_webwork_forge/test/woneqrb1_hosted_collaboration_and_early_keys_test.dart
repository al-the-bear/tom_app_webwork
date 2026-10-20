/// woneqrb1 — D12 §5 / D11: a Forge-hosted Webwork carries the session's
/// annotation controller, and a key remembered before the settings container
/// has opened is not lost.
///
/// - **Collaboration.** A comment written through the hosted D11 §8.1 panel —
///   opened by the `webwork.annotate` action from the editor's frame — lands
///   in the folder's collaboration store, in the sidecar form, and a
///   standalone `WebworkAppState` over the same folder, through the same
///   `tom_webwork_desktop` factory, reads it back. The Collaboration view and
///   the Collaboration and Identity settings sections render when hosted.
/// - **Early keys.** The container is opened behind a gate, a key is
///   remembered while it is still closed, and a second module over the same
///   directory and secret store — a relaunched Forge — opens the document
///   with no prompt (there is no navigator to prompt on).
/// - **Offline queue.** The Issues backend over `FakeGitHubServer`, with the
///   transport taken down: the write is queued in the module's data
///   directory, survives a deactivate/activate over it, and the module's own
///   loop delivers it on the first tick that finds the service answering.
///
/// **Deadline.** The settings container and a KDBX document each run a key
/// derivation.
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = 'e0b10000-0000-4000-8000-000000000001';
const _idText = 'e0b10000-0000-4000-8000-000000000002';
const _passphrase = 'correct horse';

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: _idRoot, sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: [const WebworkChild(ref: WebworkRef(sectionId: _idText))],
    ),
  ]);
  d.attachSection(WebworkSection(
    id: _idText,
    headline: 'Chapter one',
    type: WebworkSectionType.text,
  ));
  return d;
}

/// A Forge shell with [module] registered and activated.
DefaultShellApi _host(
  WebworkForgeModule module, {
  GlobalKey<NavigatorState>? navigatorKey,
}) {
  final shell = DefaultShellApi.withDefaults(
    fileSystemSeed: const {},
    appName: 'forge',
    navigatorKey: navigatorKey ?? GlobalKey<NavigatorState>(),
  );
  (shell.modules as DefaultModuleRegistry).register(module);
  module.activate(shell);
  return shell;
}

/// Real time until [condition] holds — a folder's store opening, a write
/// landing — pumping between checks so the tree follows.
Future<void> _until(
  WidgetTester tester,
  bool Function() condition, {
  required String what,
}) async {
  await tester.runAsync(() async {
    for (var i = 0; i < 300; i++) {
      await tester.pump();
      if (condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    fail('$what did not happen within 6 s');
  });
  await tester.pumpAndSettle();
}

/// The sidecar factory a standalone state over a local folder is given —
/// the same `tom_webwork_desktop` builder the module calls.
WebworkAnnotationController _standaloneAnnotations() =>
    WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      createStore: webworkAnnotationStores(
        keys: WebworkKeyProvider(),
        tokens: TomInMemoryTokenSource(const []),
        journalMedium: TomMemoryBundleMedium(),
        storageBackends: const [TomLocalFileSystemStorage()],
      ),
    );

class _SwitchableClient extends http.BaseClient {
  _SwitchableClient(this.inner);

  final http.Client inner;
  bool offline = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => offline
      ? Future.error(
          http.ClientException('the network is unreachable', request.url))
      : inner.send(request);
}

void main() {
  late Directory dir;
  late String folder, bundle, kdbx;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = workspaceZtmp().createTempSync('woneqrb1-');
    folder = '${dir.path}/docs';
    Directory(folder).createSync();
    bundle = '$folder/handbook.webwork';
    kdbx = '${dir.path}/vault/vault.webwork.kdbx';
    Directory('${dir.path}/vault').createSync();
    final hosting = WebworkForgeHosting.fresh();
    await hosting.keys.registerOverride(
      kdbx,
      const TomKeyMaterial(passphrase: _passphrase),
    );
    final app = webworkForgeDefaultApp(hosting);
    for (final locator in [bundle, kdbx]) {
      await app.lifecycle.save(
        WebworkOpenDocument(locator: locator, document: _doc()),
      );
    }
    app.dispose();
  });

  tearDownAll(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  /// Opens the bundle in a hosted editor rendered on screen, with the
  /// folder's collaboration store open.
  Future<({WebworkForgeModule module, ForgeWebworkEditor editor})> onScreen(
    WidgetTester tester, {
    required String dataDirectory,
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final navigatorKey = GlobalKey<NavigatorState>();
    final module = WebworkForgeModule(
      navigatorKey: navigatorKey,
      dataDirectory: dataDirectory,
    );
    await tester.runAsync(() async => _host(module, navigatorKey: navigatorKey));
    addTearDown(module.deactivate);
    final editor = (await tester.runAsync(() => module.openDocument(bundle)))!;
    editor.app.workspace.openSection(locator: bundle, sectionId: _idText);
    await tester.runAsync(() => tester.pumpWidget(MaterialApp(
          navigatorKey: navigatorKey,
          home: Scaffold(body: Builder(builder: editor.buildMain)),
        )));
    await _until(
      tester,
      () => editor.app.annotationsFor(bundle) != null,
      what: "the folder's collaboration store opening",
    );
    return (module: module, editor: editor);
  }

  group('WONEQRB1 collaboration in Forge', () {
    testWidgets(
        'WONEQRB1-1: a comment written through the hosted annotation panel '
        'lands in the folder\'s sidecar store, and a standalone state over '
        'the same folder reads it [1005]', (tester) async {
      final device = Directory('${dir.path}/device-1')..createSync();
      final h = await onScreen(tester, dataDirectory: device.path);
      final app = h.editor.app;
      expect(app.annotations, same(h.module.annotations),
          reason: 'the hosted state carries the session\'s controller');

      // D11 §8.1 through the shared action: the Annotations… entry Forge
      // offers at a text section, run from the editor's frame.
      final annotate = h.module.sharedAction(webworkAnnotateId);
      expect(annotate.isEnabled(), isTrue,
          reason: 'collaboration is configured for this folder');
      final run = annotate.execute(const <String, Object>{});
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('webwork-annotations-dialog')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('webwork-annotation-add-comment')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('webwork-comment-draft')),
        'Reviewed in Forge.',
      );
      final store = app.annotationsFor(bundle)! as WebworkAnnotationStoreBase;
      // The submit runs in real time: the write and its flush reach the
      // folder through the store, and a future started in the fake-async
      // zone would deliver there, where no pump reaches it.
      await tester.runAsync(
        () => tester.tap(find.byKey(const Key('webwork-comment-submit'))),
      );
      await _until(
        tester,
        () => store
            .annotationsFor(_idText)
            .comments
            .any((c) => c.body == 'Reviewed in Forge.'),
        what: 'the comment reaching the store',
      );
      // D11 §7.1.1: the folder's container is owned by the session's loop,
      // which the unit joined through `trackUnit` — so the write waits in the
      // unpushed queue until the loop's next cycle carries it into the
      // folder. One tick of the module's own loop is that cycle.
      expect(store.hasPendingWrites, isTrue);
      expect(
        h.module.sync!.isTracked('$folder/collaboration.webwork.yaml'),
        isTrue,
        reason: 'the collaboration unit joined the hosted loop (trackUnit)',
      );
      await tester.runAsync(() => h.module.sync!.scheduler!.tick());
      await _until(
        tester,
        () =>
            store
                .annotationsFor(_idText)
                .comments
                .any((c) => c.body == 'Reviewed in Forge.') &&
            !store.hasPendingWrites,
        what: 'the loop carrying the comment into the folder',
      );
      await tester.tap(find.descendant(
        of: find.byKey(const Key('webwork-annotations-dialog')),
        matching: find.byTooltip('Close'),
      ));
      await tester.pumpAndSettle();
      await run;

      // In the folder, in the sidecar form.
      expect(File('$folder/collaboration.webwork.yaml').existsSync(), isTrue);
      expect(store.scope.folder, folder);

      // The same folder, opened by a standalone state through the same
      // desktop factory.
      await tester.runAsync(() async {
        final annotations = _standaloneAnnotations();
        final keys = WebworkKeyController(
          provider: WebworkKeyProvider(),
          store: TomInMemoryKeyStore(),
        );
        final standalone = WebworkAppState(
          workspace: WebworkWorkspaceController(),
          lifecycle: WebworkLifecycleController(
            keys: keys,
            backends: const [TomLocalFileSystemStorage()],
          ),
          keys: keys,
          annotations: annotations,
        );
        await annotations.retain(bundle);
        expect(
          standalone
              .annotationsFor(bundle)!
              .annotationsFor(_idText)
              .comments
              .map((c) => c.body),
          contains('Reviewed in Forge.'),
        );
        standalone.dispose();
        annotations.dispose();
      });
    });

    testWidgets(
        'WONEQRB1-2: the Collaboration view and the Collaboration and Identity '
        'settings sections render when hosted [1005]', (tester) async {
      final device = Directory('${dir.path}/device-2')..createSync();
      final h = await onScreen(tester, dataDirectory: device.path);
      final navigatorKey = h.module.navigatorKey;

      final collaboration = h.module.views.firstWhere(
        (v) => v.title.value == 'Webwork Collaboration',
      );
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navigatorKey,
        home: Scaffold(body: Builder(builder: collaboration.buildMain)),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-collaboration')), findsOneWidget,
          reason: 'the folder\'s store is listed, not "not configured"');
      expect(
        find.text('Collaboration is not configured in this build.'),
        findsNothing,
      );

      await tester.pumpWidget(MaterialApp(
        navigatorKey: navigatorKey,
        home: Scaffold(
          body: Builder(builder: h.module.configPanels.single.builder),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(WebworkSettingsPanel), findsOneWidget);
      for (final (section, heading) in [
        (find.byType(WebworkIdentitySettingsSection), 'Identity'),
        (find.byType(WebworkCollaborationSettingsSection), 'Collaboration'),
      ]) {
        expect(section, findsOneWidget);
        expect(
          find.descendant(
            of: section,
            matching: find.widgetWithText(WebworkSettingsHeading, heading),
          ),
          findsOneWidget,
          reason: 'the $heading section has a body, not a SizedBox.shrink',
        );
      }
    });
  });

  group('WONEQRB1 early keys', () {
    test(
        'WONEQRB1-3: a key remembered while the container is still opening '
        'is in the keys group, and opens the document after a restart [1005]',
        () async {
      final device = Directory('${dir.path}/device-3')..createSync();
      final secrets = TomInMemorySecretStore();
      final opener = webworkForgeDeviceSettings(
        directory: device.path,
        secrets: secrets,
      );

      // First session: the container takes its time (a keychain read and a
      // key derivation, here a gate), and the prompt's "remember" lands
      // before it is open.
      final gate = Completer<void>();
      final first = WebworkForgeModule(
        openSettings: (keys, diagnostics) async {
          await gate.future;
          return opener(keys, diagnostics);
        },
      );
      _host(first);
      expect(first.settings, isNull, reason: 'the container is not open yet');
      await first.keys.registerOverride(
        kdbx,
        const TomKeyMaterial(passphrase: _passphrase),
        remember: true,
      );
      gate.complete();
      await first.settingsLoaded;
      expect(first.settings, isNotNull);
      expect(
        (await first.keys.inventory()).overriddenLocators,
        contains(kdbx),
        reason: 'the early key was carried into the container\'s keys group',
      );
      first.deactivate();

      // Second session: a relaunched Forge over the same device.
      final second = WebworkForgeModule(openSettings: opener);
      _host(second);
      addTearDown(second.deactivate);
      await second.settingsLoaded;
      expect((await second.keys.inventory()).overriddenLocators, [kdbx]);
      expect(
        await second.openDocument(kdbx),
        isNotNull,
        reason: 'the remembered key opened the container with no prompt — '
            'there is no navigator to prompt on',
      );
    });
  });

  group('WONEQRB1 offline annotation queue', () {
    const slug = 'acme/handbook';
    const remoteFolder = 'github:$slug/notes';
    const remoteLocator = '$remoteFolder/handbook.webwork.kdbx';
    const scope = WebworkAnnotationScope(remoteFolder);
    const idComment = 'e0b10000-0000-4000-8000-0000000000c1';

    /// A module whose Issues stores talk to [server] through [network], and
    /// whose queues are in [device] — built the way the module builds them,
    /// over the medium it hands the factory.
    WebworkForgeModule module(
      FakeGitHubServer server,
      _SwitchableClient network,
      Directory device,
    ) =>
        WebworkForgeModule(
          dataDirectory: device.path,
          annotationStores: (c) => (scope, backend, form) =>
              WebworkAnnotationStoreResult(WebworkGitHubIssueAnnotationStore(
                client: GitHubApiClient(
                  token: 'test-token',
                  httpClient: network,
                  baseUrl: FakeGitHubServer.baseUrl,
                  retryPolicy: GitHubRetryPolicy.none,
                  minMutativeInterval: Duration.zero,
                ),
                owner: 'acme',
                repo: 'handbook',
                scope: scope,
                journal: WebworkMediumAnnotationJournal(
                  medium: c.journalMedium,
                  path: WebworkMediumAnnotationJournal.pathFor(scope),
                ),
                listConsistencyWindow: Duration.zero,
                diagnostics: c.diagnostics,
              )),
        );

    List<String> commentsOn(FakeGitHubServer server) => [
          for (final issue in server.repo(slug).issues.values)
            for (final comment in issue.comments) comment.body,
        ];

    /// Pins the folder to the Issues backend and opens its store on the
    /// module's controller.
    Future<WebworkAnnotationStore> open(WebworkForgeModule m) async {
      final annotations = m.annotations!;
      annotations
        ..identity = const TomIdentity(
          displayName: 'Fake',
          authorId: 'fake-user',
        )
        ..adoptSettings(WebworkCollaborationSettings(
          backends: {remoteFolder: WebworkAnnotationBackend.githubIssues},
        ));
      await annotations.retain(remoteLocator);
      return annotations.storeForScope(scope)!;
    }

    test(
        'WONEQRB1-4: written offline, queued in the module\'s data directory, '
        'delivered by the module\'s loop after a restart [1005]', () async {
      final device = Directory('${dir.path}/device-4')..createSync();
      final server = FakeGitHubServer()..repo(slug);
      final network = _SwitchableClient(server.client);

      final first = module(server, network, device);
      _host(first);
      final store = await open(first);
      expect(first.sync!.scheduler!.retries, hasLength(1),
          reason: 'the folder joined the module\'s loop as a retry member');

      network.offline = true;
      await store.addComment(
        _idText,
        WebworkComment(
          id: idComment,
          created: DateTime.utc(2026, 10, 5, 9),
          author: 'fake-user',
          body: 'Written on a train, in Forge.',
        ),
      );
      await store.flush();
      expect(first.annotations!.offlineFailureCount, 1);
      expect(first.annotations!.errors, isEmpty,
          reason: 'being offline is not a refusal');
      expect(commentsOn(server), isEmpty);
      final queue = Directory(
        '${device.path}/${WebworkMediumAnnotationJournal.pathFor(scope)}',
      );
      expect(queue.existsSync(), isTrue,
          reason: 'the §7.3 queue is in the module\'s data directory');
      expect(queue.listSync(), isNotEmpty);
      first.deactivate();

      // A relaunched Forge over the same directory, with the network back.
      network.offline = false;
      final second = module(server, network, device);
      _host(second);
      addTearDown(second.deactivate);
      await open(second);
      // The open reports the queue and does not deliver it (D11 §7.3).
      expect(second.annotations!.offlineFailureCount, 1);
      expect(commentsOn(server), isEmpty);

      await second.sync!.scheduler!.tick();

      expect(second.annotations!.offlineFailureCount, 0);
      expect(commentsOn(server).single, contains('Written on a train'));
      expect(queue.listSync(), isEmpty, reason: 'delivered, so drained');
    });
  });
}
