/// The stages of Webwork's CI and what each does. The run around them — the
/// lock, the logs, the summary line — is `package:tom_build_base/ci.dart`'s.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_build_base/ci.dart';

import 'ci_workspace.dart';

/// The stages, in the order `:all` runs them. Cheap and broad first, so a run
/// that is going to be red says so early; the builds last, because they are
/// the slowest and depend on nothing the suites do.
const List<String> webworkCiStages = [
  'analyze',
  'test',
  'seams',
  'licences',
  'ui',
  'web',
  'mobile',
  'desktop',
  'package',
  'shared',
];

/// One-line descriptions, shared by `--help` and the README.
const Map<String, String> webworkCiStageDescriptions = {
  'analyze': 'pub get + analyze (infos fatal) in every package',
  'test': 'every package suite, strictly serial, one full log per package',
  'seams':
      'check_package_seams (incl. the Webwork -> Forge licence '
      'direction) and buildkit :unreferenced',
  'licences': 'the THIRD_PARTY, per-package licence, copyleft-lock and editor licence-path tests',
  'ui':
      'the golden suites and the UI flows (tags golden, ui-flow) on macOS; '
      'prints where the failure diffs and the screenshots are',
  'web': 'flutter build web --release in tom_webwork_web',
  'mobile':
      'the release builds of tom_webwork_mobile: iOS (macOS hosts, '
      'unsigned) and the Android APK',
  'desktop':
      "the host's release build of each desktop root (tom_webwork_app and "
      'Webforge, package_app.dart)',
  'package':
      'package_app.dart --verify in each desktop root, and the AI server '
      'install-then-run',
  'shared':
      'the suites of every package outside this repository that a Webwork '
      'package reaches by path dependency, one log per package',
  'all':
      'every stage above, in that order, continuing past a red '
      '(:ui only on macOS)',
};

/// The licence tests `:licences` runs, by package. Named, not searched for —
/// so each is checked to exist, and a rename turns the stage red instead of
/// quietly running fewer tests.
const Map<String, List<String>> webworkCiLicenceTests = {
  'tom_webwork_core': [
    'test/wonecodeprpd10_third_party_test.dart',
    'test/wonecodeprpb4_package_readme_test.dart',
    'test/kpass3_copyleft_locks_test.dart',
  ],
  'tom_webwork_build': ['test/third_party_test.dart'],
  'tom_webwork_app': ['test/woneqr49_editor_licence_path_test.dart'],
  'tom_webwork_webforge': ['test/woneqr49_editor_licence_path_test.dart'],
};

/// The desktop composition roots, each released by its own
/// `tool/package_app.dart`: the standalone application and Webforge.
const List<String> webworkCiDesktopRoots = [
  'tom_webwork_app',
  'tom_webwork_webforge',
];

/// Shared packages whose suite is not run by a plain `dart test` /
/// `flutter test`: the command, relative to the package. Checked to exist,
/// so a renamed script turns the step red instead of quietly running a
/// different suite. None today.
const Map<String, List<String>> webworkCiSharedRunners = {};

/// Shared packages `:shared` does not run, each with the reason it prints on
/// every run — a skip that names itself, never a silent omission.
const Map<String, String> webworkCiSharedSkips = {
  'tom_build_kit':
      'its integration tests rewrite this workspace itself (buildkit_master.yaml, '
      'the versioner files) and refuse to run unless the whole container is '
      'clean; Webwork uses one buildkit command, which :seams runs',
};

/// Why [packageDir] has no suite to run, or null when it has one: no `test/`
/// directory, or none of its `*_test.dart` files declares a `main` (upstream
/// packages ship empty placeholders, which `flutter test` refuses to compile).
String? webworkCiNoSuiteReason(String packageDir) {
  final test = Directory(p.join(packageDir, 'test'));
  if (!test.existsSync()) return 'no test/ directory';
  final files = [
    for (final e in test.listSync(recursive: true))
      if (e is File && e.path.endsWith('_test.dart')) e,
  ];
  if (files.isEmpty) return 'no *_test.dart under test/';
  final main = RegExp(r'\bmain\s*\(');
  if (files.every((f) => !main.hasMatch(f.readAsStringSync()))) {
    return 'none of its ${files.length} test file(s) declares a main — '
        'placeholders, not a suite';
  }
  return null;
}

/// Where `:ui` can run: its baselines are macOS rasterisation.
const String webworkCiUiHost = 'macos';

/// Whether `all` takes [stage] on [host] (default: this one): every stage,
/// except `:ui` off [webworkCiUiHost] — elsewhere every golden would skip
/// itself, and a stage that runs and skips everything is not a step of a full
/// run. Named on its own, `:ui` runs anywhere and reports the skip.
bool Function(String stage) webworkCiInAll({String? host}) {
  final onUiHost = (host ?? Platform.operatingSystem) == webworkCiUiHost;
  return (stage) => stage != 'ui' || onUiHost;
}

/// The run of [stages] for [workspace], its logs in
/// `tom_webwork_build/testlog/<timestamp>/`.
CiRun webworkCiRun({
  required WebworkCiWorkspace workspace,
  required StringSink console,
}) => CiRun(
  toolName: 'tom_webwork_build',
  repositoryRoot: workspace.repoRoot,
  lockPath: workspace.flutterLockPath(),
  logRoot: p.join(workspace.buildPackageDir, 'testlog'),
  stageDescriptions: webworkCiStageDescriptions,
  console: console,
  runStage: WebworkCiStages(workspace).run,
);

/// What each of [webworkCiStages] does, over [workspace].
class WebworkCiStages {
  WebworkCiStages(this.workspace);

  final WebworkCiWorkspace workspace;

  /// Runs [stage] as steps of [run].
  Future<void> run(CiRun run, String stage) async {
    final dart = run.dart;
    Future<void> step(
      String stage,
      String subject,
      String logName,
      List<CiCommand> commands, {
      bool needsFlutter = false,
      bool counts = false,
      String? produces,
    }) => run.step(
      stage,
      subject,
      logName,
      commands,
      needsFlutter: needsFlutter,
      counts: counts,
      produces: produces,
    );
    switch (stage) {
      case 'analyze':
        for (final pkg in workspace.discoverPackages()) {
          await step(stage, pkg.name, 'analyze.${pkg.logName}.log', [
            run.tool(pkg, ['pub', 'get']),
            pkg.isFlutter
                ? run.tool(pkg, ['analyze'])
                : run.tool(pkg, ['analyze', '--fatal-infos']),
          ], needsFlutter: pkg.isFlutter);
        }
      case 'test':
        for (final pkg in workspace.discoverPackages()) {
          // The UI tests are `:ui`'s, so they run once and their failures
          // are reported where the diffs and screenshots are named.
          final ui = workspace.uiTagsOf(pkg);
          await step(
            stage,
            pkg.name,
            '${pkg.logName}.log',
            [
              // The web build is `:web`'s, so the suite does not build it twice.
              run.tool(
                pkg,
                [
                  'test',
                  if (ui.isNotEmpty) ...['--exclude-tags', ui.join(' || ')],
                ],
                env: const {'TOM_SKIP_WEB_BUILD': '1'},
              ),
            ],
            needsFlutter: pkg.isFlutter,
            counts: true,
          );
        }
      case 'seams':
        final core = workspace.package('tom_webwork_core');
        // The licence-direction audit follows each Forge package's resolved
        // graph; an unresolved one is reported unverifiable, not passed.
        await step(stage, 'forge pub get', 'seams.forge-pub-get.log', [
          for (final pkg in workspace.forgePackages())
            run.tool(pkg, ['pub', 'get']),
        ], needsFlutter: true);
        await step(stage, 'check_package_seams', 'seams.log', [
          CiCommand(dart, [
            'run',
            'tool/check_package_seams.dart',
          ], workingDirectory: core.directory),
        ]);
        // The unreferenced-export audit is a buildkit command, configured by
        // the `unreferenced:` section of core's buildkit.yaml; the command's
        // exit code is the verdict. It runs from this package, which takes
        // tom_build_kit as a dev dependency so core's test graph does not
        // carry the build kit, pointed at core.
        await step(
          stage,
          'buildkit :unreferenced',
          'unreferenced_exports.log',
          [
            CiCommand(dart, [
              'run',
              'tom_build_kit:buildkit',
              // Scanned from core itself: started inside app_webwork, the
              // scan of the workspace does not reach tom_ai/modules_forge.
              '-s',
              core.directory,
              '-p',
              'tom_webwork_core',
              ':unreferenced',
            ], workingDirectory: workspace.buildPackageDir),
          ],
        );
      case 'licences':
        for (final entry in webworkCiLicenceTests.entries) {
          final pkg = workspace.package(entry.key);
          final missing = [
            for (final t in entry.value)
              if (!File(p.join(pkg.directory, t)).existsSync()) t,
          ];
          if (missing.isNotEmpty) {
            run.fail(
              stage,
              pkg.name,
              'licences.${pkg.logName}.log',
              'licence test gone: ${missing.join(', ')} — update webworkCiLicenceTests',
            );
            continue;
          }
          await step(
            stage,
            pkg.name,
            'licences.${pkg.logName}.log',
            [
              run.tool(pkg, ['test', ...entry.value]),
            ],
            needsFlutter: pkg.isFlutter,
            counts: true,
          );
        }
      case 'ui':
        await _uiStage(run, stage);
      case 'web':
        final web = workspace.package('tom_webwork_web');
        await step(
          stage,
          stage,
          'web.log',
          [
            run.tool(web, ['build', 'web', '--release']),
          ],
          needsFlutter: true,
          produces: p.join(web.directory, 'build', 'web', 'main.dart.js'),
        );
      case 'mobile':
        // The phone and tablet root (D3 §5): its iOS build needs Xcode, so
        // a macOS host; its APK the Android SDK, on any host. Unsigned for
        // iOS (a device build is signed by the developer's team when it is
        // run); the APK is signed with the key the build finds outside the
        // repository, else the debug key.
        final mobile = workspace.package('tom_webwork_mobile');
        if (Platform.isMacOS) {
          await step(
            stage,
            'tom_webwork_mobile ios',
            'mobile.ios.log',
            [
              run.tool(mobile, ['build', 'ios', '--release', '--no-codesign']),
            ],
            needsFlutter: true,
            produces: p.join(
              mobile.directory,
              'build',
              'ios',
              'iphoneos',
              'Runner.app',
            ),
          );
        }
        await step(
          stage,
          'tom_webwork_mobile android',
          'mobile.android.log',
          [
            run.tool(mobile, ['build', 'apk', '--release']),
          ],
          needsFlutter: true,
          produces: p.join(
            mobile.directory,
            'build',
            'app',
            'outputs',
            'flutter-apk',
            'app-release.apk',
          ),
        );
      case 'desktop':
        final host = Platform.operatingSystem;
        if (!const {'macos', 'linux', 'windows'}.contains(host)) {
          run.fail(
            stage,
            stage,
            'desktop.log',
            'no desktop target for host $host',
          );
          return;
        }
        // package_app.dart is the release procedure: it removes the previous
        // build's staged AI source (codesign refuses a bundle carrying it),
        // runs `flutter build $host --release`, stages the source, verifies.
        for (final root in webworkCiDesktopRoots) {
          final app = workspace.package(root);
          await step(stage, '$root $host', 'desktop.${app.logName}.log', [
            CiCommand(dart, [
              'run',
              'tool/package_app.dart',
              host,
            ], workingDirectory: app.directory),
          ], needsFlutter: true);
        }
      case 'package':
        for (final root in webworkCiDesktopRoots) {
          final app = workspace.package(root);
          await step(
            stage,
            '$root package_app --verify',
            'package.verify.${app.logName}.log',
            [
              CiCommand(dart, [
                'run',
                'tool/package_app.dart',
                '--verify',
              ], workingDirectory: app.directory),
            ],
          );
        }
        final agentSdk = CiPackage(
          name: 'tom_core_agentic',
          directory: workspace.agentSdkDir(),
          isFlutter: false,
        );
        final appData = Directory(
          p.join(workspace.buildPackageDir, 'ztmp', 'ai-app-data'),
        );
        if (appData.existsSync()) appData.deleteSync(recursive: true);
        appData.createSync(recursive: true);
        await step(
          stage,
          'AI server install-then-run',
          'package.ai-payload.log',
          [
            CiCommand(dart, [
              'run',
              'tom_core_agentic:install_agent_sdk_server',
              '--app-data',
              appData.path,
            ], workingDirectory: agentSdk.directory),
            CiCommand(
              dart,
              [
                'test',
                'test/agent_sdk/server_packaging_test.dart',
                'test/agent_sdk/server_install_test.dart',
              ],
              workingDirectory: agentSdk.directory,
              environment: {
                // Turns "no install found" from a skip into a failure.
                'AGENT_SDK_REQUIRE_PAYLOAD': '1',
                'AGENT_SDK_APP_DATA': appData.path,
              },
            ),
          ],
          counts: true,
        );
      case 'shared':
        await _sharedStage(run, stage);
    }
  }

  /// `:shared`: the suite of every package [WebworkCiWorkspace.sharedPackages]
  /// finds, each resolved first; a named skip for one that has no suite or is
  /// listed in [webworkCiSharedSkips].
  Future<void> _sharedStage(CiRun run, String stage) async {
    final List<CiPackage> shared;
    try {
      shared = workspace.sharedPackages();
    } on StateError catch (e) {
      run.fail(stage, stage, 'shared.log', e.message);
      return;
    }
    if (shared.isEmpty) {
      run.fail(
        stage,
        stage,
        'shared.log',
        'no Webwork package reaches a package outside the repository by '
            'path dependency, so the discovery found nothing to run',
      );
      return;
    }
    for (final pkg in shared) {
      final log = 'shared.${pkg.logName}.log';
      final name = workspace.pubspecName(pkg);
      final reason =
          webworkCiSharedSkips[name] ?? webworkCiNoSuiteReason(pkg.directory);
      if (reason != null) {
        run.skip(stage, pkg.name, log, reason);
        continue;
      }
      final runner = webworkCiSharedRunners[name];
      if (runner != null &&
          !File(p.join(pkg.directory, runner.last)).existsSync()) {
        run.fail(
          stage,
          pkg.name,
          log,
          '${runner.last} is gone — update webworkCiSharedRunners',
        );
        continue;
      }
      await run.step(
        stage,
        pkg.name,
        log,
        [
          run.tool(pkg, ['pub', 'get']),
          if (runner == null)
            run.tool(pkg, ['test'])
          else
            CiCommand(
              runner.first,
              runner.sublist(1),
              workingDirectory: pkg.directory,
            ),
        ],
        needsFlutter: pkg.isFlutter,
        counts: true,
      );
    }
  }

  /// `:ui`: every package whose suite has golden or UI-flow tests, those
  /// tests only, on macOS; a named skip elsewhere. After each package it says
  /// where a failed golden's diff images and the flows' screenshots are.
  Future<void> _uiStage(CiRun run, String stage) async {
    if (Platform.operatingSystem != webworkCiUiHost) {
      run.skip(
        stage,
        stage,
        'ui.log',
        'goldens are baselined on macOS only (font rasterisation differs per '
            'platform); this host is ${Platform.operatingSystem}',
      );
      return;
    }
    final packages = workspace.uiPackages();
    if (packages.isEmpty) {
      run.fail(
        stage,
        stage,
        'ui.log',
        'no package declares a ${webworkCiUiTags.join(' or ')} test',
      );
      return;
    }
    for (final MapEntry(key: pkg, value: tags) in packages.entries) {
      // A failed golden leaves its diff here; old ones would read as new.
      final diffs = Directory(p.join(pkg.directory, 'testlog', 'goldens'));
      if (diffs.existsSync()) diffs.deleteSync(recursive: true);
      await run.step(
        stage,
        pkg.name,
        'ui.${pkg.logName}.log',
        [
          run.tool(pkg, ['test', '--tags', tags.join(' || ')]),
        ],
        needsFlutter: pkg.isFlutter,
        counts: true,
      );
      for (final (what, folder) in [
        ('golden diffs', diffs.path),
        ('screenshots ', p.join(pkg.directory, 'testlog', 'ui_flows')),
      ]) {
        final dir = Directory(folder);
        if (dir.existsSync() && dir.listSync().isNotEmpty) {
          run.console.writeln(
            '    $what ${p.relative(folder, from: workspace.repoRoot)}',
          );
        }
      }
    }
  }
}
