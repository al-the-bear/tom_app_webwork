/// wonetestb15 — the Workspace browser on the desktop it runs on, through the
/// real app: a folder added with the platform's folder picker, a file deleted
/// from the tree to the platform's trash, a file changed outside the app
/// reaching the tree, and each built-in preset chosen.
///
/// The parts of the browser that differ per platform are exactly these: the
/// picker is a native dialog, the trash is the platform's, and the watch is
/// the platform's file-system notification. Everything else is the same Dart
/// on every desktop and is covered by the package suites.
///
/// Run on a desktop device:
///
/// ```bash
/// flutter test integration_test/wonetestb15_workspace_platform_test.dart -d linux
/// ```
///
/// The picker is a native window no Flutter test can reach. With
/// `--dart-define=WEBWORK_PICKER_ANSWER=<command>` the test runs that command
/// with the folder as its argument while the dialog is open, and the command
/// answers it — `tool/platform_check/linux/answer_picker.sh` does so with
/// `xdotool` under Xvfb. Without it the folder is added through the browser,
/// and the run says the picker was not exercised.
// Spawns the picker's answering command; the longest wait stated here is the
// picker's 60 seconds, and the harness bound is three times that.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_forge_files/tom_forge_files.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

const _pickerAnswer = String.fromEnvironment('WEBWORK_PICKER_ANSWER');

Finder _row(String path) => find.byKey(Key('webwork-workspace-row-$path'));

/// Pumps in real time until [done], for at most [within].
Future<void> _until(
  WidgetTester tester,
  bool Function() done, {
  required String what,
  Duration within = const Duration(seconds: 20),
}) async {
  final deadline = DateTime.now().add(within);
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) fail('timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await tester.pump();
  }
}

/// Where a trashed item of [name] ends up on this platform, or null where
/// the trash cannot be looked into from here.
File? _inTrash(String name) {
  if (!Platform.isLinux) return null;
  final env = Platform.environment;
  final dataHome =
      env['XDG_DATA_HOME'] ?? p.join(env['HOME']!, '.local', 'share');
  return File(p.join(dataHome, 'Trash', 'files', name));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('WONETESTB15-A1: picker, trash, watch and presets on this '
      'desktop [1013]', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final scratch = Directory.systemTemp.createTempSync('wonetestb15-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final folder = Directory(p.join(scratch.path, 'Notes'))..createSync();
    Directory(p.join(folder.path, 'garden')).createSync();
    File(p.join(folder.path, 'garden', 'beds.md')).writeAsStringSync('# Beds');
    File(p.join(folder.path, 'garden', 'photo.png'))
        .writeAsBytesSync([0x89, 0x50, 0x4e, 0x47]);
    File(p.join(folder.path, 'garden', 'log.txt')).writeAsStringSync('log');
    final doomed = 'delete me ${DateTime.now().microsecondsSinceEpoch}.md';
    File(p.join(folder.path, doomed)).writeAsStringSync('bye');

    await tester.pumpWidget(WebworkApp(
      dataDirectory: p.join(scratch.path, 'data'),
      auditLog: AgentMemoryAuditLog(),
      secrets: TomInMemorySecretStore(),
      aiTransports: (_) => const [],
    ));
    await tester.pumpAndSettle();
    final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
    final browser = (app.workspaceHost! as WebworkLocalWorkspaceHost).browser;

    await tester.tap(find.byKey(const Key('webwork-activity-workspace')));
    await tester.pumpAndSettle();

    // 1. The folder, through the platform's own picker.
    if (_pickerAnswer.isNotEmpty) {
      final answer = await Process.start(_pickerAnswer, [folder.path]);
      final said = StringBuffer();
      answer.stderr
          .transform(const SystemEncoding().decoder)
          .listen(said.write);
      await tester.tap(find.byKey(const Key('webwork-workspace-add-first')));
      try {
        await _until(tester, () => browser.current != null,
            what: 'the picker to answer', within: const Duration(seconds: 60));
      } finally {
        // ignore: avoid_print
        print('WONETESTB15 picker ($_pickerAnswer):\n$said');
      }
      // ignore: avoid_print
      print('WONETESTB15 picker: exit ${await answer.exitCode}');
    } else {
      await browser.addRoot(folder.path);
      // ignore: avoid_print
      print('WONETESTB15 picker: NOT exercised (no WEBWORK_PICKER_ANSWER)');
    }
    expect(p.normalize(browser.current!.path), p.normalize(folder.path),
        reason: 'the folder the picker was given is the root');
    await _until(tester, () => tester.any(_row(doomed)),
        what: 'the tree to show the folder');

    // 2. Delete from the tree, into the platform's trash.
    await tester.tap(_row(doomed), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await _until(tester, () => !File(p.join(folder.path, doomed)).existsSync(),
        what: 'the file to leave the folder');
    expect(find.text('Delete permanently?'), findsNothing,
        reason: 'the platform has a trash, so nothing is unlinked');
    final trashed = _inTrash(doomed);
    if (trashed != null) {
      expect(trashed.existsSync(), isTrue, reason: '${trashed.path} missing');
    }

    // 3. A change outside the app, one folder down, reaches the tree.
    browser.toggle('garden');
    await _until(tester, () => tester.any(_row('garden/beds.md')),
        what: 'the garden folder to open');
    File(p.join(folder.path, 'garden', 'fresh.md')).writeAsStringSync('new');
    await _until(tester, () => tester.any(_row('garden/fresh.md')),
        what: 'the watch to report a file written outside the app');

    // 4. Each built-in preset.
    for (final (name, hidden) in [
      (ForgeBuiltInPresets.textFilesName, 'garden/photo.png'),
      (ForgeBuiltInPresets.questFolderName, 'garden/log.txt'),
      (ForgeBuiltInPresets.allFilesName, null),
    ]) {
      await tester.tap(find.byKey(const Key('webwork-workspace-preset-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('webwork-workspace-preset-$name')).last);
      await tester.pumpAndSettle();
      expect(browser.preset.name, name);
      if (hidden != null) {
        await _until(tester, () => !tester.any(_row(hidden)),
            what: '$name to hide $hidden');
      } else {
        await _until(tester, () => tester.any(_row('garden/photo.png')),
            what: '$name to show everything again');
      }
    }
    // ignore: avoid_print
    print('WONETESTB15 done on ${Platform.operatingSystem}');
  });
}
