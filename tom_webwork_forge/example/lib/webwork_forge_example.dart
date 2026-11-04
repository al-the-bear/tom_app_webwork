/// The composition of the Forge-hosted Webwork application.
///
/// A Forge shell over a workspace folder, with Forge's own built-in editors
/// module and Webwork's [WebworkForgeModule] registered in it. Webwork
/// documents open through the module's `openUri` — from the command line,
/// from Forge's own open paths, or from the module's File-menu actions — and
/// its five panels dock in Forge's side panels.
///
/// Everything Webwork-specific is the module's: this file names the shell,
/// the layout and where the settings container lives, and nothing else. A
/// capability present in the standalone app and absent here (the formula
/// backend choice) is absent because this root does not hand it in — not
/// because anything here forks the shared code (seam S25).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_file_system/io.dart';

/// One running Forge shell with Webwork in it, over [workspace].
class WebworkForgeExampleHost {
  WebworkForgeExampleHost._({
    required this.workspace,
    required this.shell,
    required this.webwork,
    required this.application,
  });

  /// Builds the shell, registers and activates the built-in editors and
  /// Webwork, and lays the Webwork panels out.
  ///
  /// [settingsDirectory] is where Webwork keeps its D3 §1.1 device container
  /// for this application (D12 §5), and — as the module's data directory —
  /// its D3 §4 commit journal and D11 §7.3 annotation queues. [secrets] holds
  /// the container's key; the platform keychain unless a test says otherwise.
  factory WebworkForgeExampleHost.create({
    required Directory workspace,
    required String settingsDirectory,
    required GlobalKey<NavigatorState> navigatorKey,
    TomSecretStore? secrets,
    WebworkAiTransportsFor Function(TomDiagnostics diagnostics)? aiTransports,
  }) {
    final shell = DefaultShellApi.withDefaultsAndFileSystem(
      fileSystem: TomLocalFileSystem(workspace.path),
      appName: 'Webwork in Forge',
      navigatorKey: navigatorKey,
    );
    (shell.systemState as DefaultSystemState)
        .setWorkspaceRootPath(workspace.path);
    final registry = shell.modules as DefaultModuleRegistry;

    final editors = TomForgeShellModule();
    editors.activate(shell);
    registry.register(editors);

    final webwork = WebworkForgeModule(
      navigatorKey: navigatorKey,
      openSettings: secrets == null
          ? webworkForgeDeviceSettings(directory: settingsDirectory)
          : webworkForgeDeviceSettings(
              directory: settingsDirectory,
              secrets: secrets,
            ),
      settingsLocation: settingsDirectory,
      dataDirectory: settingsDirectory,
      // D13: the transports the standalone desktop root runs, the AI server
      // installed under this application's own directory.
      aiTransports:
          aiTransports ??
          (diagnostics) => webworkDesktopAiTransports(
            dataDirectory: settingsDirectory,
            diagnostics: diagnostics,
          ),
    );
    registry.register(webwork);
    webwork.activate(shell);

    ForgeView view(String title) =>
        webwork.views.firstWhere((v) => v.title.value == title);
    final application = ForgeApplication(
      id: 'webwork-in-forge',
      title: 'Webwork in Forge',
      workspaceFolder: workspace.uri.pathSegments
          .lastWhere((s) => s.isNotEmpty, orElse: () => workspace.path),
      layout: PanelLayout(
        leftPanel: PanelConfig(
          initialSize: 260,
          tabs: [
            PanelTabConfig(
              title: 'Explorer',
              icon: Icons.account_tree_outlined,
              sections: [view('Webwork Explorer')],
            ),
            PanelTabConfig(
              title: 'Search',
              icon: Icons.search,
              sections: [view('Webwork Search')],
            ),
          ],
        ),
        rightPanel: PanelConfig(
          initialSize: 240,
          tabs: [
            PanelTabConfig(
              title: 'Outline',
              icon: Icons.list_alt,
              sections: [view('Webwork Outline')],
            ),
            PanelTabConfig(
              title: 'Boards',
              icon: Icons.view_kanban_outlined,
              sections: [view('Webwork Boards')],
            ),
          ],
        ),
        bottomPanel: PanelConfig(
          initialSize: 180,
          tabs: [
            PanelTabConfig(
              title: 'Collaboration',
              icon: Icons.forum_outlined,
              sections: [view('Webwork Collaboration')],
            ),
          ],
        ),
        middlePanels: const [MiddlePanelConfig()],
      ),
    );
    shell.applications.add(application);
    return WebworkForgeExampleHost._(
      workspace: workspace,
      shell: shell,
      webwork: webwork,
      application: application,
    );
  }

  final Directory workspace;
  final DefaultShellApi shell;
  final WebworkForgeModule webwork;
  final ForgeApplication application;

  /// Asks Forge to open [path] — the route a file takes from Forge's own
  /// open paths, so a Webwork container reaches the module's `openUri` and
  /// anything else Forge's editors.
  void open(String path) {
    final uri = FileSystemEntity.isDirectorySync(path)
        ? Uri.directory(path)
        : Uri.file(path);
    shell.layout.openFile(uri);
  }

  /// Releases Webwork's documents and state (D12 §4.3). The shell itself is
  /// disposed by the `ForgeShellScaffold` that renders it, when that is
  /// unmounted.
  void dispose() => webwork.deactivate();
}

/// The application: Forge's welcome page until a folder is chosen (or
/// [workspace] is given), then the shell.
class WebworkForgeExampleApp extends StatefulWidget {
  const WebworkForgeExampleApp({
    super.key,
    required this.settingsDirectory,
    this.workspace,
    this.open = const [],
    this.secrets,
    this.aiTransports,
    this.preferences,
  });

  /// This application's app-support directory, where its Webwork settings
  /// container lives (D12 §5).
  final String settingsDirectory;

  /// The folder to open straight away, skipping the welcome page.
  final Directory? workspace;

  /// Documents to open once the shell is up — the command line's arguments.
  final List<String> open;

  /// The settings container's secret store; the platform keychain when null.
  final TomSecretStore? secrets;

  /// The D13 transports; null for the ones the standalone desktop root runs.
  /// A test passes none, since probing them is a port scan.
  final WebworkAiTransportsFor Function(TomDiagnostics diagnostics)?
  aiTransports;

  /// Forge's preferences; the process-wide instance when null.
  final ForgePreferencesService? preferences;

  @override
  State<WebworkForgeExampleApp> createState() => WebworkForgeExampleAppState();
}

/// The running application; [host] is its shell once a workspace is open.
class WebworkForgeExampleAppState extends State<WebworkForgeExampleApp> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  WebworkForgeExampleHost? _host;

  /// The running host, once a workspace has been chosen.
  WebworkForgeExampleHost? get host => _host;

  @override
  void initState() {
    super.initState();
    final workspace = widget.workspace;
    if (workspace != null) _start(workspace);
  }

  void _start(Directory workspace) {
    _retire(_host);
    final host = WebworkForgeExampleHost.create(
      workspace: workspace,
      settingsDirectory: widget.settingsDirectory,
      navigatorKey: _navigatorKey,
      secrets: widget.secrets,
      aiTransports: widget.aiTransports,
    );
    _host = host;
    for (final path in widget.open) {
      host.open(path);
    }
  }

  /// Disposes [host] once the frame that unmounts its scaffold is over, so no
  /// editor still on screen in that frame renders a released document.
  static void _retire(WebworkForgeExampleHost? host) {
    if (host == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => host.dispose());
  }

  @override
  void dispose() {
    _retire(_host);
    _host = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final host = _host;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Webwork in Forge',
      navigatorKey: _navigatorKey,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: host == null
          ? WorkspaceWelcomePage(
              preferencesService: widget.preferences,
              onFolderSelected: (folder) => setState(() => _start(folder)),
            )
          : ForgeShellScaffold(
              key: ObjectKey(host),
              shell: host.shell,
              layoutController: host.shell.layout as DefaultLayoutController,
              systemState: host.shell.systemState as DefaultSystemState,
              statusBarController: host.shell.statusBar,
              notificationManager:
                  host.shell.notifications as DefaultNotificationManager,
              preferencesService: widget.preferences,
              onOpenFolder: (folder) => setState(() => _start(folder)),
            ),
    );
  }
}
