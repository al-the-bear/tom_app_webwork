/// The fixture answers on its own: the staleness check names the two bundle
/// files every composition root commits. The check itself — a rebuild with
/// the bundler — is run by the two roots' suites, against their own bundles.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_testkit/tom_webwork_testkit.dart';

void main() {
  test('TESTKIT-1: the bundles checked are the SDK summary and the '
      'webwork-script scope', () {
    expect(webworkScriptSummaryFiles, [
      'sdk_summary.sum',
      'webwork-script/packages.sum',
    ]);
  });
}
