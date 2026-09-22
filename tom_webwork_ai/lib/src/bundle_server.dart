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

// For `webworkAiServerScriptName`. The producer, the verifier and the
// consumer must name the same file, and one declaration is how that stops
// being a thing anyone has to remember.
import 'transport/standalone_transport.dart';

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
  final script = File('$nodeSourceDir$sep$webworkAiServerScriptName');
  if (!script.existsSync()) {
    throw WebworkAiBundleException(
      'No $webworkAiServerScriptName in "$nodeSourceDir".',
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

/// The Agent SDK package, relative to a payload's root.
///
/// Segments rather than a path, because the separator differs and a payload is
/// verified on the machine that built it.
///
/// **Private, and the packaging tests deliberately do not use it.** They spell
/// the layout out, which looks like duplication and is the opposite: the
/// fixture is an independent statement of where the SDK actually sits, so a
/// wrong value here fails against it instead of agreeing with it. A constant
/// shared by the checker and the thing it is checked against cannot be wrong
/// in any way either of them can detect.
const _agentSdkSegments = <String>[
  'node_modules',
  '@anthropic-ai',
  'claude-agent-sdk',
];

/// What [verifyWebworkAiPayload] found.
///
/// A list of problems rather than a throw on the first one: a release check
/// that reports one fault per run makes fixing three faults three builds.
class WebworkAiPayloadVerification {
  /// The directory that was checked.
  final String payloadDir;

  /// Everything wrong with it, in the order checked. Empty means shippable.
  final List<String> problems;

  /// The ripgrep triples actually present, sorted. Empty when the vendored
  /// tree itself is missing.
  final List<String> ripgrepTriples;

  /// The triple the payload was expected to be pruned to, or null when this
  /// host is one the SDK vendors no binary for — in which case the bundler
  /// keeps every triple and so does the expectation.
  final String? expectedTriple;

  const WebworkAiPayloadVerification({
    required this.payloadDir,
    required this.problems,
    required this.ripgrepTriples,
    required this.expectedTriple,
  });

  /// Whether the payload is shippable.
  bool get ok => problems.isEmpty;

  @override
  String toString() => ok
      ? 'WebworkAiPayloadVerification($payloadDir: ok, '
          'ripgrep ${ripgrepTriples.join(", ")})'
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
/// Verifies against this host's triple. Use [verifyWebworkAiPayloadFor] to
/// state the triple, which is what the tests do — the host's is the one input
/// a test cannot move.
WebworkAiPayloadVerification verifyWebworkAiPayload({
  required String payloadDir,
}) =>
    verifyWebworkAiPayloadFor(
      payloadDir: payloadDir,
      expectedTriple: webworkHostRipgrepTriple,
    );

/// The verification proper, with the one unmockable input passed in.
///
/// [expectedTriple] null means "this host has no vendored binary", which is the
/// case in which the bundler keeps every triple — so the expectation becomes
/// "at least one" rather than "exactly this one". It is not a way to switch the
/// check off: a payload with no ripgrep at all is a problem either way.
WebworkAiPayloadVerification verifyWebworkAiPayloadFor({
  required String payloadDir,
  required String? expectedTriple,
}) {
  final sep = Platform.pathSeparator;
  final problems = <String>[];
  final triples = <String>[];

  WebworkAiPayloadVerification result() => WebworkAiPayloadVerification(
        payloadDir: payloadDir,
        problems: List.unmodifiable(problems),
        ripgrepTriples: List.unmodifiable(triples..sort()),
        expectedTriple: expectedTriple,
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

  requireFile(
    '$payloadDir$sep$webworkAiServerScriptName',
    'the server script',
  );
  requireFile(
    '$payloadDir${sep}package.json',
    "the server's manifest",
  );

  final sdkDir = '$payloadDir$sep${_agentSdkSegments.join(sep)}';
  if (!Directory(sdkDir).existsSync()) {
    // One diagnosis rather than three: everything below addresses this
    // directory, so reporting each of them separately would describe one fault
    // as several and point at none of them.
    problems.add(
      'the Agent SDK is missing from the payload: "$sdkDir" — the '
      'node_modules tree was not copied, or the SDK package was renamed '
      'upstream',
    );
    return result();
  }

  // `cli.js` is a *separate program* the SDK spawns, not an import, so it is
  // precisely what any flattening step drops while leaving an importable
  // module graph that looks complete.
  requireFile('$sdkDir${sep}cli.js', "the Agent SDK's cli.js");

  // The `.wasm` assets are loaded by path for the same reason, and are the
  // other thing a copy that filtered on extension would lose. Checked by
  // extension rather than by name: the names are the SDK's and change.
  final wasm = Directory(sdkDir)
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.wasm'))
      .toList();
  if (wasm.isEmpty) {
    problems.add('no .wasm assets under "$sdkDir" — the SDK loads them by '
        'path, so a payload without them fails at first use, not at load');
  }

  final vendor = Directory('$sdkDir${sep}vendor${sep}ripgrep');
  if (!vendor.existsSync()) {
    problems.add(
      'no vendored ripgrep tree at "${vendor.path}" — either it was not '
      'copied, or the SDK moved it, in which case the bundler has silently '
      'stopped pruning too',
    );
    return result();
  }

  triples.addAll(vendor
      .listSync()
      .whereType<Directory>()
      .map((d) => d.path.split(sep).last));

  if (expectedTriple == null) {
    if (triples.isEmpty) {
      problems.add('the vendored ripgrep tree at "${vendor.path}" is empty');
    }
  } else if (triples.length != 1 || triples.single != expectedTriple) {
    // Both halves matter and for different reasons: a payload missing this
    // host's triple cannot search at all, and one carrying the other four is
    // ~53 MB of bytes that cannot execute on the machine it shipped to.
    problems.add(
      'the vendored ripgrep tree should hold exactly "$expectedTriple" and '
      'holds ${triples.isEmpty ? "nothing" : '"${(triples..sort()).join('", "')}"'}',
    );
  }

  // The bit, not the file: a native binary that arrived without `+x` fails at
  // a depth no directory listing reveals, which is the whole reason the
  // bundler re-applies it.
  if (!Platform.isWindows) {
    for (final triple in triples) {
      final dir = Directory('${vendor.path}$sep$triple');
      final executables = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.statSync().mode & 0x49 != 0);
      if (executables.isEmpty) {
        problems.add(
          'nothing in "${dir.path}" is executable — the ripgrep binary lost '
          'its mode on the way into the payload',
        );
      }
    }
  }

  return result();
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
