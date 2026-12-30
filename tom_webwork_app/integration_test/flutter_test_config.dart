// `flutter test integration_test/...` runs `testExecutable` before every
// suite in this folder, as test/flutter_test_config.dart does for the unit
// tests (which this folder does not reach): it installs the application's
// assembled texts and authorization file (buildkit :tom-resources,
// assets/resources/tom_webwork_app_en.json and tom_webwork_app_auth.json)
// before each test, as lib/main.dart does before the first widget. An
// integration test pumps `WebworkApp` without `main()`, so without them the
// first component that reads a text throws.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart'
    show webworkInstallAuthorization, webworkInstallTextResources;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    await webworkInstallTextResources(
      'assets/resources/tom_webwork_app_en.json',
    );
    await webworkInstallAuthorization(
      'assets/resources/tom_webwork_app_auth.json',
    );
  });
  await testMain();
}
