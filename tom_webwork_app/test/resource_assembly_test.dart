// The application's resource files (the workspace guideline i18n.md section
// 8, ui_authorization.md section 6).
//
// RA-1: `buildkit :tom-resources --check` assembles the application's texts
// and authorization file from the mounts in buildkit.yaml afresh, runs the
// resource check, and fails when a committed file under assets/resources/
// differs: the assembled files hold every id the mounted packages use.
//
// RA-2: every Flutter package of the application's graph that has a
// resource file is mounted in buildkit.yaml, and every mount names one.
//
// RA-3: the packages not mounted yet are exactly the packages of the graph
// without a resource file, each with the todo that gives it one (or why it
// has none): a package that gets its file fails here until it is mounted,
// as Tom Forge's RA tests hold its list.
//
// The assembly reads a few JSON files; a minute is a hang.
@Timeout(Duration(minutes: 1))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_testkit/resource_mounts.dart';

const _tomCore =
    "Tom Core's own widgets: their captions are global keys with a built-in "
    'English wording, translated at the top level of the file (i18n.md § 3), '
    'no package mount';

/// The packages the application shows that have no resource file yet, with
/// the todo that gives each one (webwork quest), or why it has none.
const _notYetMounted = <String, String>{
  'tom_ai_trail_ui': '05d_woneb9',
  'tom_credentials_ui': '05d_woneb8',
  'tom_dart_analysis': '05d_woneb10',
  'tom_dart_editor': '05d_woneb10',
  'tom_editors_shared': '05d_woneb4',
  'tom_file_editors': '05d_woneb11',
  'tom_file_session_ui': 'the sweep 11_woneb0',
  'tom_flutter_ui': _tomCore,
  'tom_flutter_ui_forms': _tomCore,
  'tom_forge_kit': '05d_woneb4',
  'tom_host_ui': '05d_woneb8',
  'tom_md_editor': '05d_woneb10',
  'tom_sync_ui': '05d_woneb8',
  'tom_text_highlight': 'the sweep 11_woneb0',
  'tom_ui_controls': 'the sweep 11_woneb0',
  'tom_ui_support': '05d_woneb8',
  'tom_ui_testing':
      'test support (the golden harness), named by the tests only, shows '
      'nothing in the product',
  'tom_webwork_calendars': 'the sweep 11_woneb0',
  'tom_webwork_desktop': 'the sweep 11_woneb0',
  'tom_webwork_file_drop': 'the sweep 11_woneb0',
  'tom_webwork_passwords': 'the sweep 11_woneb0',
  'tom_webwork_todos': 'the sweep 11_woneb0',
  'tom_webwork_views': 'the sweep 11_woneb0',
  'tom_webwork_workspace': 'the sweep 11_woneb0',
  'tom_yaml_editor': '05d_woneb10',
};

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

  test('RA-2, RA-3: every package with a file is mounted, the rest listed', () {
    final findings = webworkResourceMounts('.').findings(_notYetMounted);
    expect(findings, isEmpty, reason: findings.join('\n'));
  });
}
