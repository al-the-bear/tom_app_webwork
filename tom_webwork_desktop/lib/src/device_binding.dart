/// What a desktop host keeps in **device** settings, bound to a shell state:
/// the theme override (D4 §5), the AI trail panel, trail files and sessions
/// (D13 §12.5–§12.8), the Workspace browser's roots (D36 §13) and the pane
/// layout (D4 §2.2) — one binding both desktop roots use, the standalone app
/// and the Forge module, so the two cannot keep different things or keep
/// them differently.
library;

import 'dart:async';
import 'dart:io';

import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_llm/tom_llm.dart';
import 'package:tom_ai_trail_ui/tom_ai_trail_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'trail_directory.dart';

/// Binds [app] to a device settings file.
///
/// [trailWriter] writes each AI session's trail (D13 §12.6) — null for a host
/// with no AI transport — and [resolveTrailDirectory] turns the device's
/// `aiTrailDirectory` into the directory it writes to, by the host's own
/// rules (the standalone app also honours `--trail-dir` and the folder it was
/// opened from). [workspace] is the D36 browser's device settings, null for a
/// host without one.
class WebworkDesktopDeviceBinding {
  WebworkDesktopDeviceBinding({
    required this.app,
    required this.resolveTrailDirectory,
    this.trailWriter,
    this.workspace,
  });

  final WebworkAppState app;
  final LlmTrailFileWriter? trailWriter;
  final WebworkAiTrailDirectory Function(String? setting) resolveTrailDirectory;
  final WebworkDeviceWorkspace? workspace;

  WebworkAiTrailDirectory? _trailDirectory;

  /// Binds everything to [device]; with none, the browser starts on its
  /// defaults and the layout is laid out from the shell's.
  ///
  /// The layout is restored last, after the `keys` group is hydrated: the
  /// restore opens each remembered document through the lifecycle without
  /// prompting, so a KDBX document comes back exactly when a key this device
  /// remembers opens it.
  Future<void> bind(TomDeviceSettings? device) async {
    _bindTheme(device);
    _bindAiTrail(device);
    await _bindWorkspace(device);
    await _restoreLayout(device);
  }

  /// D4 §5 "Appearance": this device's theme, the one device key that
  /// shadows a user setting (`preferences.themeMode`).
  void _bindTheme(TomDeviceSettings? device) {
    if (device == null) return;
    app.device
      ..adoptThemeOverride(device.appearanceThemeMode)
      ..persistThemeOverride = (mode) async {
        device.appearanceThemeMode = mode;
        return _save(device, 'Set the Webwork theme for this device');
      };
  }

  /// D13 §12.5: the trail panel's open state and height and whether a run
  /// opens it.
  void _bindAiTrail(TomDeviceSettings? device) {
    _bindTrailFiles(device);
    _bindAiSessions(device);
    if (device == null) return;
    app.aiTrail
      ..adopt(
        open: device.aiTrailPanelOpen,
        height: device.aiTrailPanelHeight,
        autoOpen: device.aiTrailAutoOpen,
      )
      ..persistPanel = (open, height) {
        device.setAiTrailPanel(open: open, height: height);
        return _save(device, 'Record the Webwork AI trail panel');
      }
      ..persistAutoOpen = (autoOpen) {
        // The default states nothing, so "on" removes the key.
        device.aiTrailAutoOpen = autoOpen ? null : false;
        return _save(device, 'Set whether an AI run opens the Webwork trail');
      };
  }

  /// D13 §12.8: the sessions the user created are **device** settings,
  /// because a quest session names a folder on this machine. A quest
  /// session's trail and history go into its quest folder, and the quest
  /// folders offered are those under the registered Workspace roots.
  void _bindAiSessions(TomDeviceSettings? device) {
    final trail = app.aiTrail;
    final writer = trailWriter;
    if (!trail.isAvailable || writer == null) return;
    final registry = trail.registry;
    final media = <String, LlmTrailMedium>{};
    writer.questTargetFor = (session) {
      final folder = registry.byId(session)?.questFolder;
      if (folder == null) return null;
      return LlmQuestTarget(
        folder: folder,
        medium: media.putIfAbsent(
          folder,
          () => WebworkBundleTrailMedium(
            TomDirectoryBundleMedium(Directory(folder)),
          ),
        ),
      );
    };
    final browser = workspace;
    trail.questFolders = browser?.questFolders ?? () async => const <String>[];
    if (device == null) return;
    registry
      ..adopt(device.aiSessions)
      ..persist = (sessions) async {
        device.aiSessions = sessions;
        return _save(device, 'Record the Webwork AI sessions');
      };
  }

  /// D13 §12.6 / §12.7: the header's trail file per session, the memory-only
  /// switch, and the Settings row that moves the directory.
  void _bindTrailFiles(TomDeviceSettings? device) {
    final trail = app.aiTrail;
    final writer = trailWriter;
    if (!trail.isAvailable || writer == null) return;
    trail
      ..trailFileFor = (session) {
        final memoryOnly = writer.isMemoryOnly(session);
        return TomAiTrailFileStatus(
          path: writer.fileFor(session),
          memoryOnly: memoryOnly,
          reason: memoryOnly
              ? "this session's latest run drew on an encrypted document."
              : trail.registry.byId(session)?.questFolder != null
              ? "the session's quest folder"
              : writer.reason,
          keepOnDisk: memoryOnly ? () => writer.keepOnDisk(session) : null,
        );
      }
      ..applyDirectory = (path) async {
        var saved = false;
        if (device != null) {
          device.aiTrailDirectory = path;
          saved = await _save(device, 'Set the Webwork AI trail directory');
        }
        await _useTrailDirectory(resolveTrailDirectory(path), path);
        return saved;
      };
    final setting = device?.aiTrailDirectory;
    unawaited(_useTrailDirectory(resolveTrailDirectory(setting), setting));
  }

  /// Points the trail writer at [directory] and tells the panel and
  /// Settings.
  Future<void> _useTrailDirectory(
    WebworkAiTrailDirectory directory,
    String? setting,
  ) async {
    final writer = trailWriter;
    if (writer == null) return;
    final current = _trailDirectory;
    if (current == null ||
        directory.path != current.path ||
        directory.rule != current.rule) {
      _trailDirectory = directory;
      await writer.retarget(
        medium: WebworkBundleTrailMedium(
          TomDirectoryBundleMedium(Directory(directory.path)),
        ),
        directory: directory.path,
        reason: directory.rule.reason,
      );
    }
    app.aiTrail.showDirectory(
      TomAiTrailDirectoryInfo(
        path: directory.path,
        reason: directory.rule.reason,
        setting: setting,
      ),
    );
  }

  /// D36 §13: the Workspace browser's roots, filters, presets and todo-file
  /// boards, through the binding the browser supplies.
  Future<void> _bindWorkspace(TomDeviceSettings? device) async {
    final browser = workspace;
    if (browser == null) return;
    await browser.bind(
      device,
      (message) async => device != null && await _save(device, message),
    );
  }

  /// D4 §2.1/§2.2/§3.2: the side panel's width, the pane and tab arrangement
  /// and the phone overlay cluster's corner and arrangement.
  Future<void> _restoreLayout(TomDeviceSettings? device) async {
    if (device == null) {
      await restoreWebworkWorkspace(app, null);
      return;
    }
    app.layoutPersistence.write = (layout) async {
      device
        ..sidePanelWidth = layout.sidePanelWidth
        ..overlayClusterCorner = layout.overlayCorner?.name
        ..overlayClusterArrangement = layout.overlayArrangement?.name
        ..workspaceLayout = layout.encode();
      // A convenience: a device file that cannot be written leaves the next
      // start on the arrangement it had before.
      return _save(device, 'Record the Webwork workspace layout');
    };
    // D4 §5's "Reset pane layout": the layout keys go, so the next start lays
    // the shell out from its defaults as this one now is.
    app.layoutPersistence.clear = () async {
      device.clearLayout();
      return _save(device, 'Reset the Webwork workspace layout');
    };
    await restoreWebworkWorkspace(
      app,
      WebworkWorkspaceLayout.decode(
        device.workspaceLayout,
        sidePanelWidth: device.sidePanelWidth,
        overlayCorner: WebworkOverlayCorner.named(device.overlayClusterCorner),
        overlayArrangement: WebworkOverlayArrangement.named(
          device.overlayClusterArrangement,
        ),
      ),
    );
  }

  static Future<bool> _save(TomDeviceSettings device, String message) async {
    try {
      await device.save(message: message);
      return true;
    } on TomStorageException {
      return false;
    }
  }
}

/// The D36 Workspace browser as the device binding sees it: the quest folders
/// under its registered roots (what an AI quest session can be bound to, D13
/// §12.8) and the browser's own binding to the device settings file. A host
/// with a Workspace browser builds it from the browser's members —
/// `WebworkDeviceWorkspace(questFolders: browser.questFolders, bind:
/// browser.bindDeviceSettings)` — so this package never names
/// `tom_webwork_workspace`, and the browser root, which takes this package for
/// its portable settings, reaches neither the Workspace browser nor what it
/// links (the Markdown editor, the Mermaid view, the webview).
class WebworkDeviceWorkspace {
  const WebworkDeviceWorkspace({
    required this.questFolders,
    required this.bind,
  });

  /// The quest folders under the registered roots.
  final Future<List<String>> Function() questFolders;

  /// Binds the browser to the device settings file (null: its defaults);
  /// `save` writes the file with the commit message it is given.
  final Future<void> Function(
    TomDeviceSettings? device,
    Future<bool> Function(String message) save,
  )
  bind;
}
