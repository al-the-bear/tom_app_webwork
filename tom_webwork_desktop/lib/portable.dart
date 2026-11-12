/// The half of Webwork's host capabilities that needs no `dart:io`.
///
/// `WebworkAppSettings` — the KDBX settings container with its groups, the
/// §1.4 key handling and the `tokens` group's token source — and the D28 §9
/// sync-unit factory for a collaboration container are the same on every
/// root that keeps settings and collaboration files. The desktop roots reach
/// them through the package's default entry point; the browser root, whose
/// settings container sits in IndexedDB under a passphrase typed once per
/// session (D3 §1.4), imports this one, which links under dart2js because it
/// exports nothing that touches a file system, a secret store or a process.
library;

export 'src/app_settings.dart';
export 'src/collaboration_sync_units.dart';
