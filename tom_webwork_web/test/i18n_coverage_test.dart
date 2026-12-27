// The application's own texts and its code agree (the workspace guideline
// i18n.md section 7): every id the code names is in
// lib/resources/tom_webwork_web_en.json, no entry is unused, and no
// user-visible literal is left, with Webwork's carriers
// (tom_webwork_testkit). The allowed literal says why it is not translated.
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_testkit/text_coverage.dart';

void main() {
  test('texts and code agree', () {
    expectWebworkTextCoverage(
      'tom_webwork_web',
      allowedLiterals: const [
        AllowedLiteral(
          file: 'lib/main.dart',
          text: 'Webwork',
          reason:
              'the product name, the same in every language (the page '
              'title)',
        ),
        AllowedLiteral(
          file: 'lib/main.dart',
          text: 'Record the recent Webwork documents',
          reason:
              'the device file\'s commit message in IndexedDB, read by no '
              'one (the desktop binding writes the same one)',
        ),
        AllowedLiteral(
          file: 'lib/main.dart',
          text: 'Record what the Webwork areas gather',
          reason:
              'the device file\'s commit message in IndexedDB, read by no '
              'one (the desktop binding writes the same one)',
        ),
        AllowedLiteral(
          file: 'lib/main.dart',
          text: 'Record the Webwork overlay cluster',
          reason:
              'the device file\'s commit message in IndexedDB, read by no '
              'one (the desktop binding writes the same one)',
        ),
        AllowedLiteral(
          file: 'lib/main.dart',
          text: 'Reset the Webwork workspace layout',
          reason:
              'the device file\'s commit message in IndexedDB, read by no '
              'one (the desktop binding writes the same one)',
        ),
      ],
    );
  });
}
