/// Builds the standalone AI server payload a packaged app ships
/// (spec_ai_integration §2.3, "Packaging").
///
/// **What this exists to settle.** The standalone transport runs a Node script
/// that imports the Claude Agent SDK. The SDK is not a library that can be
/// flattened into one file: it ships `cli.js` as a *separate program* the SDK
/// spawns as a grandchild process, two `.wasm` assets it loads by path, and a
/// vendored native `ripgrep` per platform. A bundler flattens an import graph;
/// none of those three is an import. So the dependency tree ships **expanded**,
/// and something has to produce it at build time — this.
///
/// **What it deliberately does not do.** It does not fetch, embed, or otherwise
/// provide a **Node runtime**. Node is a prerequisite the user supplies (§2.3):
/// the standalone transport's other prerequisite is an Anthropic credential,
/// and there is no population of users who hold one of those and no Node. When
/// it is absent the §8 gate simply stays shut.
///
/// **Pruning is not an optimisation here, it is the difference between a
/// shippable payload and an unshippable one.** A plain `npm ci` produces ~90 MB,
/// of which ~53 MB is ripgrep for five platform triples and ~15 MB is `sharp`'s
/// per-platform native binaries. One host's share is ~31 MB. Shipping the other
/// four platforms' binaries inside a macOS app bundle is not caution, it is
/// three times the download for bytes that cannot execute.
library;

import 'dart:io';

/// A platform triple in the Agent SDK's `vendor/ripgrep/` layout.
///
/// The names are the SDK's, not Dart's, so this is a translation rather than a
/// formatting: `arm64-darwin`, `x64-linux`, `x64-win32`.
String? webworkRipgrepTripleFor({
  required String operatingSystem,
  required bool isArm64,
}) {
  final arch = isArm64 ? 'arm64' : 'x64';
  return switch (operatingSystem) {
    'macos' => '$arch-darwin',
    'linux' => '$arch-linux',
    // The SDK vendors no arm64 build for Windows; an arm64 Windows host runs
    // the x64 binary under emulation, which is what the SDK itself assumes.
    'windows' => 'x64-win32',
    _ => null,
  };
}

/// The triple for the machine this is running on.
String? get webworkHostRipgrepTriple => webworkRipgrepTripleFor(
      operatingSystem: Platform.operatingSystem,
      isArm64: Platform.version.contains('arm64'),
    );

/// What a bundling run did, so a build log says something a human can check.
class WebworkAiBundleReport {
  /// Where the payload was written.
  final String destination;

  /// Files copied.
  final int fileCount;

  /// Bytes copied.
  final int byteCount;

  /// Platform triples dropped from the vendored ripgrep tree.
  final List<String> prunedTriples;

  /// The triple kept, or null when the host is one the SDK does not vendor for
  /// — in which case nothing was pruned, because guessing wrong would leave a
  /// payload with no usable binary at all.
  final String? keptTriple;

  const WebworkAiBundleReport({
    required this.destination,
    required this.fileCount,
    required this.byteCount,
    required this.prunedTriples,
    required this.keptTriple,
  });

  @override
  String toString() => 'WebworkAiBundleReport($destination: $fileCount files, '
      '${(byteCount / (1024 * 1024)).toStringAsFixed(1)} MiB, '
      'kept ${keptTriple ?? "every"} ripgrep'
      '${prunedTriples.isEmpty ? '' : ', pruned ${prunedTriples.join(", ")}'})';
}

/// Thrown when the payload cannot be produced. A build failure, never a
/// runtime one: at run time a missing payload is the §8 gate, not an error.
class WebworkAiBundleException implements Exception {
  final String message;
  const WebworkAiBundleException(this.message);
  @override
  String toString() => 'WebworkAiBundleException: $message';
}

/// Copies the server payload from [nodeSourceDir] into [destination].
///
/// [destination] is the directory the packaged app will look in — the
/// `ai/` folder beside the app executable (`webworkAiServerPayloadDir`). It is
/// **replaced**, not merged: a stale `node_modules` left over from a previous
/// SDK version is exactly the failure this would otherwise ship.
///
/// [runInstall] controls whether `npm ci` runs first. A build machine wants it
/// (it is the only thing that makes the payload reproducible from the committed
/// lockfile); a test with an already-installed tree does not, because `npm ci`
/// needs a network and a test that needs a network tests the network.
Future<WebworkAiBundleReport> bundleWebworkAiServer({
  required String nodeSourceDir,
  required String destination,
  bool runInstall = true,
  bool pruneForeignRipgrep = true,
  String npmExecutable = 'npm',
  void Function(String message)? log,
}) async {
  final source = Directory(nodeSourceDir);
  if (!source.existsSync()) {
    throw WebworkAiBundleException(
      'The AI server source folder "$nodeSourceDir" does not exist.',
    );
  }
  final sep = Platform.pathSeparator;
  final script = File('$nodeSourceDir${sep}webwork_ai_server.js');
  if (!script.existsSync()) {
    throw WebworkAiBundleException(
      'No webwork_ai_server.js in "$nodeSourceDir".',
    );
  }

  if (runInstall) {
    log?.call('npm ci --omit=optional in $nodeSourceDir');
    final ProcessResult result;
    try {
      result = await Process.run(
        npmExecutable,
        const ['ci', '--omit=optional'],
        workingDirectory: nodeSourceDir,
        runInShell: false,
      );
    } on ProcessException catch (e) {
      throw WebworkAiBundleException(
        'Could not run "$npmExecutable": ${e.message}. Node.js and npm are '
        'build-time prerequisites for the AI server payload (they are not '
        'runtime prerequisites of the app itself).',
      );
    }
    if (result.exitCode != 0) {
      throw WebworkAiBundleException(
        'npm ci failed with exit code ${result.exitCode}: ${result.stderr}',
      );
    }
  }

  final modules = Directory('$nodeSourceDir${sep}node_modules');
  if (!modules.existsSync()) {
    throw WebworkAiBundleException(
      'No node_modules in "$nodeSourceDir" — run with install enabled, or '
      '`npm ci` there first. The tree is not committed (it is reproducible '
      'from package-lock.json, which is).',
    );
  }

  final target = Directory(destination);
  if (target.existsSync()) target.deleteSync(recursive: true);
  target.createSync(recursive: true);

  final keptTriple = pruneForeignRipgrep ? webworkHostRipgrepTriple : null;
  final pruned = <String>{};
  var files = 0;
  var bytes = 0;

  // Only the three things the server needs: the script, the manifest that
  // makes it an ESM module, and the installed tree. Not package-lock.json (a
  // build input, not a runtime one) and not the README.
  for (final name in const [
    'webwork_ai_server.js',
    'package.json',
    'node_modules',
  ]) {
    final from = '$nodeSourceDir$sep$name';
    final to = '$destination$sep$name';
    final entity = FileSystemEntity.typeSync(from);
    if (entity == FileSystemEntityType.notFound) {
      throw WebworkAiBundleException('Missing "$name" in "$nodeSourceDir".');
    }
    if (entity == FileSystemEntityType.directory) {
      final counted = _copyTree(
        Directory(from),
        Directory(to),
        keptTriple: keptTriple,
        pruned: pruned,
      );
      files += counted.$1;
      bytes += counted.$2;
    } else {
      final copied = File(from).copySync(to);
      files += 1;
      bytes += copied.lengthSync();
    }
  }

  final report = WebworkAiBundleReport(
    destination: destination,
    fileCount: files,
    byteCount: bytes,
    prunedTriples: pruned.toList()..sort(),
    keptTriple: keptTriple,
  );
  log?.call(report.toString());
  return report;
}

/// Copies [from] to [to], skipping vendored ripgrep builds for other platforms.
///
/// Returns (files, bytes). Symlinks are resolved rather than recreated: an app
/// bundle that carries a link into the build machine's home directory is a
/// payload that works exactly once, on the machine that built it.
(int, int) _copyTree(
  Directory from,
  Directory to, {
  required String? keptTriple,
  required Set<String> pruned,
}) {
  var files = 0;
  var bytes = 0;
  to.createSync(recursive: true);
  for (final entity in from.listSync(followLinks: false)) {
    final name = entity.path.split(Platform.pathSeparator).last;
    final target = '${to.path}${Platform.pathSeparator}$name';

    // The vendored ripgrep tree: keep this host's triple, drop the rest.
    if (keptTriple != null &&
        from.path.endsWith(
            '${Platform.pathSeparator}vendor${Platform.pathSeparator}ripgrep') &&
        entity is Directory &&
        name != keptTriple) {
      pruned.add(name);
      continue;
    }

    final resolvedType = FileSystemEntity.typeSync(entity.path);
    if (resolvedType == FileSystemEntityType.directory) {
      final counted = _copyTree(
        Directory(entity.path),
        Directory(target),
        keptTriple: keptTriple,
        pruned: pruned,
      );
      files += counted.$1;
      bytes += counted.$2;
    } else if (resolvedType == FileSystemEntityType.file) {
      final source = File(entity.path);
      final copied = source.copySync(target);
      // Executable bits matter: the payload contains a native ripgrep binary,
      // and a copy that arrives without the bit fails at a depth no file
      // listing reveals — the tree looks complete.
      //
      // **`copySync` does preserve the mode**, measured on macOS and Linux
      // (`100755` in and `100755` out), so this is a guard rather than a fix
      // for an observed failure — and the comment that used to stand here said
      // the opposite. `File.copySync`'s documentation promises nothing about
      // permissions, so the guarantee is an implementation detail rather than a
      // contract, and re-applying the bit costs one `chmod` per executable file
      // in a payload built once at release time. `WONEPRPC89-1` asserts the
      // outcome rather than this mechanism, which is why disabling this block
      // does not fail it: the property is "the payload's ripgrep is
      // executable", and two things deliver it.
      if (!Platform.isWindows) {
        final mode = source.statSync().mode;
        if (mode & 0x49 != 0) {
          Process.runSync('chmod', ['+x', copied.path], runInShell: false);
        }
      }
      files += 1;
      bytes += copied.lengthSync();
    }
    // Anything else (a broken link, a socket) is not part of a payload.
  }
  return (files, bytes);
}
