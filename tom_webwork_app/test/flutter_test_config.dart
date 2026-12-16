// `flutter test` runs `testExecutable` before every suite of this package:
// it installs the application's assembled texts and authorization file
// (buildkit :tom-resources, assets/resources/tom_webwork_app_en.json and
// tom_webwork_app_auth.json) before each test, as lib/main.dart does before
// the first widget (the workspace guidelines i18n.md section 8 and
// ui_authorization.md section 7). A test that installs its own replaces them
// for itself.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart'
    show webworkInstallAuthorization, webworkInstallTextResources;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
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
