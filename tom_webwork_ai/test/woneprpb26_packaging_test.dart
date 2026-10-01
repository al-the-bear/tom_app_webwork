/// woneprpb26 — how the standalone Node server is shipped
/// (`spec_ai_integration` §2.3, "Packaging").
///
/// Three decisions are under test here, and each is testable in a different
/// way, which is why they are one file rather than three:
///
///  1. **Node is a prerequisite the user supplies, not something the app
///     bundles.** The consequence that matters is behavioural: a machine
///     without Node must reach the §8 gate, not an error and not a prompt.
///     That is asserted directly, by pointing the transport at an interpreter
///     that does not exist.
///  2. **`node_modules` ships expanded and host-pruned**, produced at build
///     time rather than on first run. Asserted through the bundler: given a
///     source tree it produces a payload the transport can resolve, and it
///     drops every platform's Claude Code CLI that cannot execute here.
///  3. **The packaged layout is `<app-executable-dir>/ai/`.** Asserted by
///     laying out a real directory and resolving against it — which is why
///     resolution takes the executable directory as a parameter instead of
///     reading `Platform.resolvedExecutable`, a value a test cannot move.
///
/// The first three groups run no Node. That is deliberate: a test that needs
/// the very prerequisite whose absence it is characterising can only ever be
/// skipped on the machines where the answer matters most.
///
/// The last group is the exception, and it is the one that closes the todo's
/// "works on a machine that never ran `npm install`". Everything above it
/// asserts that the payload has the right *shape*; a payload can have the right
/// shape and still not run, because copying a tree is not the identity function
/// — symlinks are resolved, executable bits are set by hand, and a native
/// Claude Code CLI that lost its `+x` fails at a depth no file listing
/// reveals. So it
/// bundles the real tree into a directory `npm` has never seen and starts a
/// server out of it. It needs Node, and skips without one, which is the correct
/// trade here: the property under test is about the *payload*, and there is no
/// way to observe a payload running without something to run it.
///
/// **Deadline.** the packaged-payload tests start the **real** Node server, and one of them allows it 90s — which under the harness's 30s default was a bound that could never fire (`woneprpc25`).
@Timeout(Duration(seconds: 180))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart'
    show WebworkAiTransportErrorKind, WebworkAiTransportException;
import 'package:tom_webwork_ai/tom_webwork_ai.dart';

import 'support/node_runtime.dart';

/// Set where the end-to-end payload group must **run** rather than skip.
///
/// A release machine sets it. Locally it is unset, so a developer who has not
/// run `npm ci` in `tom_webwork_ai/node` still gets a clean skip rather than a
/// failure about a tree they never asked for.
const _requirePayloadVar = 'WEBWORK_REQUIRE_PAYLOAD';

final bool _payloadRequired =
    (Platform.environment[_requirePayloadVar] ?? '').isNotEmpty;

/// The platform this host keeps, so a test can look for the CLI that survived
/// pruning rather than guessing which one did.
final String _hostPlatform = webworkHostAgentSdkPlatform ?? 'linux-x64';

/// Every platform the Agent SDK ships a CLI package for (0.3.286).
const _allPlatforms = [
  'darwin-arm64',
  'darwin-x64',
  'linux-arm64',
  'linux-arm64-musl',
  'linux-x64',
  'linux-x64-musl',
  'win32-arm64',
  'win32-x64',
];

/// A platform that is certainly not this host's.
final String _foreignPlatform = _hostPlatform == 'win32-x64'
    ? 'darwin-arm64'
    : 'win32-x64';

/// The CLI binary's name inside a platform package.
String _cliName(String platform) =>
    platform.startsWith('win32-') ? 'claude.exe' : 'claude';

/// Writes an executable CLI stand-in for [platform] under [scope].
void _writeCli(String scope, String platform) {
  final dir = '$scope${_sep}claude-agent-sdk-$platform';
  Directory(dir).createSync(recursive: true);
  final cli = File('$dir$_sep${_cliName(platform)}')
    ..writeAsStringSync('#!/bin/sh');
  if (!Platform.isWindows) {
    Process.runSync('chmod', ['+x', cli.path], runInShell: false);
  }
}

/// A path that cannot resolve to an executable on any platform.
const _absentNode = '/nonexistent/webwork/node-that-is-not-installed';

Directory _tempDir(String prefix) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

/// The repository's own `node/` folder, or null when it cannot be found.
Directory? _sourceNodeDir() {
  final sep = Platform.pathSeparator;
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    final candidate = Directory('${dir.path}${sep}node');
    if (File('${candidate.path}${sep}webwork_ai_server.js').existsSync()) {
      return candidate;
    }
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

/// The platform separator, named once because the payload layout is six
/// segments deep and the noise otherwise buries what each path is for.
final String _sep = Platform.pathSeparator;

/// A payload holding everything `verifyWebworkAiPayload` asks for.
///
/// A fixture rather than a real bundle, because the point of most of these
/// tests is to remove exactly one piece and see exactly one problem — and a
/// quarter-gigabyte tree of somebody else's files cannot be taken apart that
/// precisely. The real tree answers the one question the fixture cannot (does
/// the checker agree with the *bundler*), in WONEPRPC91-8.
String _fixturePayload({
  required String platform,
  List<String> extraPlatforms = const [],
}) {
  final root = _tempDir('webwork_ai_fixture').path;

  File('$root${_sep}webwork_ai_server.js').writeAsStringSync('// server');
  File('$root${_sep}package.json').writeAsStringSync('{"name":"fixture"}');

  final modules = '$root${_sep}node_modules';
  final scope = '$modules$_sep@anthropic-ai';
  final sdk = '$scope${_sep}claude-agent-sdk';
  Directory(sdk).createSync(recursive: true);
  File('$sdk${_sep}package.json').writeAsStringSync(
    jsonEncode({
      'name': '@anthropic-ai/claude-agent-sdk',
      'main': 'sdk.mjs',
      'peerDependencies': {'@anthropic-ai/sdk': '>=0.93.0', 'zod': '^4.0.0'},
    }),
  );
  File('$sdk${_sep}sdk.mjs').writeAsStringSync('// the importable half');

  for (final peer in ['$scope${_sep}sdk', '$modules${_sep}zod']) {
    Directory(peer).createSync(recursive: true);
    File('$peer${_sep}package.json').writeAsStringSync('{}');
  }

  for (final name in [platform, ...extraPlatforms]) {
    _writeCli(scope, name);
  }
  return root;
}

void main() {
  group('no Node on this machine — the §8 gate, not an error', () {
    test('probe answers false rather than throwing', () async {
      final script = _tempDir('webwork_ai_script');
      File(
        '${script.path}${Platform.pathSeparator}webwork_ai_server.js',
      ).writeAsStringSync('// present, but there is nothing to run it with');

      final transport = StandaloneNodeAiTransport(
        nodeExecutable: _absentNode,
        serverScript:
            '${script.path}${Platform.pathSeparator}webwork_ai_server.js',
      );
      addTearDown(transport.close);

      // The question "is AI available?" must be answerable on a machine that
      // cannot answer it in the affirmative.
      expect(await transport.probe(), isFalse);
    });

    test('the selector leaves the gate shut and never throws', () async {
      final script = _tempDir('webwork_ai_script');
      File(
        '${script.path}${Platform.pathSeparator}webwork_ai_server.js',
      ).writeAsStringSync('// present');

      final selector = WebworkAiTransportSelector([
        StandaloneNodeAiTransport(
          nodeExecutable: _absentNode,
          serverScript:
              '${script.path}${Platform.pathSeparator}webwork_ai_server.js',
        ),
      ]);
      addTearDown(selector.dispose);

      await selector.initialize();

      expect(selector.isAvailable, isFalse);
      expect(selector.active, isNull);
      // The provider is the thing the editor asks, so assert the gate where
      // the editor reads it and not only where the selector holds it.
      expect(
        AnthropicWebworkAiProvider(selector: selector).isAvailable,
        isFalse,
      );
    });

    test('the child process is never started', () async {
      final script = _tempDir('webwork_ai_script');
      File(
        '${script.path}${Platform.pathSeparator}webwork_ai_server.js',
      ).writeAsStringSync('// present');

      final transport = StandaloneNodeAiTransport(
        nodeExecutable: _absentNode,
        serverScript:
            '${script.path}${Platform.pathSeparator}webwork_ai_server.js',
        // A short timeout so a regression that *does* spawn something fails
        // fast rather than hanging the suite for twenty seconds.
        startupTimeout: const Duration(seconds: 2),
      );
      addTearDown(transport.close);

      expect(await transport.probe(), isFalse);
      expect(transport.isConnected, isFalse);
    });

    test('the notice names the remedy, not just the symptom', () async {
      final script = _tempDir('webwork_ai_script');
      File(
        '${script.path}${Platform.pathSeparator}webwork_ai_server.js',
      ).writeAsStringSync('// present');

      final selector = WebworkAiTransportSelector([
        StandaloneNodeAiTransport(
          nodeExecutable: _absentNode,
          serverScript:
              '${script.path}${Platform.pathSeparator}webwork_ai_server.js',
        ),
      ]);
      final notices = <WebworkAiNotice>[];
      selector.notices.listen(notices.add);
      addTearDown(selector.dispose);

      await selector.initialize();
      await pumpEventQueue();

      expect(notices, hasLength(1));
      final reported = notices.single.perTransport['standalone-node'];
      // "Not reachable" is true of a missing runtime, a missing script and a
      // stopped editor alike, and is actionable for none of them. Node is the
      // user's to supply, so the message has to say so.
      expect(reported, isNot('not reachable'));
      expect(reported, contains('Node.js'));
      expect(reported, contains('$requiredNodeMajorVersion'));
    });

    test(
      'a missing script is a different sentence from a missing runtime',
      () async {
        // The script ships with the app and the runtime does not, so their
        // absences have different causes and different remedies. Collapsing them
        // into one message would tell a user to install Node when the actual
        // fault is a broken build.
        final transport = StandaloneNodeAiTransport(
          serverScript:
              '${_tempDir('webwork_ai_missing').path}'
              '${Platform.pathSeparator}absent.js',
        );
        addTearDown(transport.close);

        expect(await transport.probe(), isFalse);
        expect(transport.unavailableReason, contains('was not found'));
        expect(transport.unavailableReason, contains(standaloneScriptEnvVar));
        expect(transport.unavailableReason, isNot(contains('Node.js')));
        // And the remedy that applies in a shipped app comes first. Telling its
        // user to point an environment variable at a script the build never
        // produced is advice only a developer can act on, and this is the one
        // failure of the three that is the packager's fault.
        expect(transport.unavailableReason, contains('package_app.dart'));
      },
    );

    test(
      'connect, if called anyway, is a typed unreachable — not a crash',
      () async {
        final script = _tempDir('webwork_ai_script');
        File(
          '${script.path}${Platform.pathSeparator}webwork_ai_server.js',
        ).writeAsStringSync('// present');

        final transport = StandaloneNodeAiTransport(
          nodeExecutable: _absentNode,
          serverScript:
              '${script.path}${Platform.pathSeparator}webwork_ai_server.js',
        );
        addTearDown(transport.close);

        await expectLater(
          transport.connect(),
          throwsA(
            isA<WebworkAiTransportException>()
                .having(
                  (e) => e.kind,
                  'kind',
                  WebworkAiTransportErrorKind.unreachable,
                )
                .having((e) => e.message, 'message', contains('Node')),
          ),
        );
      },
    );
  });

  group('the packaged layout', () {
    test('resolves the payload folder beside the app executable', () {
      final exeDir = _tempDir('webwork_app_exe');
      final sep = Platform.pathSeparator;
      final payload = Directory('${exeDir.path}$sep$webworkAiServerPayloadDir')
        ..createSync();
      final script = File('${payload.path}$sep$webworkAiServerScriptName')
        ..writeAsStringSync('// shipped');

      expect(resolveServerScriptFor(executableDir: exeDir.path), script.path);
    });

    test('accepts a flattened layout with the script beside the binary', () {
      final exeDir = _tempDir('webwork_app_exe');
      final sep = Platform.pathSeparator;
      final script = File('${exeDir.path}$sep$webworkAiServerScriptName')
        ..writeAsStringSync('// shipped, flat');

      expect(resolveServerScriptFor(executableDir: exeDir.path), script.path);
    });

    test('the packaged payload outranks any source checkout', () {
      // A developer runs the built app from inside the repository often enough
      // that this ordering is load-bearing: the shipped payload is the one the
      // build verified, and a working tree above it on disk is not.
      final exeDir = _tempDir('webwork_app_exe');
      final sep = Platform.pathSeparator;
      Directory('${exeDir.path}$sep$webworkAiServerPayloadDir').createSync();
      File(
        '${exeDir.path}$sep$webworkAiServerPayloadDir'
        '$sep$webworkAiServerScriptName',
      ).writeAsStringSync('// shipped');

      final candidates = webworkAiServerScriptCandidates(
        executableDir: exeDir.path,
      );
      expect(
        candidates.first,
        '${exeDir.path}$sep$webworkAiServerPayloadDir$sep$webworkAiServerScriptName',
      );
      expect(candidates[1], '${exeDir.path}$sep$webworkAiServerScriptName');
      // Whatever the source candidates are on this machine, they come after.
      expect(candidates.length, greaterThanOrEqualTo(2));
    });

    test('names a concrete location when nothing is installed', () {
      // An empty string here would produce "the script was not found at ''",
      // which tells a user nothing about where to put it.
      final exeDir = _tempDir('webwork_app_exe');
      final resolved = resolveServerScriptFor(executableDir: exeDir.path);
      expect(resolved, isNotEmpty);
      expect(resolved, contains(webworkAiServerScriptName));
    });
  });

  group('the CLI platform', () {
    test('maps the platforms the SDK ships a CLI for', () {
      expect(
        webworkAgentSdkPlatformFor(operatingSystem: 'macos', isArm64: true),
        'darwin-arm64',
      );
      expect(
        webworkAgentSdkPlatformFor(operatingSystem: 'macos', isArm64: false),
        'darwin-x64',
      );
      expect(
        webworkAgentSdkPlatformFor(operatingSystem: 'linux', isArm64: true),
        'linux-arm64',
      );
      expect(
        webworkAgentSdkPlatformFor(operatingSystem: 'linux', isArm64: false),
        'linux-x64',
      );
      expect(
        webworkAgentSdkPlatformFor(operatingSystem: 'windows', isArm64: true),
        'win32-arm64',
      );
      expect(
        webworkAgentSdkPlatformFor(operatingSystem: 'windows', isArm64: false),
        'win32-x64',
      );
    });

    test('an unsupported platform yields null rather than a guess', () {
      // Pruning on a guess would leave a payload with no usable binary at all,
      // which is strictly worse than shipping every platform.
      expect(
        webworkAgentSdkPlatformFor(operatingSystem: 'android', isArm64: true),
        isNull,
      );
    });

    test('this host has a platform', () {
      // Every platform `tom_webwork_app` scaffolds (macOS, Linux, Windows) is
      // one the SDK ships a CLI for; if that stops being true the payload
      // silently stops being pruned, so it is asserted rather than assumed.
      expect(webworkHostAgentSdkPlatform, isNotNull);
    });
  });

  group('the bundler', () {
    test('refuses a source folder that is not one', () async {
      await expectLater(
        bundleWebworkAiServer(
          nodeSourceDir: '${_tempDir('webwork_absent').path}/nope',
          destination: _tempDir('webwork_dest').path,
          runInstall: false,
        ),
        throwsA(isA<WebworkAiBundleException>()),
      );
    });

    test('refuses a source folder with no installed tree', () async {
      final source = _tempDir('webwork_ai_src');
      File(
        '${source.path}${Platform.pathSeparator}webwork_ai_server.js',
      ).writeAsStringSync('// present');
      File(
        '${source.path}${Platform.pathSeparator}package.json',
      ).writeAsStringSync('{}');

      await expectLater(
        bundleWebworkAiServer(
          nodeSourceDir: source.path,
          destination: _tempDir('webwork_dest').path,
          runInstall: false,
        ),
        throwsA(
          isA<WebworkAiBundleException>().having(
            (e) => e.message,
            'message',
            contains('package-lock.json'),
          ),
        ),
      );
    });

    test('produces a payload the transport resolves, and prunes foreign '
        'platforms', () async {
      final source = _tempDir('webwork_ai_src');
      final sep = Platform.pathSeparator;
      File(
        '${source.path}${sep}webwork_ai_server.js',
      ).writeAsStringSync('// the server');
      File('${source.path}${sep}package.json').writeAsStringSync('{}');
      // Not copied: a build input, not a runtime one.
      File('${source.path}${sep}package-lock.json').writeAsStringSync('{}');

      final scope = '${source.path}${sep}node_modules$sep@anthropic-ai';
      for (final platform in _allPlatforms) {
        _writeCli(scope, platform);
      }
      Directory('$scope${sep}claude-agent-sdk').createSync(recursive: true);
      File(
        '$scope${sep}claude-agent-sdk${sep}sdk.mjs',
      ).writeAsStringSync('export {};');

      final dest = _tempDir('webwork_ai_payload');
      final report = await bundleWebworkAiServer(
        nodeSourceDir: source.path,
        destination: '${dest.path}${sep}ai',
        runInstall: false,
      );

      // The three things the server needs, and only those.
      expect(
        File('${dest.path}${sep}ai${sep}webwork_ai_server.js').existsSync(),
        isTrue,
      );
      expect(
        File('${dest.path}${sep}ai${sep}package.json').existsSync(),
        isTrue,
      );
      expect(
        File(
          '${dest.path}${sep}ai${sep}node_modules$sep@anthropic-ai'
          '${sep}claude-agent-sdk${sep}sdk.mjs',
        ).existsSync(),
        isTrue,
      );
      expect(
        File('${dest.path}${sep}ai${sep}package-lock.json').existsSync(),
        isFalse,
        reason:
            'the lockfile reproduces the tree; it is not part of running it',
      );

      // Only this host's CLI survives — on Linux with its libc twin, which
      // the SDK chooses between at run time.
      final keptNames = {
        'claude-agent-sdk-$_hostPlatform',
        if (_hostPlatform.startsWith('linux-'))
          'claude-agent-sdk-$_hostPlatform-musl',
      };
      final kept =
          Directory(
                '${dest.path}${sep}ai${sep}node_modules'
                '$sep@anthropic-ai',
              )
              .listSync()
              .map((e) => e.path.split(sep).last)
              .where((n) => n.startsWith('claude-agent-sdk-'))
              .toSet();
      expect(kept, keptNames);
      expect(report.keptPlatform, webworkHostAgentSdkPlatform);
      expect(
        report.prunedPlatforms,
        hasLength(_allPlatforms.length - keptNames.length),
      );

      // And the whole point: an app whose executable sits beside this payload
      // finds the server without an environment variable and without npm.
      expect(
        resolveServerScriptFor(executableDir: dest.path),
        '${dest.path}${sep}ai${sep}webwork_ai_server.js',
      );
    });

    test(
      'WONEPRPC89-1: the executable bit survives the copy, which is the one '
      'step done by hand',
      () async {
        // The OUTCOME, not the mechanism. A CLI binary that arrives without
        // its executable bit fails at a depth no file listing reveals, because
        // the tree looks complete — and until now nothing checked it.
        //
        // Two things deliver the bit: `copySync` preserves the mode (measured on
        // macOS and Linux, contradicting the comment that used to stand in
        // `_copyTree`), and `_copyTree` re-applies it anyway. So disabling the
        // `chmod` does **not** fail this test, and that is correct rather than a
        // gap: the property a payload needs is that the binary is executable,
        // not which of the two put the bit there. Asserting the mechanism would
        // pin an implementation detail and fail the day the redundant guard was
        // removed for being redundant.
        //
        // Skipped on Windows because there is no bit there: an executable is
        // identified by extension, `_copyTree` deliberately does not call
        // `chmod`, and asserting a POSIX mode would be asserting the test's own
        // assumption rather than the product's behaviour.
        final source = _tempDir('webwork_ai_exec_src');
        final sep = Platform.pathSeparator;
        File(
          '${source.path}${sep}webwork_ai_server.js',
        ).writeAsStringSync('// the server');
        File('${source.path}${sep}package.json').writeAsStringSync('{}');

        final vendor = Directory(
          '${source.path}${sep}node_modules$sep@anthropic-ai'
          '${sep}claude-agent-sdk-$_hostPlatform',
        )..createSync(recursive: true);
        final binary = File('${vendor.path}$sep${_cliName(_hostPlatform)}')
          ..writeAsStringSync('#!/bin/sh\nexit 0\n');
        Process.runSync('chmod', ['+x', binary.path]);
        // The precondition, asserted rather than assumed: a source binary that
        // was never executable would make the copy's missing bit unremarkable.
        expect(
          binary.statSync().mode & 0x49,
          isNot(0),
          reason: 'the fixture itself must be executable',
        );

        // A plain file beside it, so the test also shows the bit is not applied
        // to everything indiscriminately.
        final plain = File('${vendor.path}${sep}notes.txt')
          ..writeAsStringSync('not a program');

        final dest = _tempDir('webwork_ai_exec_payload');
        await bundleWebworkAiServer(
          nodeSourceDir: source.path,
          destination: '${dest.path}${sep}ai',
          runInstall: false,
        );

        final copiedBinary = File(
          '${dest.path}${sep}ai${sep}node_modules'
          '$sep@anthropic-ai${sep}claude-agent-sdk-$_hostPlatform'
          '$sep${_cliName(_hostPlatform)}',
        );
        expect(
          copiedBinary.existsSync(),
          isTrue,
          reason:
              'the host platform is the one kept, so its CLI must be '
              'in the payload',
        );
        expect(
          copiedBinary.statSync().mode & 0x49,
          isNot(0),
          reason:
              'THE POINT: the CLI arrived without its executable bit, so '
              'the payload looks complete and the SDK has nothing it can '
              'spawn',
        );

        final copiedPlain = File(
          '${dest.path}${sep}ai${sep}node_modules'
          '$sep@anthropic-ai${sep}claude-agent-sdk-$_hostPlatform'
          '${sep}notes.txt',
        );
        expect(copiedPlain.existsSync(), isTrue);
        expect(
          copiedPlain.statSync().mode & 0x49,
          0,
          reason:
              'the bit is carried from the source, not applied to every '
              'file in the tree',
        );
        expect(plain.statSync().mode & 0x49, 0);
      },
      skip: Platform.isWindows
          ? 'Windows identifies an executable by extension and `_copyTree` '
                'deliberately applies no mode there'
          : null,
    );

    test('replaces a stale payload rather than merging into it', () async {
      final source = _tempDir('webwork_ai_src');
      final sep = Platform.pathSeparator;
      File('${source.path}${sep}webwork_ai_server.js').writeAsStringSync('v2');
      File('${source.path}${sep}package.json').writeAsStringSync('{}');
      Directory('${source.path}${sep}node_modules').createSync();
      File(
        '${source.path}${sep}node_modules${sep}keep.js',
      ).writeAsStringSync('v2');

      final dest = _tempDir('webwork_ai_payload');
      final payload = Directory('${dest.path}${sep}ai')..createSync();
      // A file from an older SDK that no longer exists upstream. Merging would
      // leave it in the shipped payload, where it can be imported.
      File('${payload.path}${sep}node_modules${sep}gone.js')
        ..createSync(recursive: true)
        ..writeAsStringSync('v1');

      await bundleWebworkAiServer(
        nodeSourceDir: source.path,
        destination: payload.path,
        runInstall: false,
      );

      expect(
        File('${payload.path}${sep}node_modules${sep}gone.js').existsSync(),
        isFalse,
      );
      expect(
        File('${payload.path}${sep}node_modules${sep}keep.js').existsSync(),
        isTrue,
      );
    });

    test(
      'bundles the real node/ tree when it is installed',
      () async {
        // The proof that the *shipped* payload works, as opposed to a fixture.
        // Skipped rather than failed when the tree is absent: `npm ci` needs a
        // network, and a test that needs a network is testing the network.
        final source = _sourceNodeDir();
        if (source == null) {
          markTestSkipped('the node/ source folder was not found');
          return;
        }
        final sep = Platform.pathSeparator;
        if (!Directory('${source.path}${sep}node_modules').existsSync()) {
          markTestSkipped('run `npm ci` in ${source.path} to exercise this');
          return;
        }

        final dest = _tempDir('webwork_ai_real');
        final report = await bundleWebworkAiServer(
          nodeSourceDir: source.path,
          destination: '${dest.path}${sep}ai',
          runInstall: false,
        );

        // The SDK's own entry point and the native CLI it spawns as a
        // grandchild — the two whose presence proves the expanded payload is the
        // right shape.
        final scope = '${dest.path}${sep}ai${sep}node_modules$sep@anthropic-ai';
        expect(
          File('$scope${sep}claude-agent-sdk${sep}sdk.mjs').existsSync(),
          isTrue,
        );
        expect(
          File(
            '$scope${sep}claude-agent-sdk-$webworkHostAgentSdkPlatform'
            '$sep${_cliName(webworkHostAgentSdkPlatform!)}',
          ).existsSync(),
          isTrue,
          reason: 'the payload must carry a CLI this host can execute',
        );

        // Pruned to one platform, by a margin that matters. Measured on
        // macOS/arm64 with Agent SDK 0.3.286: 246.1 MiB, of which the native CLI
        // is ~216 MiB. A second platform's CLI would add another ~220 MiB, so
        // the ceiling sits above one platform and below two — it catches
        // "pruning stopped working", and is not a budget for the payload.
        expect(report.byteCount, lessThan(400 * 1024 * 1024));

        expect(
          resolveServerScriptFor(executableDir: dest.path),
          '${dest.path}${sep}ai${sep}webwork_ai_server.js',
        );
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });

  group('the release verification', () {
    // woneprpc91. The bundler produces a correct payload and nothing forces
    // anyone to call it: a plain `flutter build` succeeds and ships an app
    // whose AI is permanently off. Because a missing payload is a closed §8
    // gate — identical, from the outside, to a machine with no Node — build
    // time is the only moment that is detectable.

    test('WONEPRPC91-1: a plain flutter build output fails, naming the step '
        'that was skipped [0922]', () {
      // The exact shape `flutter build macos` leaves: an executable directory
      // with the app in it and no `ai/` beside it.
      final exeDir = _tempDir('webwork_plain_build');
      File(
        '${exeDir.path}${Platform.pathSeparator}webwork',
      ).writeAsStringSync('binary');

      final result = verifyWebworkAiPayload(
        payloadDir: '${exeDir.path}${Platform.pathSeparator}ai',
      );

      expect(result.ok, isFalse);
      expect(
        result.problems,
        hasLength(1),
        reason: 'one fault, reported once — not the same absence six times',
      );
      expect(result.problems.single, contains('package_app.dart'));
    });

    test('WONEPRPC91-2: a complete payload verifies [0922]', () {
      // The anti-vacuity half. A check nobody has seen pass is a check that
      // might be failing for a reason that has nothing to do with the payload.
      final payload = _fixturePayload(platform: _hostPlatform);

      final result = verifyWebworkAiPayloadFor(
        payloadDir: payload,
        expectedPlatform: _hostPlatform,
      );

      expect(result.problems, isEmpty, reason: result.toString());
      expect(result.ok, isTrue);
      expect(result.cliPlatforms, [_hostPlatform]);
    });

    test('WONEPRPC91-3: every piece the SDK cannot be bundled without is '
        'checked [0922]', () {
      // One removal at a time, from a payload that verifies — so a green here
      // is evidence about *that* piece rather than about the fixture.
      final sep = Platform.pathSeparator;
      final scope = 'node_modules$sep@anthropic-ai';
      final sdk = '$scope${sep}claude-agent-sdk';
      final cli = '$sdk-$_hostPlatform';
      final removals = <String, String>{
        'webwork_ai_server.js': 'the server script',
        'package.json': "the server's manifest",
        '$sdk${sep}sdk.mjs': "the Agent SDK's entry point",
        'node_modules${sep}zod': 'peer "zod"',
        '$scope${sep}sdk': 'peer "@anthropic-ai/sdk"',
        '$cli$sep${_cliName(_hostPlatform)}': 'the Claude Code CLI for',
        cli: 'no Claude Code CLI package',
        sdk: 'Agent SDK is missing',
      };

      for (final entry in removals.entries) {
        final payload = _fixturePayload(platform: _hostPlatform);
        final victim = '$payload$sep${entry.key}';
        final type = FileSystemEntity.typeSync(victim);
        expect(
          type,
          isNot(FileSystemEntityType.notFound),
          reason:
              'the fixture must contain "${entry.key}" for its removal '
              'to mean anything',
        );
        if (type == FileSystemEntityType.directory) {
          Directory(victim).deleteSync(recursive: true);
        } else {
          File(victim).deleteSync();
        }

        final result = verifyWebworkAiPayloadFor(
          payloadDir: payload,
          expectedPlatform: _hostPlatform,
        );
        expect(result.ok, isFalse, reason: 'removing ${entry.key} was ignored');
        expect(
          result.problems.join(' | '),
          contains(entry.value),
          reason: 'removing ${entry.key} was reported as something else',
        );
      }
    });

    test('WONEPRPC91-4: a zero-length file is a problem, not a presence '
        '[0922]', () {
      // What an interrupted copy leaves behind, and what passes every
      // existence check ever written.
      final payload = _fixturePayload(platform: _hostPlatform);
      File(
        '$payload${Platform.pathSeparator}webwork_ai_server.js',
      ).writeAsStringSync('');

      final result = verifyWebworkAiPayloadFor(
        payloadDir: payload,
        expectedPlatform: _hostPlatform,
      );

      expect(result.ok, isFalse);
      expect(result.problems.join(' | '), contains('empty'));
    });

    test('WONEPRPC91-5: an unpruned tree fails as loudly as a missing one '
        '[0922]', () {
      // Both directions of the same check. Missing this host's CLI means the
      // SDK has nothing to spawn; carrying another platform's means ~225 MB
      // of bytes that cannot execute on the machine they shipped to.
      final unpruned = _fixturePayload(
        platform: _hostPlatform,
        extraPlatforms: [_foreignPlatform],
      );
      final tooMany = verifyWebworkAiPayloadFor(
        payloadDir: unpruned,
        expectedPlatform: _hostPlatform,
      );
      expect(tooMany.ok, isFalse);
      expect(tooMany.problems.join(' | '), contains(_foreignPlatform));

      final wrongOne = _fixturePayload(platform: _foreignPlatform);
      final missing = verifyWebworkAiPayloadFor(
        payloadDir: wrongOne,
        expectedPlatform: _hostPlatform,
      );
      expect(missing.ok, isFalse);
      expect(missing.problems.join(' | '), contains(_hostPlatform));
    });

    test('WONEPRPC91-6: a host the SDK ships nothing for expects any CLI, but '
        'not none [0922]', () {
      // The bundler keeps every platform when it cannot name one to keep, so
      // the expectation follows it. It is not a way to switch the check off.
      final many = _fixturePayload(
        platform: 'linux-x64',
        extraPlatforms: const ['darwin-arm64'],
      );
      expect(
        verifyWebworkAiPayloadFor(payloadDir: many, expectedPlatform: null).ok,
        isTrue,
      );

      final none = _fixturePayload(platform: 'linux-x64');
      Directory(
        '$none${_sep}node_modules$_sep@anthropic-ai'
        '${_sep}claude-agent-sdk-linux-x64',
      ).deleteSync(recursive: true);
      final empty = verifyWebworkAiPayloadFor(
        payloadDir: none,
        expectedPlatform: null,
      );
      expect(empty.ok, isFalse);
      expect(empty.problems.join(' | '), contains('no Claude Code CLI'));
    });

    test('WONEPRPD163-1: on Linux both libc builds of the host CLI are kept, '
        'and nothing else is [1001]', () {
      // The SDK picks between `linux-x64` and `linux-x64-musl` at run time by
      // the host's libc, so pruning one of the two would ship a payload that
      // works on half the Linux machines it reaches.
      final both = _fixturePayload(
        platform: 'linux-x64',
        extraPlatforms: const ['linux-x64-musl'],
      );
      final ok = verifyWebworkAiPayloadFor(
        payloadDir: both,
        expectedPlatform: 'linux-x64',
      );
      expect(ok.problems, isEmpty, reason: ok.toString());
      expect(ok.cliPlatforms, ['linux-x64', 'linux-x64-musl']);

      final other = _fixturePayload(
        platform: 'linux-x64',
        extraPlatforms: const ['linux-arm64-musl'],
      );
      final refused = verifyWebworkAiPayloadFor(
        payloadDir: other,
        expectedPlatform: 'linux-x64',
      );
      expect(refused.ok, isFalse);
      expect(refused.problems.join(' | '), contains('linux-arm64-musl'));
    });

    test('WONEPRPC91-7: a CLI that lost its mode is caught, which no file '
        'listing would show [0922]', () {
      final payload = _fixturePayload(platform: _hostPlatform);
      final cli =
          '$payload${_sep}node_modules$_sep@anthropic-ai'
          '${_sep}claude-agent-sdk-$_hostPlatform'
          '$_sep${_cliName(_hostPlatform)}';
      expect(File(cli).existsSync(), isTrue);
      Process.runSync('chmod', ['-x', cli], runInShell: false);

      final result = verifyWebworkAiPayloadFor(
        payloadDir: payload,
        expectedPlatform: _hostPlatform,
      );

      expect(result.ok, isFalse);
      expect(result.problems.join(' | '), contains('executable'));
    }, skip: Platform.isWindows ? 'mode bits are a POSIX notion' : null);

    test(
      'WONEPRPC91-8: a real bundler output verifies [0922]',
      () async {
        // The other direction of the todo: fails on a plain build, PASSES on a
        // package_app.dart output. The fixture cannot prove this — it asserts
        // that the checker agrees with itself. Only the real SDK tree can say
        // that the checker agrees with the *bundler*.
        final source = _sourceNodeDir();
        final installed =
            source != null &&
            Directory('${source.path}${_sep}node_modules').existsSync();
        if (!installed) {
          const missing =
              'tom_webwork_ai/node has no node_modules — run '
              '`npm ci --omit=dev` there';
          if (_payloadRequired) {
            fail(
              '$_requirePayloadVar is set, so this test may not skip — and '
              '$missing.',
            );
          }
          markTestSkipped(missing);
          return;
        }

        final dest = _tempDir('webwork_ai_verify');
        final payloadDir = '${dest.path}${_sep}ai';
        await bundleWebworkAiServer(
          nodeSourceDir: source.path,
          destination: payloadDir,
          runInstall: false,
        );

        final result = verifyWebworkAiPayload(payloadDir: payloadDir);
        expect(result.problems, isEmpty, reason: result.toString());
        expect(result.cliPlatforms, contains(webworkHostAgentSdkPlatform));
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });

  group('the shipped payload runs', () {
    final node = findNodeForTests();
    final source = _sourceNodeDir();
    final installed =
        source != null &&
        Directory(
          '${source.path}${Platform.pathSeparator}node_modules',
        ).existsSync();

    if (node == null || !installed) {
      final missing = node == null
          ? 'no Node >= $requiredNodeMajorVersion is on this machine'
          : 'tom_webwork_ai/node has no node_modules — run '
                '`npm ci --omit=dev` there';

      // Skipping is right for a developer who has not installed the tree, and
      // wrong as the permanent state of the only end-to-end proof. This flag
      // is what lets both be true: unset, the group skips; set, a missing
      // prerequisite is a **failure** naming which one.
      //
      // The check lives here rather than in the workflow because this is where
      // the condition is known. A job that grepped the reporter's output for a
      // `~` would be asserting a text format, and would go on passing the day
      // the reporter changed it.
      if (_payloadRequired) {
        test('WONEPRPC90: the payload prerequisites are REQUIRED in this '
            'environment [0922]', () {
          fail(
            '$_requirePayloadVar is set, so this group may not skip — and '
            '$missing.\n\n'
            'That variable exists for a release machine, where skipping is '
            'the failure: a regression in bundle_server.dart (a file the '
            'copy list forgets, a prune that removes the kept CLI) would '
            'otherwise land '
            'green, because the one group that would have caught it never '
            'ran. Install the prerequisites or unset the variable.',
          );
        });
        return;
      }

      test(
        'WONEPRPB26-PAYLOAD: skipped — needs Node >= 20 and `npm ci` in '
        'tom_webwork_ai/node [0810]',
        () {},
        skip: missing,
      );
      return;
    }

    test(
      'a payload npm never touched hosts a working server',
      () async {
        // The scenario in one directory: an app-executable folder produced by the
        // build step, on a machine with no source checkout, no `npm`, and no
        // network. If the transport comes ready out of *this* tree, then the
        // packaging decision holds — the install ran on the build machine and the
        // user's machine needs nothing but a Node.
        final sep = Platform.pathSeparator;
        final exeDir = _tempDir('webwork_packaged_app');
        final report = await bundleWebworkAiServer(
          nodeSourceDir: source.path,
          destination: '${exeDir.path}$sep$webworkAiServerPayloadDir',
          runInstall: false,
        );
        expect(report.keptPlatform, isNotNull);

        // Resolved the way the app resolves it, rather than by naming the file:
        // a payload in the right place that resolution does not find is the exact
        // failure the layout constant exists to prevent.
        final resolved = resolveServerScriptFor(executableDir: exeDir.path);
        expect(
          resolved,
          '${exeDir.path}$sep$webworkAiServerPayloadDir'
          '${sep}webwork_ai_server.js',
        );

        final transport = StandaloneNodeAiTransport(
          nodeExecutable: node,
          serverScript: resolved,
          // Syntactically plausible and certainly invalid. Starting is the
          // assertion; the model's opinion is woneprp8's business, not this
          // suite's, and asking for one would make packaging depend on a
          // credential.
          apiKey: 'sk-ant-invalid-key-for-a-packaging-test',
          startupTimeout: const Duration(seconds: 90),
          onStderr: (line) => printOnFailure('[payload] $line'),
        );
        addTearDown(transport.close);

        expect(await transport.probe(), isTrue);
        expect(transport.unavailableReason, isNull);

        await transport.connect();
        expect(
          transport.isConnected,
          isTrue,
          reason:
              'the bundled payload did not announce a port — the copy is '
              'shaped right but does not run',
        );

        // Reaching the SDK proves the *pruned* tree still resolves its imports,
        // and `remote` proves more: the 401 is announced by the native CLI, so
        // only a CLI that actually ran inside this payload can produce it. A
        // payload whose CLI cannot execute ends some other way.
        await expectLater(
          transport
              .complete(const WebworkAiCompletionRequest(prompt: 'ping'))
              .toList(),
          throwsA(
            isA<WebworkAiTransportException>().having(
              (e) => e.kind,
              'kind',
              WebworkAiTransportErrorKind.remote,
            ),
          ),
        );
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  });

  // ─── woneprpc82 ──────────────────────────────────────────────────────────
  group('the Node floor is declared once', () {
    test('WONEPRPC82-1: `engines.node` in the shipped package.json is the '
        'number `requiredNodeMajorVersion` carries', () {
      // The floor exists in two places by necessity, not by oversight. npm
      // needs it in `engines.node` to refuse an install; the probe needs it as
      // a Dart int to refuse a runtime, and it needs it on a path that must
      // work when the caller has pointed `WEBWORK_AI_SERVER_SCRIPT` at a bare
      // script with no `package.json` beside it — so reading the manifest at
      // probe time would have to fall back to a constant anyway, restoring the
      // duplication and hiding it. Duplicate-and-check is also what this
      // workspace already does for version stamps against `pubspec.yaml`.
      //
      // So the number is written twice and this is the thing that keeps the
      // two in step: bump the engine field for a newer SDK and the Dart floor
      // no longer silently stays behind.
      final manifest = File('node/package.json');
      expect(
        manifest.existsSync(),
        isTrue,
        reason:
            'the shipped manifest is the source of this requirement; '
            'without it this test asserts nothing',
      );

      final json = jsonDecode(manifest.readAsStringSync());
      expect(json, isA<Map<String, dynamic>>());
      final engines = (json as Map<String, dynamic>)['engines'];
      expect(
        engines,
        isA<Map<String, dynamic>>(),
        reason:
            'an `engines` block that has been removed would leave the '
            'Dart floor as the only statement of a requirement npm is no '
            'longer enforcing',
      );
      final declared = (engines as Map<String, dynamic>)['node'];
      expect(declared, isA<String>());

      final floor = _minimumMajor(declared as String);
      expect(
        floor,
        isNotNull,
        reason:
            'only a simple `>=N` range is understood here. '
            '`engines.node` is "$declared"; widen `_minimumMajor` '
            'deliberately, and decide what floor the probe should enforce, '
            'rather than letting it approximate one',
      );

      expect(
        floor,
        requiredNodeMajorVersion,
        reason:
            'the shipped server declares Node "$declared" and the probe '
            'enforces $requiredNodeMajorVersion. They are the same '
            'requirement and must be the same number',
      );
    });

    test('WONEPRPC82-2: the floor is not below what the Agent SDK itself '
        'requires', () {
      // The test above keeps two of OUR statements in step. Both of them are
      // a claim about a third thing — what the Agent SDK needs — and that
      // claim is hand-written. If the SDK raises its floor and ours stays put,
      // the probe accepts a Node the SDK rejects, which is the defect this
      // whole floor exists against, one level up and invisible.
      //
      // Read from `package-lock.json`, which is TRACKED, so this holds in a
      // fresh checkout with no `npm install`. `node_modules` is gitignored; a
      // guard that needed it would skip exactly where nobody has run npm,
      // which is where it would matter.
      final lock = File('node/package-lock.json');
      expect(
        lock.existsSync(),
        isTrue,
        reason:
            'the lockfile is the tracked record of what the SDK '
            'requires; without it this test asserts nothing',
      );

      final packages =
          (jsonDecode(lock.readAsStringSync())
                  as Map<String, dynamic>)['packages']
              as Map<String, dynamic>?;
      expect(packages, isNotNull);
      final sdk =
          packages!['node_modules/@anthropic-ai/claude-agent-sdk']
              as Map<String, dynamic>?;
      expect(
        sdk,
        isNotNull,
        reason:
            'the Agent SDK is the dependency whose runtime requirement '
            'the floor represents; if it has been renamed or removed, this '
            'test must be re-pointed rather than quietly pass',
      );

      final declared = (sdk!['engines'] as Map<String, dynamic>?)?['node'];
      expect(
        declared,
        isA<String>(),
        reason:
            'the SDK stopped declaring `engines.node`, so there is '
            'nothing left to compare against and the floor becomes a bare '
            'assertion — decide what to do rather than skip',
      );

      final sdkFloor = _minimumMajor(declared as String);
      expect(
        sdkFloor,
        isNotNull,
        reason:
            'the SDK declares Node "$declared", which `_minimumMajor` '
            'does not read; widen it deliberately',
      );

      // DIRECTIONAL, not equal. Stricter than the SDK is a deliberate and
      // safe position — it refuses some runtimes that would have worked, and
      // the cost is an upgrade the user can perform. Looser is the dangerous
      // direction: it admits a runtime the SDK will reject inside a child the
      // user cannot see. Today ours is 20 and the SDK's is 18, and this
      // asserts only that the gap never inverts.
      expect(
        requiredNodeMajorVersion,
        greaterThanOrEqualTo(sdkFloor!),
        reason:
            'the probe enforces Node $requiredNodeMajorVersion while '
            'the Agent SDK requires "$declared". A floor BELOW the SDK\'s '
            'admits a runtime the SDK rejects, and the failure resurfaces '
            'as the unreadable child error the floor was introduced to '
            'replace',
      );
    });
  });
}

/// The major version a simple `>=N[.M[.P]]` range admits, or null for any range
/// this deliberately refuses to interpret.
///
/// Narrow on purpose. A compound range (`^20 || ^22`, `>=20 <23`) has no single
/// floor a probe can enforce without someone choosing one, so it returns null
/// and the caller fails loudly instead of being handed a confident guess.
int? _minimumMajor(String range) {
  final match = RegExp(r'^>=\s*(\d+)(?:\.\d+)*$').firstMatch(range.trim());
  return match == null ? null : int.parse(match.group(1)!);
}
