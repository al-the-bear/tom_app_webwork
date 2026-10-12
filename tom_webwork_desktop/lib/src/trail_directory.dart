/// D13 §12.6: which directory the AI sessions' trail files are written to.
///
/// The first of these that applies, and the view's header says which:
///
/// 1. the device key `aiTrailDirectory`, when set (*"set in settings"*);
/// 2. the `--trail-dir <path>` the app was started with (*"from the command
///    line"*);
/// 3. the process working directory, when it is not `/` and is writable
///    (*"the directory the app was opened from"*) — the working directory is
///    the folder a shell started the app from, while an app started from
///    Finder or the Dock runs in `/`;
/// 4. `<app data>/trails/` (*"the app's data directory"*).
///
/// A directory that rules 1 or 2 name is taken as named: it is created on the
/// first write, and a write it refuses is reported as `ai.trail.write_failed`.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

/// The §12.6 rule that chose a trail directory.
enum WebworkAiTrailDirectoryRule {
  settings('set in settings'),
  commandLine('from the command line'),
  workingDirectory('the directory the app was opened from'),
  appData("the app's data directory");

  /// The words the trail view's header shows.
  final String reason;

  const WebworkAiTrailDirectoryRule(this.reason);
}

/// A trail directory and the rule that chose it.
class WebworkAiTrailDirectory {
  final String path;
  final WebworkAiTrailDirectoryRule rule;

  const WebworkAiTrailDirectory(this.path, this.rule);

  @override
  String toString() => '$path (${rule.reason})';
}

/// The §12.6 trail directory.
///
/// [setting] is the device key, [commandLine] the `--trail-dir` value,
/// [workingDirectory] the process's — null where the caller is not a launched
/// app and has none worth writing into, such as a test — and [dataDirectory]
/// the app's.
/// [isWritable] decides rule 3; the default tries a file there.
WebworkAiTrailDirectory webworkResolveAiTrailDirectory({
  String? setting,
  String? commandLine,
  required String? workingDirectory,
  required String dataDirectory,
  bool Function(String directory) isWritable = webworkDirectoryIsWritable,
}) {
  if (setting != null && setting.isNotEmpty) {
    return WebworkAiTrailDirectory(setting, WebworkAiTrailDirectoryRule.settings);
  }
  if (commandLine != null && commandLine.isNotEmpty) {
    return WebworkAiTrailDirectory(
        commandLine, WebworkAiTrailDirectoryRule.commandLine);
  }
  if (workingDirectory != null && workingDirectory.isNotEmpty) {
    final cwd = p.normalize(workingDirectory);
    if (cwd != p.rootPrefix(cwd) && isWritable(cwd)) {
      return WebworkAiTrailDirectory(
          cwd, WebworkAiTrailDirectoryRule.workingDirectory);
    }
  }
  return WebworkAiTrailDirectory(
    p.join(dataDirectory, 'trails'),
    WebworkAiTrailDirectoryRule.appData,
  );
}

/// Whether a file can be created in [directory]: one is created and removed.
bool webworkDirectoryIsWritable(String directory) {
  final probe = File(p.join(directory,
      '.webwork-write-probe-$pid-${DateTime.now().microsecondsSinceEpoch}'));
  try {
    probe.writeAsStringSync('');
    probe.deleteSync();
    return true;
  } on FileSystemException {
    return false;
  }
}
