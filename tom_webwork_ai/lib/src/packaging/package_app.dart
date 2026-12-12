/// Release build: `flutter build`, then the standalone AI server's source.
///
/// **What it adds to the build, and what it never adds.** The build carries the
/// AI server's three source files — `agent_sdk_server.js`, `package.json` and
/// `package-lock.json`, all ours, BSD-3-Clause, from `tom_core_agentic` — in
/// `<app-executable-dir>/ai/`. It carries **no `node_modules`** and nothing of
/// Anthropic's Claude Agent SDK: the SDK is proprietary, and the user installs
/// it under Anthropic's terms by pressing Install in the D13 §8 notice, which
/// runs `npm ci` from this lockfile into the app's data folder
/// (`spec_ai_integration` §2.3).
///
/// **Why this exists rather than a line in a README.** The `ai/` folder has to
/// land beside the executable, and where that *is* differs per platform (a
/// macOS app bundle nests it three levels down; Linux and Windows put an
/// architecture in the path). A build without it runs, and its Install button
/// has nothing to install from — invisible until a user presses it.
///
/// **The step proves its own output, and `--verify` alone is a release gate.**
/// The check runs after every staging, and `--verify` runs it against an
/// existing build without touching it. It fails in both directions: a build
/// missing the source, and a build carrying `node_modules` or any part of the
/// SDK — a redistribution no user would ever report.
library;

import 'dart:io';

import 'package:tom_core_agentic/agent_sdk.dart';

/// The desktop platforms a Webwork application is scaffolded for.
const webworkDesktopPlatforms = {'macos', 'linux', 'windows'};

/// Runs the packaging for the application in [appDirectory] (default: the
/// working directory) with the command line [args], writing to [out] and
/// [err], and answers the exit code: 0 shippable, 1 not shippable or the build
/// failed, 2 a usage error.
Future<int> webworkPackageDesktopApp(
  List<String> args, {
  String? appDirectory,
  StringSink? out,
  StringSink? err,
}) async {
  final stdoutSink = out ?? stdout;
  final stderrSink = err ?? stderr;
  final app = appDirectory ?? Directory.current.path;
  // The first NON-FLAG argument: a flag in first position (`--verify`) is not
  // a platform name.
  final positional = args.where((a) => !a.startsWith('-')).toList();
  final platform = positional.isEmpty
      ? Platform.operatingSystem
      : positional.first;
  if (args.contains('-h') || args.contains('--help')) {
    stdoutSink.writeln(webworkPackageAppUsage);
    return 0;
  }
  if (!webworkDesktopPlatforms.contains(platform)) {
    stderrSink.writeln('Unknown platform "$platform".\n\n$webworkPackageAppUsage');
    return 2;
  }
  if (platform != Platform.operatingSystem) {
    // The AI source is platform-neutral (the platform-specific CLI is chosen
    // by the user's own install), but `flutter build` builds for the host
    // only.
    stderrSink.writeln(
      'Cross-building is not supported by flutter build: build $platform on '
      'a $platform machine.',
    );
    return 2;
  }

  final verifyOnly = args.contains('--verify');
  final skipFlutter = verifyOnly || args.contains('--no-flutter-build');
  if (!skipFlutter) {
    // A previous run's staged source is removed before the build, not after.
    // On macOS the `ai/` folder sits in `Contents/MacOS`, which codesign
    // treats as code: a `flutter build` over a bundle that already carries it
    // fails at CodeSign with "code object is not signed at all … in
    // subcomponent … ai/package-lock.json" (measured 2026-10-05, woneqrb4).
    // The staging step rewrites the folder anyway.
    final previous = webworkExecutableDirFor(platform, appDirectory: app);
    if (previous != null) {
      final staged = Directory(
        '$previous${Platform.pathSeparator}$agentSdkServerPayloadDir',
      );
      if (staged.existsSync()) {
        stdoutSink.writeln('Removing the previous build\'s ${staged.path}');
        staged.deleteSync(recursive: true);
      }
    }
    stdoutSink.writeln('flutter build $platform --release');
    final build = await Process.start(
      'flutter',
      ['build', platform, '--release'],
      workingDirectory: app,
      mode: ProcessStartMode.inheritStdio,
      // On Windows `flutter` is `flutter.bat`, which CreateProcess does not
      // start by name; the arguments are constants.
      runInShell: Platform.isWindows,
    );
    final code = await build.exitCode;
    if (code != 0) return code;
  }

  final executableDir = webworkExecutableDirFor(platform, appDirectory: app);
  if (executableDir == null) {
    stderrSink.writeln(
      'No release build found for $platform. Run without --no-flutter-build, '
      'or run `flutter build $platform --release` first.',
    );
    return 1;
  }

  final payloadDir =
      '$executableDir${Platform.pathSeparator}$agentSdkServerPayloadDir';

  if (!verifyOnly) {
    final source = _nodeSourceDir();
    if (source == null) {
      stderrSink.writeln(
        'tom_core_agentic/node not found: run tool/package_app.dart with '
        '`dart run` from the application\'s directory.',
      );
      return 1;
    }
    try {
      final report = stageAgentSdkServer(
        nodeSourceDir: source,
        destination: payloadDir,
      );
      stdoutSink.writeln('AI server source: $report');
    } on AgentSdkStagingException catch (e) {
      stderrSink.writeln(e.message);
      return 1;
    }
  }

  // Always, not only under `--verify`: staging reports what it copied, and
  // the check is what says the build carries exactly the source — no more.
  final verification = verifyAgentSdkServerSource(sourceDir: payloadDir);
  if (!verification.ok) {
    stderrSink.writeln('This build is not shippable:\n$verification');
    return 1;
  }
  stdoutSink.writeln('AI server source verified: $verification');
  return 0;
}

/// The command line `tool/package_app.dart` takes.
const webworkPackageAppUsage = '''
Usage: dart run tool/package_app.dart [platform] [--no-flutter-build|--verify]

  platform             macos | linux | windows. Defaults to this host.
  --no-flutter-build   Only refresh the AI server source of an existing build.
  --verify             Check an existing build's AI server source and change
                       nothing. Exits non-zero when the build is not
                       shippable: the source is missing (a plain `flutter
                       build`), or the build carries node_modules or any part
                       of the Agent SDK, which is installed by the user and
                       must never ship.
''';

/// The directory holding the built executable of the application in
/// [appDirectory], or null when there is no build.
///
/// The three layouts are Flutter's, not ours, and the architecture segment on
/// Linux/Windows is why this is a search rather than a constant.
String? webworkExecutableDirFor(String platform, {String? appDirectory}) {
  final sep = Platform.pathSeparator;
  final app = appDirectory ?? Directory.current.path;
  final build = Directory('$app${sep}build');
  if (!build.existsSync()) return null;

  switch (platform) {
    case 'macos':
      final products = Directory(
        '${build.path}${sep}macos${sep}Build${sep}Products${sep}Release',
      );
      if (!products.existsSync()) return null;
      for (final entity in products.listSync()) {
        if (entity is Directory && entity.path.endsWith('.app')) {
          return '${entity.path}${sep}Contents${sep}MacOS';
        }
      }
      return null;
    case 'linux':
      return _firstExisting(
        Directory('${build.path}${sep}linux'),
        (arch) => '${arch.path}${sep}release${sep}bundle',
      );
    case 'windows':
      return _firstExisting(
        Directory('${build.path}${sep}windows'),
        (arch) => '${arch.path}${sep}runner${sep}Release',
      );
  }
  return null;
}

/// The first architecture subdirectory of [parent] for which [layout] exists.
String? _firstExisting(Directory parent, String Function(Directory) layout) {
  if (!parent.existsSync()) return null;
  for (final entity in parent.listSync()) {
    if (entity is! Directory) continue;
    final candidate = layout(entity);
    if (Directory(candidate).existsSync()) return candidate;
  }
  return null;
}

/// `tom_core_agentic/node`, the server's tracked source: found through the
/// running program's package configuration, so it is the copy the app links,
/// wherever the workspace puts it.
String? _nodeSourceDir() {
  final scripts = agentSdkServerScriptCandidates(executableDir: '');
  if (scripts.isEmpty) return null;
  return File(scripts.first).parent.path;
}
