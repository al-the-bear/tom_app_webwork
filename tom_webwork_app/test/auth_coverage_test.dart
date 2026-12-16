// The application's authorization declarations and its code agree (the
// workspace guideline ui_authorization.md section 8): the root draws no
// interactive element of its own, so lib/resources/tom_webwork_app_auth.json
// declares none, and the code names none.
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_testkit/text_coverage.dart';

void main() {
  test('authorization declarations and code agree', () {
    expectWebworkAuthCoverage('tom_webwork_app');
  });
}
