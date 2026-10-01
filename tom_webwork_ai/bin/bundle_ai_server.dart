/// Build step: produce the standalone AI server payload for a packaged app.
///
/// Run after `flutter build <platform>`, pointing at the `ai/` folder beside
/// the built executable:
///
/// ```bash
/// dart run tom_webwork_ai:bundle_ai_server \
///   --dest ../tom_webwork_app/build/macos/Build/Products/Release/Webwork.app/Contents/MacOS/ai
/// ```
///
/// The payload is ~246 MiB on macOS/arm64 (one platform's native Claude Code CLI). It contains no
/// Node runtime — Node is a prerequisite the user supplies
/// (`spec_ai_integration` §2.3) — so a machine without one gets a closed §8
/// gate rather than a broken app.
library;

import 'dart:io';

import 'package:tom_webwork_ai/tom_webwork_ai.dart';

Future<void> main(List<String> args) async {
  String? destination;
  var source = _defaultSourceDir();
  var install = true;
  var prune = true;

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    String next() {
      if (i + 1 >= args.length) {
        stderr.writeln('Missing value for $arg');
        exit(2);
      }
      return args[++i];
    }

    switch (arg) {
      case '--dest' || '-d':
        destination = next();
      case '--source' || '-s':
        source = next();
      case '--no-install':
        install = false;
      case '--all-platforms':
        prune = false;
      case '--help' || '-h':
        stdout.writeln(_usage);
        return;
      default:
        stderr.writeln('Unknown argument: $arg\n\n$_usage');
        exit(2);
    }
  }

  if (destination == null) {
    stderr.writeln('--dest is required.\n\n$_usage');
    exit(2);
  }

  try {
    final report = await bundleWebworkAiServer(
      nodeSourceDir: source,
      destination: destination,
      runInstall: install,
      pruneForeignPlatforms: prune,
      log: stdout.writeln,
    );
    stdout.writeln('AI server payload ready: ${report.destination}');
  } on WebworkAiBundleException catch (e) {
    stderr.writeln(e.message);
    exit(1);
  }
}

/// This package's own `node/` folder, found from the running script.
String _defaultSourceDir() {
  final sep = Platform.pathSeparator;
  final uri = Platform.script;
  if (uri.isScheme('file')) {
    // bin/bundle_ai_server.dart → ../node
    final binDir = File.fromUri(uri).parent;
    final candidate = '${binDir.parent.path}${sep}node';
    if (Directory(candidate).existsSync()) return candidate;
  }
  return '${Directory.current.path}${sep}node';
}

const _usage = '''
Usage: dart run tom_webwork_ai:bundle_ai_server --dest <dir> [options]

  -d, --dest <dir>    Where to write the payload (the app's `ai/` folder).
  -s, --source <dir>  The `node/` source folder. Defaults to this package's.
      --no-install    Skip `npm ci --omit=dev`; use the node_modules already
                      present.
      --all-platforms Keep every platform's Claude Code CLI package present,
                      not just this host's. Each is ~225 MB; npm installs only
                      the host's, so this matters only for a tree installed
                      with --force or copied from another machine.
''';
