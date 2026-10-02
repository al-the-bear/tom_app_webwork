/// Webwork's desktop host capabilities, shared by both desktop hosts.
///
/// The standalone application (`tom_webwork_app`) and the Tom Forge adapter
/// (`tom_webwork_forge`) run on the same machine class and owe the user the
/// same things: settings and remembered keys that outlive the process, a print
/// path, and a clipboard that carries both D5 §7 flavors. Those answers live
/// here once, so the two hosts bind one implementation rather than two copies.
///
/// What is **not** here is anything a composition root decides — no storage
/// backend list, no annotation store, no codec registration. A host still
/// states what its build contains; this package supplies capabilities it binds.
library;

export 'src/app_settings.dart';
export 'src/desktop_print.dart';
export 'src/protected_clipboard.dart';
export 'src/rich_clipboard.dart';
export 'src/secret_store.dart';
