/// Builds the standalone AI server payload a packaged app ships
/// (spec_ai_integration §2.3, "Packaging").
///
/// **What this exists to settle.** The standalone transport runs a Node script
/// that imports the Claude Agent SDK, and the SDK is not a library that can be
/// flattened into one file: since 0.3 it runs the Claude Code CLI as a
/// **native binary** it spawns as a grandchild process, shipped in a
/// per-platform package (`@anthropic-ai/claude-agent-sdk-darwin-arm64` and
/// seven siblings) that npm installs as an optional dependency of the SDK. A
/// bundler flattens an import graph; a native executable is not an import. So
/// the dependency tree ships **expanded**, and something has to produce it at
/// build time — this.
///
/// **What it deliberately does not do.** It does not fetch, embed, or otherwise
/// provide a **Node runtime**. Node is a prerequisite the user supplies (§2.3):
/// the standalone transport's other prerequisite is an Anthropic credential,
/// and there is no population of users who hold one of those and no Node. When
/// it is absent the §8 gate simply stays shut.
///
/// **Pruning to one platform is not an optimisation, it is what makes the
/// payload shippable.** The CLI binary is ~225 MB per platform, and the SDK
/// declares eight. npm installs only the package whose `os`/`cpu` match the
/// build host, so an ordinary install already holds one — but a tree installed
/// with `--force`, or copied from another machine, holds others, and shipping a
/// Linux binary inside a macOS app bundle is a quarter of a gigabyte of bytes
/// that cannot execute. So the bundler drops every platform package but this
/// host's, and the verifier refuses a payload that carries another.
///
/// **Optional dependencies are installed, not omitted.** Under 0.1.x the
/// install ran `--omit=optional` to drop `sharp`'s image binaries; under 0.3
/// the CLI itself is the optional dependency, and omitting it ships an SDK
/// with nothing to spawn.
library;

import 'dart:convert';
import 'dart:io';

// For `webworkAiServerScriptName`. The producer, the verifier and the
// consumer must name the same file, and one declaration is how that stops
// being a thing anyone has to remember.
import 'transport/standalone_transport.dart';

/// The npm scope holding the SDK and its per-platform CLI packages.
const _sdkScope = '@anthropic-ai';

/// The SDK's package name within [_sdkScope]; a platform package is this plus
/// `-<platform>`.
const _sdkName = 'claude-agent-sdk';

/// The Agent SDK's name for a host's platform package suffix — `darwin-arm64`,
/// `linux-x64`, `win32-x64` — or null for a host it ships no CLI for.
///
/// The names are the SDK's (Node's `process.platform`-`process.arch`), not
/// Dart's, so this is a translation rather than a formatting. On Linux the SDK
/// also ships a `-musl` variant and picks between the two at run time by the
/// host's libc, so the bundler keeps both when both are present.
String? webworkAgentSdkPlatformFor({
  required String operatingSystem,
  required bool isArm64,
}) {
  final arch = isArm64 ? 'arm64' : 'x64';
  return switch (operatingSystem) {
    'macos' => 'darwin-$arch',
    'linux' => 'linux-$arch',
    'windows' => 'win32-$arch',
    _ => null,
  };
}

/// The platform suffix for the machine this is running on.
String? get webworkHostAgentSdkPlatform => webworkAgentSdkPlatformFor(
  operatingSystem: Platform.operatingSystem,
  isArm64: Platform.version.contains('arm64'),
);

/// The platform package names [platform] keeps: itself, and on Linux its
/// `-musl` twin, which the SDK chooses between at run time.
Set<String> _keptPlatformPackages(String platform) => {
  '$_sdkName-$platform',
  if (platform.startsWith('linux-')) '$_sdkName-$platform-musl',
};

/// Whether [name], a directory under [_sdkScope], is a platform CLI package.
bool _isPlatformPackage(String name) => name.startsWith('$_sdkName-');

/// What a bundling run did, so a build log says something a human can check.
class WebworkAiBundleReport {
  /// Where the payload was written.
  final String destination;

  /// Files copied.
  final int fileCount;

  /// Bytes copied.
  final int byteCount;

  /// Platform CLI packages dropped, by package name.
  final List<String> prunedPlatforms;

  /// The platform kept, or null when the host is one the SDK ships no CLI for
  /// — in which case nothing was pruned, because guessing wrong would leave a
  /// payload with no usable binary at all.
  final String? keptPlatform;

  const WebworkAiBundleReport({
    required this.destination,
    required this.fileCount,
    required this.byteCount,
    required this.prunedPlatforms,
    required this.keptPlatform,
  });

  @override
  String toString() =>
      'WebworkAiBundleReport($destination: $fileCount files, '
      '${(byteCount / (1024 * 1024)).toStringAsFixed(1)} MiB, '
      'kept ${keptPlatform ?? "every"} CLI'
      '${prunedPlatforms.isEmpty ? '' : ', pruned ${prunedPlatforms.join(", ")}'})';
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
/// [runInstall] controls whether `npm ci --omit=dev` runs first. A build
/// machine wants it (it is the only thing that makes the payload reproducible
/// from the committed lockfile); a test with an already-installed tree does
/// not, because `npm ci` needs a network and a test that needs a network tests
/// the network.
Future<WebworkAiBundleReport> bundleWebworkAiServer({
  required String nodeSourceDir,
  required String destination,
  bool runInstall = true,
  bool pruneForeignPlatforms = true,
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
  final script = File('$nodeSourceDir$sep$webworkAiServerScriptName');
  if (!script.existsSync()) {
    throw WebworkAiBundleException(
      'No $webworkAiServerScriptName in "$nodeSourceDir".',
    );
  }

  if (runInstall) {
    log?.call('npm ci --omit=dev in $nodeSourceDir');
    final ProcessResult result;
    try {
      result = await Process.run(
        npmExecutable,
        const ['ci', '--omit=dev'],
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
      '`npm ci --omit=dev` there first. The tree is not committed (it is '
      'reproducible from package-lock.json, which is).',
    );
  }

  final target = Directory(destination);
  if (target.existsSync()) target.deleteSync(recursive: true);
  target.createSync(recursive: true);

  final keptPlatform = pruneForeignPlatforms
      ? webworkHostAgentSdkPlatform
      : null;
  final kept = keptPlatform == null
      ? null
      : _keptPlatformPackages(keptPlatform);
  final pruned = <String>{};
  var files = 0;
  var bytes = 0;

  // Only the three things the server needs: the script, the manifest that
  // makes it an ESM module, and the installed tree. Not package-lock.json (a
  // build input, not a runtime one) and not the README.
  for (final name in [
    webworkAiServerScriptName,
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
        keptPlatformPackages: kept,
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
    prunedPlatforms: pruned.toList()..sort(),
    keptPlatform: keptPlatform,
  );
  log?.call(report.toString());
  return report;
}

/// What [verifyWebworkAiPayload] found.
///
/// A list of problems rather than a throw on the first one: a release check
/// that reports one fault per run makes fixing three faults three builds.
class WebworkAiPayloadVerification {
  /// The directory that was checked.
  final String payloadDir;

  /// Everything wrong with it, in the order checked. Empty means shippable.
  final List<String> problems;

  /// The platform CLI packages actually present, by suffix, sorted.
  final List<String> cliPlatforms;

  /// The platform the payload was expected to be pruned to, or null when this
  /// host is one the SDK ships no CLI for — in which case the bundler keeps
  /// every platform and so does the expectation.
  final String? expectedPlatform;

  const WebworkAiPayloadVerification({
    required this.payloadDir,
    required this.problems,
    required this.cliPlatforms,
    required this.expectedPlatform,
  });

  /// Whether the payload is shippable.
  bool get ok => problems.isEmpty;

  @override
  String toString() => ok
      ? 'WebworkAiPayloadVerification($payloadDir: ok, '
            'CLI ${cliPlatforms.join(", ")})'
      : 'WebworkAiPayloadVerification($payloadDir: ${problems.length} '
            'problem${problems.length == 1 ? '' : 's'})\n'
            '${problems.map((p) => '  • $p').join('\n')}';
}

/// Checks that [payloadDir] holds a payload a packaged app can actually run.
///
/// **Why this exists.** `bundleWebworkAiServer` produces a correct payload, and
/// nothing forces anyone to call it: a plain `flutter build macos` succeeds and
/// yields a runnable app whose standalone transport can never resolve a script.
/// That failure is **invisible** — a missing payload is a closed §8 gate, which
/// is exactly what a machine with no Node looks like — so the only moment it
/// can be caught is at build time, by asking.
///
/// It is the **inverse of the bundler and lives beside it deliberately**: the
/// two agree about the payload's shape only for as long as one file owns that
/// shape. Split across two files they drift, and the drift is silent in the
/// direction that matters (a verifier checking for something the bundler
/// stopped shipping fails loudly; one that stopped checking does not).
///
/// What the SDK needs is read from the SDK's own manifest where it says so —
/// its entry point from `main`, its peers from `peerDependencies` — so an SDK
/// release that renames its entry or adds a peer is checked for what it now
/// requires rather than for what an earlier one did.
///
/// Verifies against this host's platform. Use [verifyWebworkAiPayloadFor] to
/// state the platform, which is what the tests do — the host's is the one
/// input a test cannot move.
WebworkAiPayloadVerification verifyWebworkAiPayload({
  required String payloadDir,
}) => verifyWebworkAiPayloadFor(
  payloadDir: payloadDir,
  expectedPlatform: webworkHostAgentSdkPlatform,
);

/// The verification proper, with the one unmockable input passed in.
///
/// [expectedPlatform] null means "this host has no CLI package", which is the
/// case in which the bundler keeps every platform — so the expectation becomes
/// "at least one" rather than "this one". It is not a way to switch the check
/// off: a payload with no CLI at all is a problem either way.
WebworkAiPayloadVerification verifyWebworkAiPayloadFor({
  required String payloadDir,
  required String? expectedPlatform,
}) {
  final sep = Platform.pathSeparator;
  final problems = <String>[];
  final platforms = <String>[];

  WebworkAiPayloadVerification result() => WebworkAiPayloadVerification(
    payloadDir: payloadDir,
    problems: List.unmodifiable(problems),
    cliPlatforms: List.unmodifiable(platforms..sort()),
    expectedPlatform: expectedPlatform,
  );

  if (!Directory(payloadDir).existsSync()) {
    // The whole-payload-missing case, and the one a plain `flutter build`
    // produces. Everything below would report the same fact five more times.
    problems.add(
      'no AI payload directory at "$payloadDir" — this build never ran '
      'tool/package_app.dart, so its standalone AI transport can never start',
    );
    return result();
  }

  void requireFile(String path, String what) {
    final file = File(path);
    if (!file.existsSync()) {
      problems.add('$what is missing: "$path"');
    } else if (file.lengthSync() == 0) {
      // A zero-length file is what an interrupted copy leaves behind, and it
      // passes every existence check ever written.
      problems.add('$what is empty: "$path"');
    }
  }

  requireFile('$payloadDir$sep$webworkAiServerScriptName', 'the server script');
  requireFile('$payloadDir${sep}package.json', "the server's manifest");

  final modules = '$payloadDir${sep}node_modules';
  final scope = '$modules$sep$_sdkScope';
  final sdkDir = '$scope$sep$_sdkName';
  final manifest = File('$sdkDir${sep}package.json');
  if (!manifest.existsSync()) {
    // One diagnosis rather than several: everything below addresses this
    // package, so reporting each of them separately would describe one fault
    // as several and point at none of them.
    problems.add(
      'the Agent SDK is missing from the payload: "$sdkDir" — the '
      'node_modules tree was not copied, or the SDK package was renamed '
      'upstream',
    );
    return result();
  }

  Map<String, Object?> sdk;
  try {
    sdk = jsonDecode(manifest.readAsStringSync()) as Map<String, Object?>;
  } on FormatException catch (e) {
    problems.add('the Agent SDK\'s manifest is unreadable: ${e.message}');
    return result();
  }

  // The importable half: what the server's `import` resolves to.
  final main = sdk['main'];
  if (main is! String || main.isEmpty) {
    problems.add('the Agent SDK\'s manifest names no entry point (`main`)');
  } else {
    requireFile(
      '$sdkDir$sep${main.replaceAll('/', sep)}',
      "the Agent SDK's entry point",
    );
  }

  // npm installs peers since v7, so a missing one is a tree installed by a
  // tool that does not — and the SDK fails at import, not at build.
  final peers = sdk['peerDependencies'];
  if (peers is Map) {
    for (final peer in peers.keys.cast<String>()) {
      final dir = '$modules$sep${peer.replaceAll('/', sep)}';
      if (!File('$dir${sep}package.json').existsSync()) {
        problems.add('the Agent SDK\'s peer "$peer" is missing: "$dir"');
      }
    }
  }

  platforms.addAll(
    Directory(scope)
        .listSync()
        .whereType<Directory>()
        .map((d) => d.path.split(sep).last)
        .where(_isPlatformPackage)
        .map((name) => name.substring(_sdkName.length + 1)),
  );

  if (platforms.isEmpty) {
    problems.add(
      'no Claude Code CLI package under "$scope" — the SDK has nothing to '
      'spawn; the tree was installed with optional dependencies omitted',
    );
    return result();
  }
  if (expectedPlatform != null) {
    final allowed = {
      for (final name in _keptPlatformPackages(expectedPlatform))
        name.substring(_sdkName.length + 1),
    };
    final foreign = platforms.where((p) => !allowed.contains(p)).toList();
    if (!platforms.any(allowed.contains)) {
      problems.add(
        'the payload carries no CLI for "$expectedPlatform", only '
        '"${(platforms..sort()).join('", "')}"',
      );
    } else if (foreign.isNotEmpty) {
      // Each foreign package is ~225 MB that cannot execute on the machine
      // the payload ships to.
      problems.add(
        'the payload should carry only the "$expectedPlatform" CLI and also '
        'carries "${(foreign..sort()).join('", "')}"',
      );
    }
  }

  for (final platform in platforms) {
    final dir = '$scope$sep$_sdkName-$platform';
    final binary = File(
      '$dir$sep${platform.startsWith('win32-') ? 'claude.exe' : 'claude'}',
    );
    requireFile(binary.path, 'the Claude Code CLI for $platform');
    // The bit, not the file: a native binary that arrived without `+x` fails
    // at a depth no directory listing reveals, which is the whole reason the
    // bundler re-applies it.
    if (!Platform.isWindows &&
        binary.existsSync() &&
        binary.statSync().mode & 0x49 == 0) {
      problems.add(
        'the Claude Code CLI for $platform is not executable: '
        '"${binary.path}" lost its mode on the way into the payload',
      );
    }
  }

  return result();
}

/// Copies [from] to [to], skipping platform CLI packages not in
/// [keptPlatformPackages] (null keeps every one).
///
/// Returns (files, bytes). Symlinks are resolved rather than recreated: an app
/// bundle that carries a link into the build machine's home directory is a
/// payload that works exactly once, on the machine that built it.
(int, int) _copyTree(
  Directory from,
  Directory to, {
  required Set<String>? keptPlatformPackages,
  required Set<String> pruned,
}) {
  var files = 0;
  var bytes = 0;
  to.createSync(recursive: true);
  final inScope = from.path.endsWith('${Platform.pathSeparator}$_sdkScope');
  for (final entity in from.listSync(followLinks: false)) {
    final name = entity.path.split(Platform.pathSeparator).last;
    final target = '${to.path}${Platform.pathSeparator}$name';

    if (keptPlatformPackages != null &&
        inScope &&
        _isPlatformPackage(name) &&
        !keptPlatformPackages.contains(name)) {
      pruned.add(name);
      continue;
    }

    final resolvedType = FileSystemEntity.typeSync(entity.path);
    if (resolvedType == FileSystemEntityType.directory) {
      final counted = _copyTree(
        Directory(entity.path),
        Directory(target),
        keptPlatformPackages: keptPlatformPackages,
        pruned: pruned,
      );
      files += counted.$1;
      bytes += counted.$2;
    } else if (resolvedType == FileSystemEntityType.file) {
      final source = File(entity.path);
      final copied = source.copySync(target);
      // Executable bits matter: the payload contains the native CLI binary,
      // and a copy that arrives without the bit fails at a depth no file
      // listing reveals — the tree looks complete.
      //
      // **`copySync` does preserve the mode**, measured on macOS and Linux
      // (`100755` in and `100755` out), so this is a guard rather than a fix
      // for an observed failure. `File.copySync`'s documentation promises
      // nothing about permissions, so the guarantee is an implementation detail
      // rather than a contract, and re-applying the bit costs one `chmod` per
      // executable file in a payload built once at release time.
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
