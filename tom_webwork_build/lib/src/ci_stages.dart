/// The stages, and the one line a run ends with.
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'ci_lock.dart';
import 'ci_step.dart';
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
  'desktop',
  'package',
  'forge',
];

/// One-line descriptions, shared by `--help` and the README.
const Map<String, String> webworkCiStageDescriptions = {
  'analyze': 'pub get + analyze (infos fatal) in every package',
  'test': 'every package suite, strictly serial, one full log per package',
  'seams':
      'check_package_seams (incl. the Webwork -> Forge licence '
      'direction) and check_unreferenced_exports',
  'licences': 'the THIRD_PARTY, per-package GPL and editor licence-path tests',
  'ui':
      'the golden suites and the UI flows (tags golden, ui-flow) on macOS; '
      'prints where the failure diffs and the screenshots are',
  'web': 'flutter build web --release in tom_webwork_web',
  'desktop': "the host's release build of tom_webwork_app (package_app.dart)",
  'package': 'package_app.dart --verify, and the AI server install-then-run',
  'forge': "tom_forge_core's suite, which tom_webwork_core path-depends on",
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
  ],
  'tom_webwork_app': ['test/woneqr49_editor_licence_path_test.dart'],
};

/// Where `:ui` can run: its baselines are macOS rasterisation.
const String webworkCiUiHost = 'macos';

/// Expands `all`, keeps the given order, drops repeats. Unknown names throw.
///
/// `all` takes `:ui` only on [webworkCiUiHost]: elsewhere every golden would
/// skip itself, and a stage that runs and skips everything is not a step of
/// a full run. Named on its own, `:ui` runs anywhere and reports the skip.
List<String> resolveWebworkCiStages(
  Iterable<String> requested, {
  String? host,
}) {
  final onUiHost = (host ?? Platform.operatingSystem) == webworkCiUiHost;
  final out = <String>[];
  for (final name in requested) {
    if (name == 'all') {
      out.addAll(
        webworkCiStages.where(
          (s) => !out.contains(s) && (s != 'ui' || onUiHost),
        ),
      );
    } else if (webworkCiStages.contains(name)) {
      if (!out.contains(name)) out.add(name);
    } else {
      throw ArgumentError.value(name, 'stage', 'not a stage');
    }
  }
  return out;
}

/// The result of one step of one stage.
class WebworkCiOutcome {
  const WebworkCiOutcome({
    required this.stage,
    required this.subject,
    required this.ok,
    required this.logPath,
    this.detail = '',
    this.elapsed = Duration.zero,
    this.skipped = false,
  });

  final String stage;

  /// The package or step (`tom_webwork_core`, `check_package_seams`).
  final String subject;
  final bool ok;
  final String logPath;
  final String detail;
  final Duration elapsed;

  /// Not run, for a reason in [detail] — counted apart from green and red.
  final bool skipped;

  String get label => subject == stage ? stage : '$stage $subject';
}

/// `14m02s`, `9s`.
String formatWebworkCiDuration(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  return m > 0 ? '${m}m${s.toString().padLeft(2, '0')}s' : '${s}s';
}

/// The single line every run ends with. One line — a person reading the end
/// of a terminal and a script reading the last line of output get the same
/// answer: green or red, and for each red, the log that holds the finding.
String webworkCiSummaryLine({
  required List<String> stages,
  required List<WebworkCiOutcome> outcomes,
  required Duration elapsed,
  required String runDir,
  required String relativeTo,
}) {
  String rel(String path) => p.relative(path, from: relativeTo);
  final red = [
    for (final o in outcomes)
      if (!o.ok) o,
  ];
  final time = formatWebworkCiDuration(elapsed);
  if (outcomes.isEmpty) {
    return 'CI RED: no step ran (${stages.join(' ')}) in $time';
  }
  final skipped = outcomes.where((o) => o.skipped).length;
  final skips = skipped == 0 ? '' : ', $skipped skipped';
  if (red.isEmpty) {
    final steps = outcomes.length == 1 ? '1 step' : '${outcomes.length} steps';
    return 'CI GREEN: ${stages.join(' ')} — $steps, 0 red'
        '$skips, in $time — logs ${rel(runDir)}';
  }
  final named = red.map((o) => '${o.label} (${rel(o.logPath)})').join('; ');
  return 'CI RED: ${red.length} of ${outcomes.length} steps red — $named — '
      'in $time';
}

/// A whole run: the stages it was asked for, into one timestamped log folder.
class WebworkCiRun {
  WebworkCiRun({
    required this.workspace,
    required this.console,
    String? runDir,
    String? flutter,
    String? dart,
  }) : runDir =
           runDir ??
           p.join(
             workspace.buildPackageDir,
             'testlog',
             _timestamp(DateTime.now()),
           ),
       dart = dart ?? _dartExecutable(),
       flutter = flutter ?? _flutterExecutable() {
    runner = WebworkCiProcessRunner(
      lock: WebworkCiLock(workspace.flutterLockPath()),
      pathPrefix: this.flutter == null ? null : p.dirname(this.flutter!),
      onLockWait: (waited) => console.write(
        '\n    waiting for ${workspace.flutterLockPath()} '
        '(${formatWebworkCiDuration(waited)}) — another session runs flutter',
      ),
    );
  }

  final WebworkCiWorkspace workspace;
  final StringSink console;
  final String runDir;
  final String dart;

  /// The flutter executable, or null when none was found.
  final String? flutter;

  late final WebworkCiProcessRunner runner;
  final List<WebworkCiOutcome> outcomes = [];

  /// Runs [stages] in order, past any red, and returns the summary line.
  Future<String> run(List<String> stages) async {
    final watch = Stopwatch()..start();
    Directory(runDir).createSync(recursive: true);
    console.writeln('tom_webwork_build ${stages.map((s) => ':$s').join(' ')}');
    console.writeln(
      '  logs    ${p.relative(runDir, from: workspace.repoRoot)}',
    );
    console.writeln('  lock    ${workspace.flutterLockPath()}');
    console.writeln(
      '  flutter ${flutter ?? 'NOT FOUND (put it on PATH or set FLUTTER_ROOT)'}',
    );

    final subscriptions = <StreamSubscription<ProcessSignal>>[];
    void onSignal(ProcessSignal signal) {
      runner.interrupt();
      final line =
          'CI RED: interrupted by $signal after '
          '${formatWebworkCiDuration(watch.elapsed)} — logs so far '
          '${p.relative(runDir, from: workspace.repoRoot)}';
      _appendSummary(line);
      stdout.writeln('\n$line');
      exit(130);
    }

    subscriptions.add(ProcessSignal.sigint.watch().listen(onSignal));
    if (!Platform.isWindows) {
      subscriptions.add(ProcessSignal.sigterm.watch().listen(onSignal));
    }
    try {
      for (final stage in stages) {
        console.writeln('== :$stage — ${webworkCiStageDescriptions[stage]}');
        await _stage(stage);
      }
    } finally {
      // A cancel takes effect when called; nothing waits on its future
      // (the repository's WONEPRPD20 rule).
      for (final s in subscriptions) {
        unawaited(s.cancel());
      }
      runner.lock.release();
    }
    final line = webworkCiSummaryLine(
      stages: stages,
      outcomes: outcomes,
      elapsed: watch.elapsed,
      runDir: runDir,
      relativeTo: workspace.repoRoot,
    );
    _appendSummary(line);
    return line;
  }

  void _appendSummary(String line) {
    final file = File(p.join(runDir, 'summary.txt'));
    final body = StringBuffer();
    for (final o in outcomes) {
      body.writeln(
        '${o.skipped
            ? 'skip '
            : o.ok
            ? 'green'
            : 'RED  '}  ${o.label}  '
        '${formatWebworkCiDuration(o.elapsed)}  ${o.detail}  '
        '${p.relative(o.logPath, from: workspace.repoRoot)}',
      );
    }
    body.writeln(line);
    file.writeAsStringSync(body.toString());
  }

  Future<void> _stage(String stage) async {
    switch (stage) {
      case 'analyze':
        for (final pkg in workspace.discoverPackages()) {
          await _step(stage, pkg.name, 'analyze.${pkg.logName}.log', [
            _tool(pkg, ['pub', 'get']),
            pkg.isFlutter
                ? _tool(pkg, ['analyze'])
                : _tool(pkg, ['analyze', '--fatal-infos']),
          ], needsFlutter: pkg.isFlutter);
        }
      case 'test':
        for (final pkg in workspace.discoverPackages()) {
          // The UI tests are `:ui`'s, so they run once and their failures
          // are reported where the diffs and screenshots are named.
          final ui = workspace.uiTagsOf(pkg);
          await _step(
            stage,
            pkg.name,
            '${pkg.logName}.log',
            [
              // The web build is `:web`'s, so the suite does not build it twice.
              _tool(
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
        await _step(stage, 'forge pub get', 'seams.forge-pub-get.log', [
          for (final pkg in workspace.forgePackages())
            _tool(pkg, ['pub', 'get']),
        ], needsFlutter: true);
        await _step(stage, 'check_package_seams', 'seams.log', [
          WebworkCiCommand(dart, [
            'run',
            'tool/check_package_seams.dart',
          ], workingDirectory: core.directory),
        ]);
        await _step(
          stage,
          'check_unreferenced_exports',
          'unreferenced_exports.log',
          [
            WebworkCiCommand(dart, [
              'run',
              'tool/check_unreferenced_exports.dart',
            ], workingDirectory: core.directory),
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
            _fail(
              stage,
              pkg.name,
              'licences.${pkg.logName}.log',
              'licence test gone: ${missing.join(', ')} — update webworkCiLicenceTests',
            );
            continue;
          }
          await _step(
            stage,
            pkg.name,
            'licences.${pkg.logName}.log',
            [
              _tool(pkg, ['test', ...entry.value]),
            ],
            needsFlutter: pkg.isFlutter,
            counts: true,
          );
        }
      case 'ui':
        await _uiStage(stage);
      case 'web':
        final web = workspace.package('tom_webwork_web');
        await _step(
          stage,
          stage,
          'web.log',
          [
            _tool(web, ['build', 'web', '--release']),
          ],
          needsFlutter: true,
          produces: p.join(web.directory, 'build', 'web', 'main.dart.js'),
        );
      case 'desktop':
        final app = workspace.package('tom_webwork_app');
        final host = Platform.operatingSystem;
        if (!const {'macos', 'linux', 'windows'}.contains(host)) {
          _fail(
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
        await _step(stage, host, 'desktop.log', [
          WebworkCiCommand(dart, [
            'run',
            'tool/package_app.dart',
            host,
          ], workingDirectory: app.directory),
        ], needsFlutter: true);
      case 'package':
        final app = workspace.package('tom_webwork_app');
        await _step(stage, 'package_app --verify', 'package.verify.log', [
          WebworkCiCommand(dart, [
            'run',
            'tool/package_app.dart',
            '--verify',
          ], workingDirectory: app.directory),
        ]);
        final agentSdk = WebworkCiPackage(
          name: 'tom_core_agent_sdk',
          directory: workspace.agentSdkDir(),
          isFlutter: false,
        );
        final appData = Directory(
          p.join(workspace.buildPackageDir, 'ztmp', 'ai-app-data'),
        );
        if (appData.existsSync()) appData.deleteSync(recursive: true);
        appData.createSync(recursive: true);
        await _step(
          stage,
          'AI server install-then-run',
          'package.ai-payload.log',
          [
            WebworkCiCommand(dart, [
              'run',
              'tom_core_agent_sdk:install_agent_sdk_server',
              '--app-data',
              appData.path,
            ], workingDirectory: agentSdk.directory),
            WebworkCiCommand(
              dart,
              [
                'test',
                'test/server_packaging_test.dart',
                'test/server_install_test.dart',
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
      case 'forge':
        final dir = workspace.forgeCoreDir();
        final forge = WebworkCiPackage(
          name: 'tom_forge_core',
          directory: dir,
          isFlutter: workspace
              .forgePackages()
              .firstWhere(
                (f) => f.directory == dir,
                orElse: () => WebworkCiPackage(
                  name: 'tom_forge_core',
                  directory: dir,
                  isFlutter: false,
                ),
              )
              .isFlutter,
        );
        await _step(
          stage,
          forge.name,
          'forge.log',
          [
            _tool(forge, ['test']),
          ],
          needsFlutter: forge.isFlutter,
          counts: true,
        );
    }
  }

  /// `:ui`: every package whose suite has golden or UI-flow tests, those
  /// tests only, on macOS; a named skip elsewhere. After each package it says
  /// where a failed golden's diff images and the flows' screenshots are.
  Future<void> _uiStage(String stage) async {
    if (Platform.operatingSystem != webworkCiUiHost) {
      _skip(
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
      _fail(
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
      await _step(
        stage,
        pkg.name,
        'ui.${pkg.logName}.log',
        [
          _tool(pkg, ['test', '--tags', tags.join(' || ')]),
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
          console.writeln(
            '    $what ${p.relative(folder, from: workspace.repoRoot)}',
          );
        }
      }
    }
  }

  /// A step deliberately not run; the reason is its log.
  void _skip(String stage, String subject, String logName, String reason) {
    final logPath = p.join(runDir, logName);
    File(logPath).writeAsStringSync('skipped: $reason\n');
    outcomes.add(
      WebworkCiOutcome(
        stage: stage,
        subject: subject,
        ok: true,
        logPath: logPath,
        detail: 'skipped — $reason',
        skipped: true,
      ),
    );
    final label = subject == stage ? '[$stage]' : '[$stage] $subject';
    console.writeln('$label skipped — $reason');
  }

  WebworkCiCommand _tool(
    WebworkCiPackage pkg,
    List<String> args, {
    Map<String, String> env = const {},
  }) => WebworkCiCommand(
    pkg.isFlutter ? (flutter ?? 'flutter') : dart,
    args,
    workingDirectory: pkg.directory,
    environment: env,
  );

  Future<void> _step(
    String stage,
    String subject,
    String logName,
    List<WebworkCiCommand> commands, {
    bool needsFlutter = false,
    bool counts = false,
    String? produces,
  }) async {
    final logPath = p.join(runDir, logName);
    final label = subject == stage ? '[$stage]' : '[$stage] $subject';
    console.write('$label …');
    if (needsFlutter && flutter == null) {
      console.writeln();
      _fail(
        stage,
        subject,
        logName,
        'flutter not found — put it on PATH or set FLUTTER_ROOT',
      );
      return;
    }
    final result = await runner.run(commands, logPath: logPath);
    var ok = result.ok;
    var detail = '';
    if (counts) {
      final c = parseWebworkTestCounts(result.tail);
      detail = c?.toString() ?? 'no test progress line';
    }
    if (ok && produces != null && !File(produces).existsSync()) {
      ok = false;
      detail =
          'exit 0 but no ${p.relative(produces, from: workspace.repoRoot)}';
    }
    if (!ok && detail.isEmpty) detail = 'exit ${result.exitCode}';
    if (!ok && counts && result.exitCode != 0) {
      detail = '$detail, exit ${result.exitCode}';
    }
    _record(stage, subject, logPath, ok, detail, result.elapsed);
    console.writeln(
      ' ${ok ? 'green' : 'RED'} $detail '
      '(${formatWebworkCiDuration(result.elapsed)})'
      '${ok ? '' : ' -> ${p.relative(logPath, from: workspace.repoRoot)}'}',
    );
  }

  /// A step that is red without running anything; the reason is its log.
  void _fail(String stage, String subject, String logName, String reason) {
    final logPath = p.join(runDir, logName);
    File(logPath).writeAsStringSync('$reason\n');
    _record(stage, subject, logPath, false, reason);
    final label = subject == stage ? '[$stage]' : '[$stage] $subject';
    console.writeln(
      '$label RED $reason -> '
      '${p.relative(logPath, from: workspace.repoRoot)}',
    );
  }

  void _record(
    String stage,
    String subject,
    String log,
    bool ok,
    String detail, [
    Duration elapsed = Duration.zero,
  ]) {
    outcomes.add(
      WebworkCiOutcome(
        stage: stage,
        subject: subject,
        ok: ok,
        logPath: log,
        detail: detail,
        elapsed: elapsed,
      ),
    );
  }
}

String _timestamp(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}';
}

/// The Dart running this tool when it is a `dart` VM (it is, under `dart run`),
/// else `dart` from PATH.
String _dartExecutable() {
  final exe = Platform.resolvedExecutable;
  return p.basenameWithoutExtension(exe) == 'dart' ? exe : 'dart';
}

/// `FLUTTER_ROOT`'s flutter, else the SDK this Dart belongs to, else `PATH`.
String? _flutterExecutable() {
  final name = Platform.isWindows ? 'flutter.bat' : 'flutter';
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null && File(p.join(root, 'bin', name)).existsSync()) {
    return p.join(root, 'bin', name);
  }
  // <flutter>/bin/cache/dart-sdk/bin/dart
  final dartBin = p.dirname(Platform.resolvedExecutable);
  final fromDart = p.normalize(p.join(dartBin, '..', '..', '..', name));
  if (File(fromDart).existsSync()) return fromDart;
  for (final dir in (Platform.environment['PATH'] ?? '').split(
    Platform.isWindows ? ';' : ':',
  )) {
    if (dir.isEmpty) continue;
    final candidate = p.join(dir, name);
    if (File(candidate).existsSync()) return candidate;
  }
  return null;
}
