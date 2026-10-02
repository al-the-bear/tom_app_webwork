/// The desktop binding of the D35 §6 audit trail.
library;

import 'dart:io';

import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';

/// Opens the audit stream under [dataDirectory]'s `audit/` folder.
///
/// A folder of its own rather than a path inside the device medium: opening
/// the stream lists its medium, and the data directory also holds the D3 §3
/// cache, whose listing is the size of the cache.
Future<WebworkMediumAuditLog> openWebworkAuditLog(String dataDirectory) async {
  final directory = Directory('$dataDirectory/audit');
  await directory.create(recursive: true);
  return WebworkMediumAuditLog.open(WebworkDirectoryBundleMedium(directory));
}
