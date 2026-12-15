// `flutter test` runs `testExecutable` before every suite of this package:
// it installs the application's assembled texts (buildkit :tom-resources,
// assets/resources/tom_webwork_web_en.json) before each test, as lib/main.dart
// does before the first widget (the workspace guideline i18n.md, sections 7
// and 8). A test that installs texts of its own replaces them for itself.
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
    show webworkInstallTextResources;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  if (!kIsWeb) {
    TestWidgetsFlutterBinding.ensureInitialized();
    setUp(
      () => webworkInstallTextResources(
        'assets/resources/tom_webwork_web_en.json',
      ),
    );
  } else {
    setUp(
      () => TomTextResourceProvider.setAppResourceProvider(
        TomTextResourceProvider.from(const {}),
      ),
    );
  }
  await testMain();
}
