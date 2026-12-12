/// wonetesta19 — D13 §12.6: the trail directory is the first rule that
/// applies — the device setting, `--trail-dir`, a writable working directory
/// that is not the root, then the app's data directory.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';

void main() {
  WebworkAiTrailDirectory resolve({
    String? setting,
    String? commandLine,
    String? cwd = '/home/u/project',
    bool writable = true,
  }) =>
      webworkResolveAiTrailDirectory(
        setting: setting,
        commandLine: commandLine,
        workingDirectory: cwd,
        dataDirectory: '/data',
        isWritable: (_) => writable,
      );

  test('WONETESTA19-R1: each rule in its order, with its words [1012]', () {
    expect(resolve(setting: '/s', commandLine: '/c').toString(),
        '/s (set in settings)');
    expect(resolve(commandLine: '/c').toString(), '/c (from the command line)');
    // The working directory is normalised, to `\home\u\project` on Windows.
    expect(resolve().toString(),
        '${p.normalize('/home/u/project')} (the directory the app was opened '
        'from)');
    expect(resolve(cwd: '/').toString(),
        "${p.join('/data', 'trails')} (the app's data directory)");
    expect(resolve(writable: false).rule, WebworkAiTrailDirectoryRule.appData);
    expect(resolve(setting: '').rule,
        WebworkAiTrailDirectoryRule.workingDirectory);
    expect(resolve(cwd: null).rule, WebworkAiTrailDirectoryRule.appData);
  });

  test('WONETESTA19-R2: the writability probe creates and removes a file '
      '[1012]', () {
    final dir = Directory(
        p.join(Directory.current.path, 'testlog', 'wonetesta19_trail_probe'));
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    addTearDown(() => dir.deleteSync(recursive: true));
    expect(webworkDirectoryIsWritable(dir.path), isTrue);
    expect(dir.listSync(), isEmpty);
    expect(webworkDirectoryIsWritable(p.join(dir.path, 'missing')), isFalse);
  });
}
