/// The D35 §6 audit trail, as Webwork binds it.
///
/// The entry, the append-only log and the per-call recording are
/// `tom_core_agentic`'s `agent_tools.dart` ([AgentAuditEntry], [AgentAuditLog],
/// [AgentAuditRecording]). What is Webwork's: the true reason recorded behind
/// a refused password section ([webworkAuditPasswordExcluded]), and the
/// device-local stream's medium — a [TomBundleMedium] of its own, filed by UTC
/// day ([webworkOpenAuditLog]).
library;

import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/tom_core_storage.dart';

/// The true deny reason for a password section (D35 §4.3): recorded here even
/// though the caller was told `E_NOT_FOUND` or `E_SUBTREE_NOT_FULLY_VISIBLE`.
const webworkAuditPasswordExcluded = 'password-excluded';

/// A [TomBundleMedium] as the store an [AgentFileAuditLog] writes into.
final class WebworkAuditMedium implements AgentAuditStore {
  WebworkAuditMedium(this.medium);

  final TomBundleMedium medium;

  @override
  Future<List<String>> listFiles() => medium.listFiles();

  @override
  Future<String> readString(String key) => medium.readString(key);

  @override
  Future<void> writeString(String key, String value) =>
      medium.writeString(key, value);

  @override
  Future<void> delete(String key) => medium.delete(key);
}

/// Opens the device-local audit stream (D35 §6.1) over [medium] — a medium
/// dedicated to it, because opening lists it.
Future<AgentFileAuditLog> webworkOpenAuditLog(
  TomBundleMedium medium, {
  Duration retention = AgentAuditLog.defaultRetention,
  DateTime Function()? clock,
}) => AgentFileAuditLog.open(
  WebworkAuditMedium(medium),
  retention: retention,
  clock: clock,
);
