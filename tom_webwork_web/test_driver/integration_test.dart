/// The driver of the browser tests in `integration_test/` (`flutter drive`
/// in Chrome, with a chromedriver listening on port 4444).
library;

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver();
