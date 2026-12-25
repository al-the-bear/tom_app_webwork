/// The compiled form of the `## Example` section in `../README.md`.
///
/// Every `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
library;

import 'package:material_ui/material_ui.dart';
import 'package:tom_webwork_webforge/webforge.dart';

/// Webforge over [dataDirectory], opening [arguments] as the command line
/// does: Tom Forge whole, with the Webwork module added as an extension.
Widget webforge(String dataDirectory, List<String> arguments) => WebforgeApp(
  launch: WebforgeLaunch.parse(arguments),
  extensions: webforgeExtensions(dataDirectory: dataDirectory),
);
