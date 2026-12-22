// The application's resource files (the workspace guideline i18n.md section
// 8, ui_authorization.md section 6).
//
// RA-1: `buildkit :tom-resources --check` assembles the application's texts
// and authorization file from the mounts in buildkit.yaml afresh, runs the
// resource check, and fails when a committed file under assets/resources/
// differs: the assembled files hold every id the mounted packages use.
//
// RA-2: the panel shell is mounted under `shell`, the scope the suite
// constructs its module in (ForgeSuiteLauncher), and Tom Forge's own texts
// under `tom_forge_suite`: the shell's labels read as words, not ids.
//
// The assembly reads a few JSON files; a minute is a hang.
@Timeout(Duration(minutes: 1))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart'
    show ForgeText, ForgeTextScope, forgeInScope;

void main() {
  test('RA-1: the assembled texts and authorization file are current', () {
    final ProcessResult result;
    try {
      result = Process.runSync('buildkit', [':tom-resources', '--check']);
    } on ProcessException {
      markTestSkipped('buildkit is not on the PATH');
      return;
    }
    expect(
      result.exitCode,
      0,
      reason:
          'buildkit :tom-resources --check\n${result.stdout}\n'
          '${result.stderr}',
    );
  });

  test('RA-2: the shell\'s labels read as words under its scope', () {
    final shell = forgeInScope('shell', ForgeTextScope.new);
    expect(
      shell.resolve(const ForgeText.id('actions.commandPaletteAction.label')),
      'Command Palette',
    );
    final suite = forgeInScope('tom_forge_suite', ForgeTextScope.new);
    expect(
      suite.resolve(const ForgeText.id('actions.saveAction.label')),
      'Save',
    );
  });
}
