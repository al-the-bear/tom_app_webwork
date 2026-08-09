import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'src/annotation_stores.dart';
import 'src/app_settings.dart';
import 'src/content_views.dart';
import 'src/local_file_actions.dart';

void main() {
  // path_provider (the settings-container location) needs the binding.
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const WebworkApp());
}

/// The Webwork standalone application: builds the composition root
/// ([WebworkAppState]) with a local-filesystem action set, the in-session key
/// store, the D28 background-sync loop and the D3 §1.2 settings container, then
/// hosts the [WebworkShell].
///
/// The two-stage start-up is deliberate. Everything the first frame needs is
/// built synchronously in [State.initState]; everything that needs IO — the
/// persisted keys, the settings container, the settings the loop should run
/// with — is hydrated afterwards and *applied* to the already-running objects.
/// The alternative, a `FutureBuilder` gate over the whole shell, would trade a
/// brief period of default settings for a splash screen on every launch,
/// including the many launches where there is nothing to read.
class WebworkApp extends StatefulWidget {
  const WebworkApp({super.key});

  @override
  State<WebworkApp> createState() => _WebworkAppState();
}

class _WebworkAppState extends State<WebworkApp> {
  late final WebworkKeyController _keys;
  late final WebworkTokenSource _tokens;
  late final WebworkLifecycleController _lifecycle;
  late final WebworkSyncScheduler _scheduler;
  late final WebworkAppState _app;

  WebworkAppSettings? _settings;

  @override
  void initState() {
    super.initState();
    _keys = WebworkKeyController(
      provider: WebworkKeyProvider(),
      store: InMemoryWebworkKeyStore(),
    );
    // Credentials come from the settings container, which is hydrated after the
    // first frame — so the source is indirect. Every consumer resolves a token
    // lazily, on first use of the backend that needs it, which is long after
    // start-up in practice and never at all in a local-only session.
    _tokens = WebworkAppTokenSource(() => _settings);
    // The composition root — not the shell — decides which storage backends
    // exist (D3 §5). This is the desktop build, so it registers both wave-1
    // tiers: the local filesystem and GitHub (D3 §2.3). A web build would
    // register GitHub alone and would not import `tom_webwork_io.dart` at all.
    //
    // GitHub is registered even though no token may be configured yet: the
    // backend authenticates lazily and raises `WebworkTokenRequiredException`
    // when it cannot, which is the accurate answer. Leaving it unregistered
    // would instead make a `github:` locator look like an unrecognised address.
    _lifecycle = WebworkLifecycleController(
      keys: _keys,
      backends: [
        const LocalFileSystemStorage(),
        WebworkGitHubStorage(tokens: _tokens),
      ],
    );
    // The scheduler owns the clock and nothing else (D28 §9): it drives whatever
    // units it is given — documents and collaboration sidecars alike — and asks
    // each for its own backend.
    _scheduler = WebworkSyncScheduler();
    _app = WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: _lifecycle,
      keys: _keys,
      sync: WebworkSyncController(
        scheduler: _scheduler,
        // The lifecycle's own store, so sync and save see the same container
        // through the same backend; two stores would reconcile different files.
        documentStore: _lifecycle.store,
        // The shell does not decide where user settings live (D3 §1.1); this
        // app puts them in the platform app-support directory, and says so
        // here rather than making the shell assume it.
        persistSettings: (settings) async =>
            await _settings?.persistSync(settings) ?? false,
      ),
      // D11 §1.1: one collaboration store per **folder**, shared by every
      // document in it. The controller does the scoping and the refcounting;
      // the factory below is the only part that has to know the three
      // backends, and it lives here because two of them sit behind non-default
      // `tom_webwork_core` entry points (seam S26).
      annotations: WebworkAnnotationController(
        settings: WebworkCollaborationSettings(),
        createStore: webworkAnnotationStores(
          keys: _keys.provider,
          tokens: _tokens,
          settings: () => _settings,
        ),
        // The D11 §5 pin, on the same terms as the sync group above: the shell
        // does not decide where settings live, so it asks. Without this a
        // migration would copy the annotations and then forget where it put
        // them — the next launch would resolve the folder back to the backend
        // whose store the operator had just retired.
        persistSettings: (settings) async =>
            await _settings?.persistCollaboration(settings) ?? false,
      ),
    );
    // Wire the local-filesystem lifecycle commands into the shell chrome.
    _app.actions = WebworkLocalFileActions(_app);
    // Register the production content-type editors (documents / spreadsheets /
    // calendars) into the shell's content-view registry (swd21).
    registerWebworkContentViews(_app);
    _scheduler.start();
    unawaited(_hydrate());
  }

  /// Loads the persisted keys, then the settings those keys unlock, and hands
  /// the D3 §1.2 `sync` group to the running loop.
  ///
  /// Ordered, not parallel: the settings container is a KDBX file whose key
  /// comes from the key store, so reading it before the keys reach the provider
  /// would find none and quietly fall back to the defaults.
  Future<void> _hydrate() async {
    await _keys.hydrate();
    final settings = await WebworkAppSettings.local(keys: _keys.provider);
    await settings.hydrate();
    if (!mounted) return;
    _settings = settings;
    // Through the controller rather than the scheduler, so the settings panel
    // rebuilds on the values it is showing — and by the *adopting* path, so
    // reading the container does not immediately commit it back.
    _app.sync.adoptSettings(settings.sync);
    // Adopted, never applied: a backend change is a D11 §5 migration that
    // copies annotations, so the controller deliberately leaves folders that
    // are already open on the store they were opened with.
    _app.annotations?.adoptSettings(settings.collaboration);
  }

  @override
  void dispose() {
    unawaited(_scheduler.dispose());
    _app.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Webwork',
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorSchemeSeed: Colors.indigo,
      ),
      home: WebworkAppScope(
        state: _app,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );
  }
}
