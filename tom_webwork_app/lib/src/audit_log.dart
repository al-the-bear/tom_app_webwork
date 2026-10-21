/// The desktop binding of the D35 §6 audit trail.
library;

import 'dart:io';

import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Opens the audit stream under [dataDirectory]'s `audit/` folder.
///
/// A folder of its own rather than a path inside the device medium: opening
/// the stream lists its medium, and the data directory also holds the D3 §3
/// cache, whose listing is the size of the cache.
Future<AgentFileAuditLog> openWebworkAuditLog(String dataDirectory) async {
  final directory = Directory('$dataDirectory/audit');
  await directory.create(recursive: true);
  return webworkOpenAuditLog(TomDirectoryBundleMedium(directory));
}
