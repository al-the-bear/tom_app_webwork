import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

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
    // The composition root — not the shell — decides which storage backends
    // exist (D3 §5). This is the desktop build, so it registers the local
    // filesystem; a web build would register GitHub alone and would not import
    // `tom_webwork_io.dart` at all.
    _lifecycle = WebworkLifecycleController(
      keys: _keys,
      backends: const [LocalFileSystemStorage()],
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
