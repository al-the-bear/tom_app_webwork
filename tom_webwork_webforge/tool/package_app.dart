/// Release build of Webforge: `flutter build`, then the standalone AI server's
/// source beside the executable, then the check that the build carries exactly
/// that source (`package:tom_webwork_ai/packaging.dart`, which the
/// standalone application runs too).
///
/// ```bash
/// cd tom_webwork_webforge
/// dart run tool/package_app.dart macos
/// dart run tool/package_app.dart --verify
/// ```
library;

import 'dart:io';

import 'package:tom_webwork_ai/packaging.dart';

Future<void> main(List<String> args) async =>
    exit(await webworkPackageDesktopApp(args));
