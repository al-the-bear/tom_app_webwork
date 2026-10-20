import 'dart:io';

import 'package:tom_basics/diagnostics_io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// The desktop root's D3 §7.1 log, as the shell sees it.
///
/// A thin adapter rather than a second source of truth: the path and the
/// failure are read off the sink live, because both change after construction —
/// the path when device settings state another location (§7.1), the failure
/// when a write is refused.
class WebworkDesktopDiagnosticsLog implements WebworkDiagnosticsLog {
  WebworkDesktopDiagnosticsLog(this._sink);

  final TomFileDiagnostics _sink;

  /// This device's settings file, once the root has read it. Until then a
  /// level can be applied and not recorded, which is what [setLevel] answers.
  WebworkDeviceSettings? device;

  @override
  TomDiagnosticLevel get level => _sink.minimumLevel;

  /// Records `info` as nothing, so an unconfigured machine and one set back
  /// to the default have the same file.
  @override
  Future<bool> setLevel(TomDiagnosticLevel level) async {
    _sink.minimumLevel = level;
    final settings = device;
    if (settings == null) return false;
    settings.diagnosticsLogLevel =
        level == TomDiagnosticLevel.info ? null : level;
    try {
      await settings.save(message: 'Set the Webwork diagnostics log level');
      return true;
    } on TomStorageException {
      return false;
    }
  }

  @override
  String get path => _sink.path;

  @override
  String? get failure {
    final failure = _sink.failure;
    if (failure == null) return null;
    // The exception's own message, which names the path and the errno. Not the
    // exception object, whose `toString()` prefixes a Dart type name a reader
    // has no use for.
    return failure is FileSystemException
        ? '${failure.message}'
            '${failure.osError == null ? '' : ' (${failure.osError!.message})'}'
        : '$failure';
  }

  /// Shows the log in the platform's file manager.
  ///
  /// Selects the file where the platform can (`open -R`, `explorer /select,`)
  /// and falls back to opening the containing directory, which is what a Linux
  /// file manager understands. Failures are swallowed: this is a convenience
  /// over a path the user can already see and copy, and an error dialog about
  /// a file browser would be louder than the thing it is about.
  @override
  Future<void> reveal() async {
    final file = File(_sink.path);
    final directory = file.parent.path;
    final (command, arguments) = switch (Platform.operatingSystem) {
      'macos' => ('open', <String>['-R', file.path]),
      'windows' => ('explorer', <String>['/select,${file.path}']),
      _ => ('xdg-open', <String>[directory]),
    };
    try {
      // The directory may not exist yet: nothing has been logged on a session
      // that has done nothing worth logging, and revealing a missing folder
      // fails on every platform for a reason that is not interesting.
      await Directory(directory).create(recursive: true);
      await Process.run(command, arguments);
    } on ProcessException {
      // No file manager, or none this command can reach.
    } on FileSystemException {
      // The directory could not be made; there is nothing to show.
    }
  }
}
