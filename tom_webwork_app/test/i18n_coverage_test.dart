// The application's own texts and its code agree (the workspace guideline
// i18n.md section 7): every id the code names is in
// lib/resources/tom_webwork_app_en.json, no entry is unused, and no
// user-visible literal is left, with Webwork's carriers
// (tom_webwork_testkit). The allowed literals say why they are not
// translated.
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_testkit/text_coverage.dart';

const _productName =
    'the product name, the same in every language (the window title, the '
    'file-type name of the open dialog)';
const _revisionMessage =
    'a revision message the device settings file records with a write, as a '
    'commit message is: read in its history, not shown in the UI';

void main() {
  test('texts and code agree', () {
    expectWebworkTextCoverage(
      'tom_webwork_app',
      allowedLiterals: const [
        AllowedLiteral(
          file: 'lib/main.dart',
          text: 'Webwork',
          reason: _productName,
        ),
        AllowedLiteral(
          file: 'lib/src/local_file_actions.dart',
          text: 'Webwork',
          reason: _productName,
        ),
        AllowedLiteral(
          file: 'lib/main.dart',
          text: 'Record the Webwork diagnostics log location',
          reason: _revisionMessage,
        ),
        AllowedLiteral(
          file: 'lib/src/diagnostics_log.dart',
          text: 'Set the Webwork diagnostics log level',
          reason: _revisionMessage,
        ),
      ],
    );
  });
}
