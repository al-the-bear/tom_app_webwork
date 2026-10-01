/// Release build: `flutter build`, then the standalone AI server payload.
///
/// ```bash
/// cd tom_webwork_app
/// dart run tool/package_app.dart macos
/// ```
///
/// **Why this exists rather than a line in a README.** The payload has to land
/// in `<app-executable-dir>/ai/`, and where that directory *is* differs per
/// platform in ways that are easy to get subtly wrong (a macOS app bundle
/// nests it three levels down; Linux and Windows put an architecture in the
/// path). Encoding it once, here, is the difference between a build step that
/// works and one that silently produces an app whose AI button is permanently
/// grey — because a missing payload is a **closed §8 gate**, not an error, so
/// nothing shouts when the copy went to the wrong place.
///
/// Node itself is **not** shipped (`spec_ai_integration` §2.3): it is a
/// prerequisite the user supplies. A machine without one gets the same closed
/// gate, which is the specified behaviour and not a packaging failure.
///
/// **The step proves its own output, and `--verify` alone is a release gate.**
/// Nothing forces anyone to run this script: a plain `flutter build macos`
/// succeeds and yields a runnable app whose AI is permanently off, and because
/// a missing payload is a closed gate rather than an error there is no log
/// line anywhere that says so. So the payload is verified after it is written,
/// and `--verify` runs the same check against an existing build without
/// touching it — the form a release pipeline uses.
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
    // The payload carries only *this host's* native Claude Code CLI, so a
    // cross build would ship a binary that cannot execute. Refusing is better than
    // shipping it: the failure would otherwise appear as a working app whose
    // searches fail on the user's machine.
    stderr.writeln(
      'Cross-building is not supported: the AI payload is pruned to the host '
      'platform. Build $platform on a $platform machine.',
    );
    exit(2);
  }

  final verifyOnly = args.contains('--verify');
  final skipFlutter = verifyOnly || args.contains('--no-flutter-build');
  if (!skipFlutter) {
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
    final report = await bundleWebworkAiServer(
      nodeSourceDir: _nodeSourceDir(),
      destination: payloadDir,
      log: stdout.writeln,
    );
    stdout.writeln('AI payload: $report');
  }

  // Always, not only under `--verify`. Producing the payload and *checking*
  // the produced payload are different claims: the bundler reports what it
  // copied, and a copy can succeed into a tree that is still not runnable — a
  // prune that kept the wrong triple, a native binary that arrived without its
  // mode. The check costs a handful of stats on a step that runs at release
  // time.
  final verification = verifyWebworkAiPayload(payloadDir: payloadDir);
  if (!verification.ok) {
    stderr.writeln('This build is not shippable:\n$verification');
    exit(1);
  }
  stdout.writeln('AI payload verified: $verification');
}

const _usage = '''
Usage: dart run tool/package_app.dart [platform] [--no-flutter-build|--verify]

  platform             macos | linux | windows. Defaults to this host.
  --no-flutter-build   Only refresh the AI payload of an existing build.
  --verify             Check an existing build's payload and change nothing.
                       Exits non-zero when the build is not shippable, which
                       is what makes this usable as a release gate: a plain
                       `flutter build` produces a runnable app whose AI is
                       permanently and silently off, and that is the one thing
                       a build log cannot tell you.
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
