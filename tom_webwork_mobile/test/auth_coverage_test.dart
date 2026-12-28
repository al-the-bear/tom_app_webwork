// The application's authorization declarations and its code agree (the
// workspace guideline ui_authorization.md section 8): the chooser of the
// app's folder (lib/src/sandbox_files.dart) declares its elements in
// lib/resources/tom_webwork_mobile_auth.json, and the code names no other.
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_testkit/text_coverage.dart';

void main() {
  test('authorization declarations and code agree', () {
    expectWebworkAuthCoverage('tom_webwork_mobile');
  });
}
