/// The in-memory CAS remote, shared with `tom_webwork_core`.
///
/// One line, for the reason the two helpers in `tom_webwork_app/test/support/`
/// are one line each: the thing being shared is a *fixture with semantics* —
/// head-guarded commits, per-device reachability switches, a recorded changeset
/// trail — and a second implementation of it would be a second model of D3
/// §2.3. This is the **fourth** helper reached this way; `woneprpd77` owns the
/// proper fix.
///
/// It compiles here because `memory_remote.dart` needs only `dart:convert`,
/// `dart:typed_data` and `package:tom_webwork_core`.
// intentionally-not-discovered: a re-export, declaring no tests of its own.
library;

export '../../../tom_webwork_core/test/support/memory_remote.dart';
