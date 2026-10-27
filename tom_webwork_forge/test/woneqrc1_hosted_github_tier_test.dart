/// woneqrc1 — D3 §5 / D12 §1: a Forge-hosted Webwork registers both wave-1
/// storage tiers, so a `github:` document opens, saves and syncs in Forge as
/// it does in the standalone app.
///
/// - **Both tiers.** The session's backends are the local filesystem and
///   GitHub, from `tom_webwork_desktop`'s builder, and the D11 store factory
///   is given the same set (woneprpc76).
/// - **Open, edit, save, tick.** A document on the testkit's fake GitHub
///   opens into a hosted editor, an edit saved through Forge's save action
///   advances the fake server's head, and one tick of the session's loop
///   finds the document clean. Its repository folder lands in the
///   container's `locations` group.
/// - **Token.** With no token held, the hosted open asks on the shell's
///   navigator; a token entered there is kept for the session and the open
///   proceeds; a declined prompt opens nothing and reports nothing.
/// - **Picker.** The open command's picker offers a GitHub repository beside
///   a folder, and the locator typed into its dialog opens.
///
/// **Deadline.** The settings container runs a key derivation.
@Timeout(Duration(minutes: 3))
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/git.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_editors_shared/tom_editors_shared.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_test_support/roots.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = 'e0c10000-0000-4000-8000-000000000001';
const _idText = 'e0c10000-0000-4000-8000-000000000002';
const _slug = 'acme/handbook';
const _path = 'notes/handbook.webwork.zip';
const _folder = 'github:$_slug/notes';
const _locator = '$_folder/handbook.webwork.zip';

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

/// An authenticated client over [server], as a test hands the tier builder.
GitHubApiClient _client(FakeGitHubServer server) => GitHubApiClient(
      token: 'test-token',
      httpClient: server.client,
      baseUrl: FakeGitHubServer.baseUrl,
      retryPolicy: GitHubRetryPolicy.none,
      minMutativeInterval: Duration.zero,
    );

/// A fake server holding the document at [_locator].
Future<FakeGitHubServer> _seeded() async {
  final server = FakeGitHubServer()..repo(_slug);
  final store = WebworkDocumentStore(
    backends: [TomGitHubStorage.withClient(_client(server))],
    codecs: const [WebworkBundleDocumentCodec()],
  );
  await store.save(WebworkOpenDocument(locator: _locator, document: _doc()));
  return server;
}

/// The desktop tiers, the GitHub one over [server] — the production builder
/// with the client swapped, so what the module gets is what it ships with.
WebworkForgeStorageTiers _tiersOver(FakeGitHubServer server) =>
    (storage) => webworkDesktopStorageTiers(
          tokens: storage.tokens,
          secrets: TomInMemorySecretStore(),
          dataDirectory: storage.dataDirectory,
          diagnostics: storage.diagnostics,
          gitHubClient: _client(server),
        );

/// A `github:` backend that refuses until [tokens] holds one for the host,
/// then answers from [inner] — the production tier's refusal, over a server a
/// test can reach.
class _TokenGate extends TomStorage {
  _TokenGate(this.tokens, this.inner);

  final TomTokenSource tokens;
  final TomStorage inner;

  Future<void> _guard() async {
    if (await tokens.tokenFor(TomGitHubStorage.host) == null) {
      throw const TomTokenRequiredException(TomGitHubStorage.host);
    }
  }

  @override
  bool handles(String locator) => inner.handles(locator);

  @override
  Future<List<TomStorageEntry>> list(String locator) async {
    await _guard();
    return inner.list(locator);
  }

  @override
  Future<Uint8List> readBytes(String locator) async {
    await _guard();
    return inner.readBytes(locator);
  }

  @override
  Future<TomBundleMedium> readBundle(String locator) async {
    await _guard();
    return inner.readBundle(locator);
  }

  @override
  Future<String> commit(
    String locator,
    TomChangeset changeset, {
    String? expectedHead,
    String? message,
    TomCommitProgressSink? onProgress,
  }) async {
    await _guard();
    return inner.commit(
      locator,
      changeset,
      expectedHead: expectedHead,
      message: message,
      onProgress: onProgress,
    );
  }

  @override
  Future<void> delete(String locator) async {
    await _guard();
    return inner.delete(locator);
  }

  @override
  Future<String?> headOf(String locator) async {
    await _guard();
    return inner.headOf(locator);
  }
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

/// Real time until [condition] holds, pumping between checks.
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

void main() {
  late Directory dir;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = tomWorkspaceZtmp().createTempSync('woneqrc1-');
  });

  tearDownAll(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  group('WONEQRC1 both tiers hosted', () {
    test(
        'WONEQRC1-3: the session registers the local filesystem, GitHub and '
        'git, from the desktop builder, and the D11 factory is given the same set '
        '[1006]', () async {
      final device = Directory('${dir.path}/device-3')..createSync();
      final server = FakeGitHubServer()..repo(_slug);
      List<TomStorage>? givenToFactory;
      final module = WebworkForgeModule(
        dataDirectory: device.path,
        storageTiers: _tiersOver(server),
        annotationStores: (c) {
          givenToFactory = c.storageBackends;
          return webworkForgeAnnotationStores(c);
        },
      );
      expect(module.storageBackends, isNull,
          reason: 'no session before activate');
      _host(module);
      addTearDown(module.deactivate);
      final backends = module.storageBackends!;
      expect(backends, hasLength(3));
      expect(backends[0], isA<TomLocalFileSystemStorage>());
      expect(backends[1], isA<TomGitHubStorage>());
      expect(backends[2], isA<TomGitStorage>(), reason: 'D3 §2.5');
      expect(givenToFactory, same(backends),
          reason: 'one set for the documents and the sidecar (woneprpc76)');
      expect((backends[1] as TomGitHubStorage).cache,
          same(module.cache!.cache),
          reason: 'the GitHub tier reads through the session\'s cache');
      expect(module.cache!.controller.location,
          '${device.path}/${WebworkDeviceCache.directoryName}',
          reason: 'the D3 §3 cache is under the module\'s data directory');
    });

    test(
        'WONEQRC1-4: a github: document opened in Forge registers its '
        'repository folder in the container\'s `locations` group [1006]',
        () async {
      final device = Directory('${dir.path}/device-4')..createSync();
      final server = await _seeded();
      final module = WebworkForgeModule(
        dataDirectory: device.path,
        storageTiers: _tiersOver(server),
        openSettings: webworkForgeDeviceSettings(
          directory: device.path,
          secrets: TomInMemorySecretStore(),
        ),
      );
      _host(module);
      addTearDown(module.deactivate);
      await module.settingsLoaded;
      expect(module.settings, isNotNull, reason: 'the container opened');
      final editor = await module.openDocument(_locator);
      expect(editor, isNotNull);
      for (var i = 0;
          i < 300 &&
              !module.settings!.locations.any((l) => l.locator == _folder);
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(
        module.settings!.locations.map((l) => l.locator),
        contains(_folder),
        reason: 'the repository folder, as the standalone open registers it',
      );
    });

    testWidgets(
        'WONEQRC1-5: a github: document opens in Forge, an edit saved through '
        'Forge\'s save action advances the remote, and one tick of the '
        'session\'s loop finds it clean [1006]', (tester) async {
      final device = Directory('${dir.path}/device-5')..createSync();
      final server = await _seeded();
      final before = server.repo(_slug).refs['heads/main']!;
      final module = WebworkForgeModule(
        dataDirectory: device.path,
        storageTiers: _tiersOver(server),
      );
      await tester.runAsync(() async => _host(module));
      addTearDown(module.deactivate);

      final editor = (await tester.runAsync(() => module.openDocument(_locator)))!;
      final app = editor.app;
      expect(app.workspace.documents[_locator]!.sections[_idText]!.headline,
          'Chapter one');
      expect(app.cache, same(module.cache!.controller),
          reason: 'the hosted Settings area has the cache section');
      expect(module.sync!.isTracked(_locator), isTrue,
          reason: 'the document joined the session\'s loop');

      // Edit, then save the way Forge does: its save action on the editor.
      editor.app.workspace.openSection(locator: _locator, sectionId: _idText);
      await tester.runAsync(() => tester.pumpWidget(MaterialApp(
            home: Scaffold(body: Builder(builder: editor.buildMain)),
          )));
      await tester.pumpAndSettle();
      final document = app.workspace.documents[_locator]!;
      document.updateHeadline(_idText, 'Chapter one, saved from Forge');
      await tester.pump();
      expect(editor.isDirty.value, isTrue);
      await tester.runAsync(() async {
        expect(
          editor.executeAction(StandardEditingActions.saveActionId),
          isTrue,
        );
        for (var i = 0; i < 100 && document.dirty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });
      await tester.pumpAndSettle();
      expect(document.dirty, isFalse, reason: 'the store cleared it');
      final after = server.repo(_slug).refs['heads/main']!;
      expect(after, isNot(before), reason: 'the fake server\'s head advanced');
      expect(server.bytesAt(_slug, _path), isNotNull);

      // A fresh store over the same server reads the edit back.
      final reread = await tester.runAsync(() => WebworkDocumentStore(
            backends: [TomGitHubStorage.withClient(_client(server))],
            codecs: const [WebworkBundleDocumentCodec()],
          ).open(_locator));
      expect(reread!.document.sections[_idText]!.headline,
          'Chapter one, saved from Forge');

      // One tick of the session's loop: nothing to reconcile, nothing lost.
      await tester.runAsync(() => module.sync!.scheduler!.tick());
      await tester.pumpAndSettle();
      final status = module.sync!.statusFor(_locator);
      expect(status, isNotNull);
      expect(status!.state, TomSyncState.clean);
      expect(status.conflicts, isEmpty);
      expect(status.offline, isFalse);
      // The loop delivered the save: the head is past the seed, and a second
      // tick with nothing to deliver authors nothing.
      final ticked = server.repo(_slug).refs['heads/main']!;
      expect(ticked, isNot(before));
      await tester.runAsync(() => module.sync!.scheduler!.tick());
      expect(server.repo(_slug).refs['heads/main'], ticked,
          reason: 'a tick with nothing to deliver authors no commit');
      await tester.runAsync(() => tester.pumpWidget(const SizedBox()));
    });

    testWidgets(
        'WONEQRC1-6: with no token held the hosted open asks on the shell\'s '
        'navigator; a token entered is kept for the session and the open '
        'proceeds; declining opens nothing [1006]', (tester) async {
      final device = Directory('${dir.path}/device-6')..createSync();
      final server = await _seeded();
      final navigatorKey = GlobalKey<NavigatorState>();
      final module = WebworkForgeModule(
        navigatorKey: navigatorKey,
        dataDirectory: device.path,
        storageTiers: (storage) {
          final tiers = _tiersOver(server)(storage);
          return WebworkDesktopStorageTiers(
            backends: [
              tiers.backends[0],
              _TokenGate(storage.tokens, tiers.backends[1]),
            ],
            cache: tiers.cache,
          );
        },
      );
      final shell = (await tester
          .runAsync(() async => _host(module, navigatorKey: navigatorKey)))!;
      addTearDown(module.deactivate);
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: SizedBox()),
      ));

      // Declined: no tab, no error.
      final declined = module.openDocument(_locator);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tom-token-prompt')), findsOneWidget,
          reason: 'the shell\'s token prompt, on the host\'s navigator');
      expect(find.text('Access token for github.com'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tom-token-cancel')));
      await tester.pumpAndSettle();
      expect(await declined, isNull);
      expect(module.openEditors, isEmpty);
      expect(
        (shell.notifications as DefaultNotificationManager).history.value,
        isEmpty,
        reason: 'a declined prompt is not a failure',
      );

      // Entered: kept for the session, and the retry opens the document.
      final run = module.openDocument(_locator);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tom-token-secret')),
        'ghp_test',
      );
      await tester.runAsync(
        () => tester.tap(find.byKey(const Key('tom-token-confirm'))),
      );
      await _until(
        tester,
        () => module.openEditors.containsKey(_locator),
        what: 'the open proceeding with the token entered',
      );
      final editor = await run;
      expect(editor, isNotNull);
      final held = await module.openEditors[_locator]!.app.tokens!.listTokens();
      expect(held.map((t) => t.host), contains('github.com'),
          reason: 'held by the module\'s token source for the session');
      // The open landed in the test zone, where the loop's timer is a fake
      // one: released here, before the tree goes.
      module.deactivate();
      // Forge's diagnostics manager debounces its refresh on dispose.
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'WONEQRC1-7: the open command\'s picker offers a GitHub repository '
        'beside a folder, and the locator typed into its dialog opens [1006]',
        (tester) async {
      final device = Directory('${dir.path}/device-7')..createSync();
      final server = await _seeded();
      final navigatorKey = GlobalKey<NavigatorState>();
      final module = WebworkForgeModule(
        navigatorKey: navigatorKey,
        dataDirectory: device.path,
        storageTiers: _tiersOver(server),
      );
      await tester.runAsync(() async => _host(module, navigatorKey: navigatorKey));
      addTearDown(module.deactivate);
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: SizedBox()),
      ));

      final actions = module.openEditors.isEmpty
          ? null
          : module.openEditors.values.first.app.actions;
      expect(actions, isNull, reason: 'nothing open yet');
      final run = module.openDocumentAction.execute(const <String, Object>{});
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-location-picker')), findsOneWidget);
      expect(
        find.byKey(const Key('webwork-location-elsewhere-localFolder')),
        findsOneWidget,
        reason: 'a folder on this computer',
      );
      expect(
        find.byKey(const Key('webwork-location-elsewhere-gitHub')),
        findsOneWidget,
        reason: 'a GitHub repository, as the standalone desktop root offers',
      );
      await tester.tap(find.byKey(const Key('webwork-location-elsewhere-gitHub')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-github-locator-dialog')),
          findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('webwork-github-locator')),
        _locator,
      );
      await tester.runAsync(() => tester
          .tap(find.byKey(const Key('webwork-github-locator-confirm'))));
      await _until(
        tester,
        () => module.openEditors.containsKey(_locator),
        what: 'the picked locator opening',
      );
      final editor = await run;
      expect(editor, isA<ForgeWebworkEditor>());
      expect((editor as ForgeWebworkEditor).documentLocator, _locator);
      // Every hosted state's actions carry the module's `locations` ports,
      // so the Explorer lists LOCATIONS and the Settings area offers Add.
      final hosted = editor.app.actions;
      expect(hosted, isA<WebworkLocationBrowser>());
      expect(hosted, isA<WebworkLocationPicker>());
      module.deactivate();
      // Forge's diagnostics manager debounces its refresh on dispose.
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpWidget(const SizedBox());
    });
  });
}
