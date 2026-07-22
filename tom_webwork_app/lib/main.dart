import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'src/content_views.dart';
import 'src/local_file_actions.dart';

void main() {
  runApp(const WebworkApp());
}

/// The Webwork standalone application: builds the composition root
/// ([WebworkAppState]) with a local-filesystem action set and the in-session
/// key store, then hosts the [WebworkShell].
class WebworkApp extends StatefulWidget {
  const WebworkApp({super.key});

  @override
  State<WebworkApp> createState() => _WebworkAppState();
}

class _WebworkAppState extends State<WebworkApp> {
  late final WebworkAppState _app;

  @override
  void initState() {
    super.initState();
    final keyController = WebworkKeyController(
      provider: WebworkKeyProvider(),
      store: InMemoryWebworkKeyStore(),
    );
    _app = WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: WebworkLifecycleController(keys: keyController),
      keys: keyController,
    );
    // Wire the local-filesystem lifecycle commands into the shell chrome.
    _app.actions = WebworkLocalFileActions(_app);
    // Register the production content-type editors (documents / spreadsheets /
    // calendars) into the shell's content-view registry (swd21).
    registerWebworkContentViews(_app);
    // Re-hydrate any persisted keys (no-op for the in-memory store today).
    keyController.hydrate();
  }

  @override
  void dispose() {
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
