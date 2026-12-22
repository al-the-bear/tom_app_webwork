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
// under `tom_forge_suite`, and Webwork's Forge module under
// `tom_webwork_forge`: their labels read as words, not ids.
//
// RA-3: every Flutter package of the application's graph that has a
// resource file is mounted in buildkit.yaml, every mount names one, and the
// packages not mounted yet are exactly those without a file, each with the
// todo that gives it one (or why it has none), as the other roots' RA-2 and
// RA-3 hold theirs.
//
// The assembly reads a few JSON files; a minute is a hang.
@Timeout(Duration(minutes: 1))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_testkit/resource_mounts.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart'
    show ForgeText, ForgeTextScope, forgeInScope;

const _tomCore =
    "Tom Core's own widgets: their captions are global keys with a built-in "
    'English wording, translated at the top level of the file (i18n.md § 3), '
    'no package mount';

const _webview =
    'a third-party webview plugin (the MD Browser component), no Tom texts';

/// The packages the application shows that have no resource file yet, with
/// the todo that gives each one (webwork quest), or why it has none.
const _notYetMounted = <String, String>{
  'flutter_inappwebview': _webview,
  'flutter_inappwebview_android': _webview,
  'flutter_inappwebview_ios': _webview,
  'flutter_inappwebview_linux': _webview,
  'flutter_inappwebview_macos': _webview,
  'flutter_inappwebview_platform_interface': _webview,
  'flutter_inappwebview_web': _webview,
  'flutter_inappwebview_windows': _webview,
  'tom_agentic_ui': '05d_woneb12',
  'tom_dart_analysis':
      'no texts of its own: the script editor it scopes is tom_dart_editor\'s '
      '(05d_woneb10 checked)',
  'tom_dart_editor': '05d_woneb20',
  'tom_file_editors': '05d_woneb11',
  'tom_file_session_ui': '05d_woneb14',
  'tom_flutter_ui': _tomCore,
  'tom_flutter_ui_forms': _tomCore,
  'tom_forge_code_editors':
      'a compatibility barrel re-exporting the three editor adapters, no '
      'texts of its own',
  'tom_forge_file_explorer':
      'not adopted by Webwork (04e_woneb9, C24): its texts are Tom Forge\'s '
      'migration (tom_forge quest)',
  'tom_forge_kit_preferences':
      'the kit\'s preference store over shared_preferences, shows nothing',
  'tom_forge_ui':
      'a barrel re-exporting the panel shell and its packages, no texts of '
      'its own',
  'tom_highlight_js':
      'highlight.js grammars for tom_text_highlight, shows nothing',
  'tom_md_docspecs': '05d_woneb19',
  'tom_md_editor': '05d_woneb19',
  'tom_md_math': '05d_woneb19',
  'tom_md_mermaid': '05d_woneb19',
  'tom_md_review': '05d_woneb19',
  'tom_office_editor': '05d_woneb13',
  'tom_office_zetaoffice': '05d_woneb13',
  'tom_pdf_editor': '05d_woneb13',
  'tom_pdf_pdfium': '05d_woneb13',
  'tom_pdf_pdfjs': '05d_woneb13',
  'tom_specs_editor':
      'the TomSpecs application; Webforge shows only its SpecFileEditor, '
      'whose texts are tom_specs_document_editor\'s (mounted)',
  'tom_text_highlight': 'the sweep 11_woneb0',
  'tom_tool_installer_ui': 'the sweep 11_woneb0',
  'tom_ui_controls': '05d_woneb14',
  'tom_ui_support':
      'no texts of its own: its notices show what the caller passes '
      '(05d_woneb8 checked)',
  'tom_webwork_calendars': 'the sweep 11_woneb0',
  'tom_webwork_desktop': 'the sweep 11_woneb0',
  'tom_webwork_file_drop': 'the sweep 11_woneb0',
  'tom_webwork_passwords': 'the sweep 11_woneb0',
  'tom_webwork_todos': 'the sweep 11_woneb0',
  'tom_webwork_views': 'the sweep 11_woneb0',
  'tom_webwork_webforge':
      'the sweep 11_woneb0 (its Open With entry for the TomSpecs editor)',
  'tom_webwork_workspace': 'the sweep 11_woneb0',
  'tom_yaml_editor': '05d_woneb18',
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

  test('RA-2: the shell\'s labels read as words under its scope', () {
    final shell = forgeInScope('shell', ForgeTextScope.new);
    expect(
      shell.resolve(const ForgeText.id('actions.commandPaletteAction.label')),
      'Command Palette',
    );
    // Webwork's Forge module, under the scope webforgeExtensions constructs
    // it in.
    final webwork = forgeInScope('tom_webwork_forge', ForgeTextScope.new);
    expect(
      webwork.resolve(const ForgeText.id('actions.extractAction.label')),
      'Extract to section',
    );
    expect(webwork.text('views.explorerView.title'), 'Webwork Explorer');
    final suite = forgeInScope('tom_forge_suite', ForgeTextScope.new);
    expect(
      suite.resolve(const ForgeText.id('actions.saveAction.label')),
      'Save',
    );
  });

  test('RA-3: every package with a file is mounted, the rest listed', () {
    final findings = webworkResourceMounts('.').findings(_notYetMounted);
    expect(findings, isEmpty, reason: findings.join('\n'));
  });
}
