/// The compiled form of the `## Example` section in `../README.md`.
///
/// The `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
library;

import 'package:flutter/material.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_passwords/tom_webwork_passwords.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void main() {
  // What the KDBX store hands the model: the secret is a protected value from
  // the moment it is read, never a String (D10 §2.3).
  final login = WebworkSection(
    id: '11111111-1111-4111-8111-111111111111',
    headline: 'Bank',
    type: WebworkSectionType.password,
    content: {
      'username': 'ada',
      'password': TomProtectedValue.of('correct horse battery staple'),
      'url': 'https://bank.example',
      'notes': 'Second factor on the phone.',
    },
  );
  final document = WebworkDocument.of(rootId: login.id, sections: [login]);

  // The shell's protected clipboard: every copy the body makes goes through
  // it, so the D3 §6 auto-clear applies. The roots bind the port; the Flutter
  // one compares text over `Clipboard`.
  final clipboard = TomProtectedClipboard(
    port: const TomFlutterClipboardPort(),
  );

  runApp(MaterialApp(
    home: Scaffold(
      body: WebworkPasswordSectionBody(
        data: WebworkContentViewContext(
          scope: WebworkRenderScope(
            document: document,
            registry: WebworkContentViewRegistry(),
            resolver: (ref) => document.sections[ref.sectionId],
          ),
          section: login,
          depth: 0,
          ancestors: {login.id},
          categories: const {},
          readOnly: true,
        ),
        clipboard: clipboard,
      ),
    ),
  ));

  // The one way to the plaintext, and the only two callers are the body's
  // reveal and its copy:
  // WebworkPasswordFields.of(login).revealPassword();
}
