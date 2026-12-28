/// The compiled form of the `## Example` section in `../README.md`.
///
/// The `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
library;

import 'package:material_ui/material_ui.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_webwork_mobile/main.dart';

/// The application over the two folders a phone gives it: its own data
/// folder (settings, journal, cache) and the user's documents folder.
Widget webworkOnAPhone({
  required String dataDirectory,
  required String documentsDirectory,
}) => WebworkMobileApp(
  dataDirectory: dataDirectory,
  documentsDirectory: documentsDirectory,
  auditLog: AgentMemoryAuditLog(),
);
