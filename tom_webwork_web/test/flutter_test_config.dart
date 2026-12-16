// `flutter test` runs `testExecutable` before every suite of this package:
// it installs the application's assembled texts and authorization file
// (buildkit :tom-resources, assets/resources/tom_webwork_web_en.json and
// tom_webwork_web_auth.json) before each test, as lib/main.dart does before
// the first widget (the workspace guidelines i18n.md section 8 and
// ui_authorization.md section 7). A test that installs its own replaces them
// for itself.
//
// On the VM only: the browser suite under test/browser runs on Chrome
// (`flutter test --platform chrome`), where the test asset bundle is not
// served and the load never completes. There an empty provider is installed
// instead, so a component that reads texts — the shell's formatting group,
// the rich-text editor's tool bar — shows its ids rather than failing; none
// of the browser tests checks a component's words.
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart'
    show TomTextResourceProvider;
import 'package:tom_webwork_ui/tom_webwork_ui.dart'
    show webworkInstallAuthorization, webworkInstallTextResources;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  if (!kIsWeb) {
    TestWidgetsFlutterBinding.ensureInitialized();
    setUp(() async {
      await webworkInstallTextResources(
        'assets/resources/tom_webwork_web_en.json',
      );
      await webworkInstallAuthorization(
        'assets/resources/tom_webwork_web_auth.json',
      );
    });
  } else {
    setUp(
      () => TomTextResourceProvider.setAppResourceProvider(
        TomTextResourceProvider.from(const {}),
      ),
    );
  }
  await testMain();
}
