// The application's resource files (the workspace guideline i18n.md section
// 8, ui_authorization.md section 6).
//
// RA-1: `buildkit :tom-resources --check` assembles the application's texts
// and authorization file from the mounts in buildkit.yaml afresh, runs the
// resource check, and fails when a committed file under assets/resources/
// differs: the assembled files hold every id the mounted packages use.
//
// The assembly reads a few JSON files; a minute is a hang.
@Timeout(Duration(minutes: 1))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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
}
