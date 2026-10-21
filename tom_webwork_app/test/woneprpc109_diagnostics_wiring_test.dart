/// woneprpc109 — the desktop root writes its D3 §7.1 log to disk.
///
/// The sink's own suite lives in `tom_webwork_core` and proves it rolls, stays
/// structured and fails quietly. What only a composition root can show is the
/// three things the item's DONE-WHEN is actually about:
///
///  1. **the root binds it at all** — one field, which is the whole reason
///     every producer takes the port rather than reaching for a logger;
///  2. **a run appends a `script.run` line to a file on disk**, so the §7.6
///     audit line outlives the process that made it;
///  3. **no line carries content** — not the script's source, not a section
///     body. §7.1's redaction rule is the one property a log can violate
///     silently, and the only place it can be checked is against real output
///     from real producers.
///
/// It also pins the §7.1 sentence nobody else can: the location lives in
/// **device** settings, which means the root both honours one stated there and
/// publishes the default when none is.
///
/// **Deadline.** This file spawns a child — the longest test here reveals a file through the platform opener — so it states its own
/// harness bound (seam TEST-DEADLINE).
@Timeout(Duration(seconds: 120))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:tom_basics/diagnostics_io.dart';
import 'package:tom_basics/tom_basics.dart' show tomLog;
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_app/src/diagnostics_log.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _locator = '/docs/handbook.webwork.kdbx';
const _idRoot = '00000000-0000-4000-8000-0000000c1094';
const _idScript = '00000000-0000-4000-8000-0000000c1095';
const _idNote = '00000000-0000-4000-8000-0000000c1096';

/// A distinctive string that appears **only** in the script's source, so
/// finding it anywhere in the log is proof that a body reached the file.
const _canary = 'CANARY_SOURCE_MUST_NOT_BE_LOGGED';

WebworkDocument _document() => WebworkDocument.of(
  rootId: _idRoot,
  sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: _idScript)),
        WebworkChild(ref: WebworkRef(sectionId: _idNote)),
      ],
    ),
    WebworkSection(
      id: _idScript,
      headline: 'Tidy up',
      type: WebworkSectionType.script,
      content: const {
        'language': 'dart',
        'source':
            '''
  import 'package:webwork/webwork.dart';

  String main() {
    var note = document.require('$_idNote');
    note.headline = '$_canary';
    return '$_canary';
  }
  ''',
      },
    ),
    WebworkSection(
      id: _idNote,
      headline: 'Notes',
      type: WebworkSectionType.text,
    ),
  ],
)..markClean();

Directory _scratch() {
  var dir = Directory.current;
  while (!Directory('${dir.path}/ztmp').existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('no ztmp above ${Directory.current.path}');
    }
    dir = parent;
  }
  return (Directory(
    '${dir.path}/ztmp/woneprpc109',
  )..createSync(recursive: true)).createTempSync('app-');
}

void main() {
  test('WONEPRPC109-A1: a run appends a `script.run` line to a file, and the '
      'line carries no source [0923]', () async {
    final dir = _scratch();
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/logs/webwork.log';
    final sink = TomFileDiagnostics(path: path);
    final host = WebworkD4rtScriptHost(diagnostics: sink);
    addTearDown(host.dispose);

    final doc = _document();
    final result = await host.run(
      WebworkScriptRun(
        document: doc,
        documentLocator: _locator,
        source: WebworkScriptSource(
          source: const WebworkScriptCodec()
              .scriptFromSection(doc.sections[_idScript]!)
              .source,
          sectionId: _idScript,
        ),
      ),
    );
    expect(result.error?.message, isNull);

    final raw = File(path).readAsStringSync();
    final lines = [
      for (final line in const LineSplitter().convert(raw))
        jsonDecode(line) as Map<String, Object?>,
    ];
    final run = lines.singleWhere((l) => l['operation'] == 'script.run');
    expect(run['status'], 'ok');
    expect(run['sectionId'], _idScript);
    expect(run['mutationCount'], 1);

    // The one property a log can violate silently.
    expect(
      raw,
      isNot(contains(_canary)),
      reason:
          'neither the script source nor the value it returned nor the '
          'headline it wrote may reach the file (§7.1)',
    );
    expect(
      raw,
      contains(result.record.sourceHash),
      reason:
          'the record identifies *which* program by hash, which is what '
          'makes carrying no source possible rather than merely tidy',
    );
  }, timeout: const Timeout(Duration(seconds: 120)));

  testWidgets('WONEPRPC109-A2: the shipped root logs to a file under its data '
      'directory, and records where [0923]', (tester) async {
    // The binding, end to end from the root a user installs. Three overrides
    // for the reason `app_smoke_test` gives: each is an edge that reaches
    // outside the process.
    final dir = _scratch();
    addTearDown(() => dir.deleteSync(recursive: true));

    await tester.pumpWidget(
      WebworkApp(
        auditLog: AgentMemoryAuditLog(),
        aiTransports: (_) => const [],
        secrets: TomInMemorySecretStore(),
        dataDirectory: dir.path,
      ),
    );
    await tester.pumpAndSettle();

    final log = '${dir.path}/logs/webwork.log';
    // Two assertions, because §7.1 is two sentences. The root *uses* the
    // location — read off the shell, which is where a user meets it — and it
    // *publishes* it, so a reader who cannot open the settings container can
    // still find the log.
    expect(_logPath(tester), log);

    final device = TomDeviceSettings(
      locator: '${dir.path}/${WebworkDeviceKeys.fileName}',
      storage: const TomLocalFileSystemStorage(),
    );
    await tester.runAsync(device.load);
    expect(device.diagnosticsLogPath, log);
  });

  testWidgets('WONECMPS3-A1: a tomLog line from anywhere lands in the same '
      'file, and unmounting the root gives tomLog back [1020]', (tester) async {
    final dir = _scratch();
    addTearDown(() => dir.deleteSync(recursive: true));
    final before = tomLog.logOutput;

    await tester.pumpWidget(
      WebworkApp(
        auditLog: AgentMemoryAuditLog(),
        aiTransports: (_) => const [],
        secrets: TomInMemorySecretStore(),
        dataDirectory: dir.path,
      ),
    );
    await tester.pumpAndSettle();
    tomLog.warn('from a dependency');

    final lines = File('${dir.path}/logs/webwork.log')
        .readAsLinesSync()
        .map((l) => jsonDecode(l) as Map<String, Object?>)
        .where((e) => e['operation'] == 'log')
        .toList();
    expect(lines, hasLength(1));
    expect(lines.single['message'], 'from a dependency');
    expect(lines.single['level'], 'warn');

    await tester.pumpWidget(const SizedBox());
    expect(identical(tomLog.logOutput, before), isTrue);
  });

  testWidgets('WONEPRPC109-A2b: a location already stated wins over the '
      'default [0923]', (tester) async {
    // The honouring direction, driven through the real root. Stating a path is
    // the only way a user has to move the log, so a root that only ever
    // published its own default would make the setting decorative — and that
    // failure is invisible from anywhere but here, because the sink's `path`
    // setter works perfectly well when nobody calls it.
    final dir = _scratch();
    addTearDown(() => dir.deleteSync(recursive: true));
    final chosen = '${dir.path}/elsewhere/mine.log';

    final seed = TomDeviceSettings(
      locator: '${dir.path}/${WebworkDeviceKeys.fileName}',
      storage: const TomLocalFileSystemStorage(),
    );
    await seed.load();
    seed.diagnosticsLogPath = chosen;
    await seed.save();

    await tester.pumpWidget(
      WebworkApp(
        auditLog: AgentMemoryAuditLog(),
        aiTransports: (_) => const [],
        secrets: TomInMemorySecretStore(),
        dataDirectory: dir.path,
      ),
    );
    await tester.pumpAndSettle();

    expect(
      _logPath(tester),
      chosen,
      reason: 'the device file decides, not the root\'s default',
    );
  });

  test(
    'WONEPRPC109-A3: a device file that states a location wins [0923]',
    () async {
      // The other direction of the same sentence. Stating a path is the only way
      // a user has to move the log, so a root that only ever published its own
      // default would make the setting decorative.
      final dir = _scratch();
      addTearDown(() => dir.deleteSync(recursive: true));
      final chosen = '${dir.path}/elsewhere/mine.log';

      final device = TomDeviceSettings(
        locator: '${dir.path}/${WebworkDeviceKeys.fileName}',
        storage: const TomLocalFileSystemStorage(),
      );
      await device.load();
      device.diagnosticsLogPath = chosen;
      await device.save();

      // Re-read the way the root does, and check the value survives a round trip
      // through the §3.4-deterministic YAML the file is.
      final reread = TomDeviceSettings(
        locator: '${dir.path}/${WebworkDeviceKeys.fileName}',
        storage: const TomLocalFileSystemStorage(),
      );
      await reread.load();
      expect(reread.diagnosticsLogPath, chosen);

      // And the sink follows it, keeping nothing from where it was.
      final sink = TomFileDiagnostics(path: '${dir.path}/logs/webwork.log');
      sink.log(TomDiagnosticEvent(operation: 'before', fields: const {}));
      sink.path = reread.diagnosticsLogPath!;
      sink.log(TomDiagnosticEvent(operation: 'after', fields: const {}));

      expect(File(chosen).readAsStringSync(), contains('"operation":"after"'));
      expect(File(chosen).readAsStringSync(), isNot(contains('before')));
    },
  );

  test('WONEPRPC109-A4: the shell-facing log reports the live path and a '
      'failure [0923]', () async {
    final dir = _scratch();
    addTearDown(() => dir.deleteSync(recursive: true));
    final sink = TomFileDiagnostics(path: '${dir.path}/logs/webwork.log');
    final WebworkDiagnosticsLog log = WebworkDesktopDiagnosticsLog(sink);

    expect(log.path, sink.path);
    expect(log.failure, isNull);

    // Read live, not captured: §7.1's location arrives after the first frame,
    // and a failure arrives whenever the disk says so.
    sink.path = '${dir.path}/moved.log';
    expect(log.path, '${dir.path}/moved.log');

    sink.path = '${dir.path}/nope/../';
    sink.log(TomDiagnosticEvent(operation: 'a', fields: const {}));
    expect(log.failure, isNotNull);
    expect(
      log.failure,
      isNot(startsWith('FileSystemException')),
      reason:
          'the message, not the exception\'s `toString()` — a reader has '
          'no use for the Dart type name',
    );
  });
}

/// The log location the running shell reports — the same value the Settings
/// area's Diagnostics section shows.
String? _logPath(WidgetTester tester) => WebworkAppState.of(
  tester.element(find.byType(WebworkShell)),
).diagnosticsLog?.path;
