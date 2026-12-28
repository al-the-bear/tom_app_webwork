/// The composition of Webforge (D37 §1.2): Tom Forge with all of its
/// functionality, from Forge's suite library, with Webwork added as an
/// extension.
///
/// What Webforge decides, and nothing else:
///
/// - **Forge, whole.** [ForgeSuiteLauncher] composes Forge's modules and the
///   tom_forge application exactly as Tom Forge's own app does; the Dart
///   editor reads the summaries `tom_forge_suite` carries.
/// - **Webwork, as an extension.** One [WebworkForgeModule], which adds the
///   Webwork full-screen application to Forge's application switcher, and
///   whose editors and views Forge's applications open too.
/// - **The process-level choices** a composition root makes: where this
///   application's device data lives, the D13 transports, the D33 script
///   editor, the D34 formula backend, the D35 audit stream and the drop
///   target for files dragged in from the operating system (D2 §2.5).
///
/// The quest applications are Forge's own (`ForgeSuite.questsModule`): Webforge
/// has them as every app built on Forge does, and adds nothing for them.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_forge_kit/tom_forge_kit.dart' show forgeInScope;
import 'package:tom_forge_suite/forge_suite.dart';
import 'package:tom_specs_editor/tom_specs_editor.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart'
    show WebworkLocalSystemNotifier, WebworkNotifierIdentity;
import 'package:tom_webwork_file_drop/tom_webwork_file_drop.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_script_editor/tom_webwork_script_editor.dart';

/// The application's name: the window title and the shell's.
const webforgeAppName = 'Webforge';

/// What Webforge adds to Tom Forge: the Webwork module, and the TomSpecs
/// editor for spec documents ([webforgeTomSpecsEditor]).
///
/// [dataDirectory] is this application's device-local directory: Webwork's
/// D3 §1.1 settings container, the D3 §4 commit journal, the D11 queues, the
/// D3 §3 cache and the AI server install all live under it — never in
/// Forge's configuration. [device] is the root's object for the device file,
/// read before the first frame. [secrets] holds the container's key; the
/// platform keychain when null. [aiTransports] null runs the standalone
/// desktop root's transports; a test passes none, since probing them is a
/// port scan.
List<ForgeSuiteExtension> webforgeExtensions({
  required String dataDirectory,
  TomDeviceSettings? device,
  TomSecretStore? secrets,
  WebworkAiTransportsFor Function(TomDiagnostics diagnostics)? aiTransports,
  WebworkScriptEditorOpening? scriptEditor,
  AgentAuditLog? auditLog,
  WebworkFormulaBackendChoice? formulaBackend,
}) => [
  ForgeSuiteExtension(
    // Constructed in its package's scope, where buildkit.yaml mounts its
    // texts and authorization file: its actions, views, editors and settings
    // read their words and grades there.
    modules: (suite) => [
      forgeInScope(
        'tom_webwork_forge',
        () => WebworkForgeModule(
          navigatorKey: suite.navigatorKey,
          openSettings: secrets == null
              ? webworkForgeDeviceSettings(
                  directory: dataDirectory,
                  device: device,
                )
              : webworkForgeDeviceSettings(
                  directory: dataDirectory,
                  secrets: secrets,
                  device: device,
                ),
          settingsLocation: dataDirectory,
          dataDirectory: dataDirectory,
          aiTransports:
              aiTransports ??
              (diagnostics) => webworkDesktopAiTransports(
                dataDirectory: dataDirectory,
                diagnostics: diagnostics,
              ),
          scriptEditor: scriptEditor,
          auditLog: auditLog,
          formulaBackend: formulaBackend,
          fileDrop: webworkFileDrop,
          // D4 §2.10: reminders and appointments ring as the operating
          // system's notifications, under Webforge's own name.
          systemNotifier: WebworkLocalSystemNotifier(
            identity: WebworkNotifierIdentity.webforge,
          ),
        ),
      ),
    ],
    fileEditorAlternatives: (_) => [webforgeTomSpecsEditor()],
    // 07_woneb22: the Webwork session's office password host, so Forge's
    // office editor opens a KDBX document's protected file with its
    // remembered password and offers to remember one.
    officePasswords: (suite) => [
      for (final module
          in suite.extensionModules.whereType<WebworkForgeModule>())
        module.officePasswords,
    ],
  ),
];

/// The id of the TomSpecs editor among a file's Open With choices.
const webforgeTomSpecsEditorId = 'tomspecs';

/// The TomSpecs document editor, offered for a `*.docspecs.yaml` or
/// `*.tomspecs.yaml` beside the YAML editor (Open With): the spec model is
/// read once, from the editor package's asset, when it is first opened.
ForgeFileEditorAlternative webforgeTomSpecsEditor({
  Future<SpecModel> Function()? model,
}) {
  Future<SpecModel>? loaded;
  return ForgeFileEditorAlternative(
    id: webforgeTomSpecsEditorId,
    label: 'TomSpecs Editor',
    description: 'Edit the specification as a document',
    icon: Icons.article_outlined,
    matches: isTomSpecsFile,
    build: (uri, shell) => SpecFileEditor(
      uri: uri,
      fileSystem: shell.fileSystem,
      model: loaded ??= (model ?? () => loadSpecModelFromAsset())(),
    ),
  );
}

/// The Webwork module of a composed [suite].
@visibleForTesting
WebworkForgeModule webforgeWebworkModule(ForgeSuite suite) =>
    suite.extensionModules.whereType<WebworkForgeModule>().single;

/// What the command line asks for: a workspace folder to open at once, and
/// documents to open in it.
@immutable
class WebforgeLaunch {
  const WebforgeLaunch({this.workspace, this.documents = const []});

  /// The folder Forge opens; null shows the welcome page.
  final Directory? workspace;

  /// Webwork documents (or folder bundles) and other files to open once the
  /// workspace is up, through Forge's own open path.
  final List<String> documents;

  /// Reads [arguments]: `--workspace=<folder>` (or `--workspace <folder>`)
  /// names the folder; every other argument is a file to open. With files and
  /// no folder, the folder is the first file's. Every path comes back absolute
  /// on this host, with its separators (see [_hostPath]).
  factory WebforgeLaunch.parse(List<String> arguments) {
    String? workspace;
    final documents = <String>[];
    for (var i = 0; i < arguments.length; i++) {
      final argument = arguments[i];
      if (argument.startsWith('--workspace=')) {
        workspace = argument.substring('--workspace='.length);
      } else if (argument == '--workspace' && i + 1 < arguments.length) {
        workspace = arguments[++i];
      } else if (!argument.startsWith('-')) {
        documents.add(argument);
      }
    }
    if (workspace == null && documents.isNotEmpty) {
      workspace = File(_hostPath(documents.first)).parent.path;
    }
    return WebforgeLaunch(
      workspace: workspace == null ? null : Directory(_hostPath(workspace)),
      documents: [for (final d in documents) _hostPath(d)],
    );
  }

  /// [path] made absolute on this host. On Windows a command line may name a
  /// file with `/` or root-relative (`/notes/a.webwork.zip`, on the current
  /// directory's drive): dart:io's `absolute` would prefix the current
  /// directory to it as it stands (`T:\app\/notes/a.webwork.zip`), so the
  /// separators become `\` and a root-relative path takes the current drive.
  static String _hostPath(String path) {
    if (!Platform.isWindows) return File(path).absolute.path;
    final windows = path.replaceAll('/', r'\');
    if (windows.startsWith(r'\') && !windows.startsWith(r'\\')) {
      final drive = RegExp(r'^[A-Za-z]:')
          .firstMatch(Directory.current.path)
          ?.group(0);
      if (drive != null) return '$drive$windows';
    }
    return File(windows).absolute.path;
  }
}

/// Opens [path] in [suite] through Forge's own open path, so a Webwork
/// container reaches the module and any other file Forge's editors.
void webforgeOpen(ForgeSuite suite, String path) {
  final uri = FileSystemEntity.isDirectorySync(path)
      ? Uri.directory(path)
      : Uri.file(path);
  suite.shell.layout.openFile(uri);
}

/// The application: Forge's welcome page until a folder is chosen (or the
/// launch names one), then Forge over that folder with Webwork in it.
class WebforgeApp extends StatelessWidget {
  const WebforgeApp({
    super.key,
    required this.extensions,
    this.launch = const WebforgeLaunch(),
    this.onComposed,
  });

  final List<ForgeSuiteExtension> extensions;
  final WebforgeLaunch launch;

  /// Called with each composed suite, after the launch's documents were asked
  /// to open — a test's hold on the running shell.
  final void Function(ForgeSuite suite)? onComposed;

  @override
  Widget build(BuildContext context) => ForgeSuiteLauncher(
    appName: webforgeAppName,
    extensions: extensions,
    workspace: launch.workspace,
    dartSummaryAssets: forgeSuiteDartSummaries,
    onComposed: (suite) {
      for (final document in launch.documents) {
        webforgeOpen(suite, document);
      }
      onComposed?.call(suite);
    },
  );
}
