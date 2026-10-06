/// Release build: `flutter build`, then the standalone AI server's source.
///
/// ```bash
/// cd tom_webwork_app
/// dart run tool/package_app.dart macos
/// ```
///
/// **What it adds to the build, and what it never adds.** The build carries the
/// AI server's three source files — `webwork_ai_server.js`, `package.json` and
/// `package-lock.json`, all ours, GPL-3.0-or-later — in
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

import 'package:tom_webwork_ai/tom_webwork_ai.dart';

/// The platforms this root is scaffolded for (`macos/`, `linux/`, `windows/`).
const _platforms = {'macos', 'linux', 'windows'};

Future<void> main(List<String> args) async {
  // The first NON-FLAG argument. Reading `args.first` made `--verify` (and
  // `--no-flutter-build` before it) parse as a platform name, so the two forms
  // that take no platform were the two forms that did not work.
  final positional = args.where((a) => !a.startsWith('-')).toList();
  final platform =
      positional.isEmpty ? Platform.operatingSystem : positional.first;
  if (args.contains('-h') || args.contains('--help')) {
    stdout.writeln(_usage);
    return;
  }
  if (!_platforms.contains(platform)) {
    stderr.writeln('Unknown platform "$platform".\n\n$_usage');
    exit(2);
  }
  if (platform != Platform.operatingSystem) {
    // The AI source is platform-neutral now (the platform-specific CLI is
    // chosen by the user's own install), but `flutter build` itself builds
    // for the host only.
    stderr.writeln(
      'Cross-building is not supported by flutter build: build $platform on '
      'a $platform machine.',
    );
    exit(2);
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
    final previous = _executableDirFor(platform);
    if (previous != null) {
      final staged = Directory(
        '$previous${Platform.pathSeparator}$webworkAiServerPayloadDir',
      );
      if (staged.existsSync()) {
        stdout.writeln('Removing the previous build\'s ${staged.path}');
        staged.deleteSync(recursive: true);
      }
    }
    stdout.writeln('flutter build $platform --release');
    final build = await Process.start(
      'flutter',
      ['build', platform, '--release'],
      mode: ProcessStartMode.inheritStdio,
    );
    final code = await build.exitCode;
    if (code != 0) exit(code);
  }

  final executableDir = _executableDirFor(platform);
  if (executableDir == null) {
    stderr.writeln(
      'No release build found for $platform. Run without --no-flutter-build, '
      'or run `flutter build $platform --release` first.',
    );
    exit(1);
  }

  final payloadDir =
      '$executableDir${Platform.pathSeparator}$webworkAiServerPayloadDir';

  if (!verifyOnly) {
    try {
      final report = stageWebworkAiServer(
        nodeSourceDir: _nodeSourceDir(),
        destination: payloadDir,
      );
      stdout.writeln('AI server source: $report');
    } on WebworkAiStagingException catch (e) {
      stderr.writeln(e.message);
      exit(1);
    }
  }

  // Always, not only under `--verify`: staging reports what it copied, and
  // the check is what says the build carries exactly the source — no more.
  final verification = verifyWebworkAiServerSource(sourceDir: payloadDir);
  if (!verification.ok) {
    stderr.writeln('This build is not shippable:\n$verification');
    exit(1);
  }
  stdout.writeln('AI server source verified: $verification');
}

const _usage = '''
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

/// The directory holding the built executable, or null when there is no build.
///
/// The three layouts are Flutter's, not ours, and the architecture segment on
/// Linux/Windows is why this is a search rather than a constant.
String? _executableDirFor(String platform) {
  final sep = Platform.pathSeparator;
  final build = Directory('build');
  if (!build.existsSync()) return null;

  switch (platform) {
    case 'macos':
      final products =
          Directory('build${sep}macos${sep}Build${sep}Products${sep}Release');
      if (!products.existsSync()) return null;
      for (final entity in products.listSync()) {
        if (entity is Directory && entity.path.endsWith('.app')) {
          return '${entity.path}${sep}Contents${sep}MacOS';
        }
      }
      return null;
    case 'linux':
      return _firstExisting(
        Directory('build${sep}linux'),
        (arch) => '${arch.path}${sep}release${sep}bundle',
      );
    case 'windows':
      return _firstExisting(
        Directory('build${sep}windows'),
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

/// This workspace's `tom_webwork_ai/node`.
///
/// Resolved from this script's own location rather than the working directory,
/// so the step behaves the same whether a CI job runs it from the package or
/// from the repository root.
String _nodeSourceDir() {
  final sep = Platform.pathSeparator;
  final relative = 'tom_webwork_ai${sep}node';
  final script = Platform.script;
  if (script.isScheme('file')) {
    // …/tom_webwork_app/tool/package_app.dart → …/tom_webwork_ai/node
    final sibling = File.fromUri(script).parent.parent.parent.path;
    final candidate = '$sibling$sep$relative';
    if (Directory(candidate).existsSync()) return candidate;
  }
  return '..$sep$relative';
}
