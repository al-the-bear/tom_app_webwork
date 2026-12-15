// `flutter test` runs `testExecutable` before every suite of this package:
// it installs the application's assembled texts (buildkit :tom-resources,
// assets/resources/tom_webwork_app_en.json) before each test, as lib/main.dart does
// before the first widget (the workspace guideline i18n.md, sections 7 and
// 8). A test that installs texts of its own replaces them for itself.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart'
    show webworkInstallTextResources;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () =>
        webworkInstallTextResources('assets/resources/tom_webwork_app_en.json'),
  );
  await testMain();
}
