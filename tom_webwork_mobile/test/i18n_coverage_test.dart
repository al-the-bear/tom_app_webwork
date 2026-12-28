// The application's own texts and its code agree (the workspace guideline
// i18n.md section 7): every id the code names is in
// lib/resources/tom_webwork_mobile_en.json, no entry is unused, and no
// user-visible literal is left, with Webwork's carriers
// (tom_webwork_testkit). The allowed literals say why they are not
// translated.
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_testkit/text_coverage.dart';

const _productName =
    'the product name, the same in every language (the app title the '
    'platform shows in its task switcher)';

void main() {
  test('texts and code agree', () {
    expectWebworkTextCoverage(
      'tom_webwork_mobile',
      allowedLiterals: const [
        AllowedLiteral(
          file: 'lib/main.dart',
          text: 'Webwork',
          reason: _productName,
        ),
      ],
    );
  });
}
