/// woneprpc91 — a release build that lost its AI payload must not be shippable.
///
/// `tool/package_app.dart` produces a correct app and nothing forces anyone to
/// use it: a plain `flutter build macos` succeeds and yields a runnable app
/// whose standalone AI transport can never resolve a script. That failure is
/// **invisible** at run time — a missing payload closes the §8 gate, which is
/// exactly what a machine with no Node looks like — so build time is the only
/// moment it is detectable, and only if something asks.
///
/// `tom_webwork_ai`'s packaging suite covers the *check*
/// (`verifyWebworkAiPayloadFor`, WONEPRPC91-1..8). This covers the **gate**: that
/// the command exits non-zero, which is the whole difference between a check
/// and a thing that stops a build. The two were nearly not the same — a flag
/// in first position parsed as a platform name, so `--verify` exited 2 with
/// "Unknown platform" and a release pipeline reading the exit code would have
/// been told the build was unshippable for the wrong reason, on every run,
/// including the good ones.
///
/// **Deadline.** This file spawns a child — it runs the packaging tool — so it states its own
/// harness bound (seam TEST-DEADLINE).
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_testkit/dart_cli.dart';

void main() {
  final sep = Platform.pathSeparator;

  /// The `dart` this machine runs. Under `flutter test` the resolved
  /// executable is `flutter_tester`, so it cannot be reused.
  late final String dartExecutable =
      requireWebworkDartCli('run the release gate as a command');

  /// `tool/package_app.dart`, absolute — the child runs from a fake build
  /// tree, so a relative path would resolve against that instead.
  late final String tool = '${Directory.current.path}${sep}tool'
      '${sep}package_app.dart';

  /// The executable directory `flutter build` leaves on this host, created
  /// empty — the exact shape of a build that skipped the packaging step.
  String plainBuild() {
    final root = Directory.systemTemp.createTempSync('webwork_release_gate');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final exeDir = _executableDirIn(root.path, sep);
    Directory(exeDir).createSync(recursive: true);
    File('$exeDir${sep}webwork').writeAsStringSync('binary');
    return root.path;
  }

  ProcessResult run(String buildRoot, List<String> args) => Process.runSync(
        dartExecutable,
        ['run', tool, ...args],
        workingDirectory: buildRoot,
        runInShell: false,
      );

  ProcessResult verify(String buildRoot) => run(buildRoot, ['--verify']);

  test(
      'WONEPRPC91-9: --verify exits non-zero on a plain flutter build, naming '
      'the step that was skipped [0922]', () {
    final result = verify(plainBuild());

    expect(result.exitCode, isNot(0));
    // Not 2: that is the usage/argument code, and a gate that reports a
    // malformed command line when the build is malformed sends its reader to
    // the wrong file.
    expect(result.exitCode, 1,
        reason: 'stdout: ${result.stdout}\nstderr: ${result.stderr}');
    expect(result.stderr, contains('not shippable'));
    expect(result.stderr, contains('package_app.dart'));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
      'WONEPRPC91-10: the packaging step fills the same tree and proves its '
      'own output [0922]', () {
    // The other direction, run as the release step rather than assembled by
    // the test: `--no-flutter-build` is everything `package_app.dart` does
    // except the flutter build, so this exercises the bundling AND the
    // verification that follows it. Nothing here reaches for the bundler
    // directly — a test that builds the payload itself and then asks the tool
    // about it has not run the tool's own path.
    expect(_sourceNodeDir(), isNotNull,
        reason: 'the tracked server source is the input; it needs no npm');

    final buildRoot = plainBuild();
    expect(verify(buildRoot).exitCode, 1,
        reason: 'the same tree must be refused before it is filled, or this '
            'test proves nothing about the filling');

    final packaged = run(buildRoot, ['--no-flutter-build']);
    expect(packaged.exitCode, 0,
        reason: 'stdout: ${packaged.stdout}\nstderr: ${packaged.stderr}');
    // The packaging step checks what it produced. Without this the step would
    // report a successful copy into a tree that is not runnable, which is the
    // failure that has no other observer.
    expect(packaged.stdout, contains('AI server source verified'));

    // woneqr26: the build carries the source and NO node_modules — the Agent
    // SDK is installed by the user, never shipped — even though the
    // developer checkout it was staged from usually has one.
    final ai = '${_executableDirIn(buildRoot, sep)}${sep}ai';
    final shipped = Directory(ai)
        .listSync(recursive: true)
        .map((e) => e.path.substring(ai.length + 1))
        .toList()
      ..sort();
    expect(shipped, ['package-lock.json', 'package.json', 'webwork_ai_server.js']);

    expect(verify(buildRoot).exitCode, 0);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test(
      'WONEQR26-A1: --verify refuses a build that carries node_modules '
      '[1002]', () {
    final buildRoot = plainBuild();
    expect(run(buildRoot, ['--no-flutter-build']).exitCode, 0);
    final ai = '${_executableDirIn(buildRoot, sep)}${sep}ai';
    Directory('$ai${sep}node_modules$sep@anthropic-ai${sep}claude-agent-sdk')
        .createSync(recursive: true);

    final result = verify(buildRoot);
    expect(result.exitCode, 1,
        reason: 'stdout: ${result.stdout}\nstderr: ${result.stderr}');
    expect(result.stderr, contains('node_modules'));
  }, timeout: const Timeout(Duration(minutes: 3)));
}

/// The `dart` binary, from PATH.
///
/// A hard failure rather than a skip when it is absent: every machine that can
/// run this suite has a Dart SDK, so a skip here would only ever hide a broken
/// environment.
/// The same three layouts `tool/package_app.dart` searches, rooted at [root].
String _executableDirIn(String root, String sep) => switch (
        Platform.operatingSystem) {
      'macos' => '$root${sep}build${sep}macos${sep}Build${sep}Products'
          '${sep}Release${sep}Webwork.app${sep}Contents${sep}MacOS',
      'linux' => '$root${sep}build${sep}linux${sep}x64${sep}release'
          '${sep}bundle',
      'windows' => '$root${sep}build${sep}windows${sep}x64${sep}runner'
          '${sep}Release',
      _ => throw UnsupportedError(Platform.operatingSystem),
    };

/// The repository's own `tom_webwork_ai/node`, or null when it is not found.
Directory? _sourceNodeDir() {
  final sep = Platform.pathSeparator;
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    final nested = Directory('${dir.path}${sep}tom_webwork_ai${sep}node');
    if (File('${nested.path}${sep}webwork_ai_server.js').existsSync()) {
      return nested;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return null;
}
