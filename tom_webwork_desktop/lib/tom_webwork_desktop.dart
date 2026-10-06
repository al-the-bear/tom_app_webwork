/// Webwork's desktop host capabilities, shared by both desktop hosts.
///
/// The standalone application (`tom_webwork_app`) and the Tom Forge adapter
/// (`tom_webwork_forge`) run on the same machine class and owe the user the
/// same things: settings and remembered keys that outlive the process, a print
/// path, and a clipboard that carries both D5 §7 flavors. Those answers live
/// here once, so the two hosts bind one implementation rather than two copies.
///
/// The D11 collaboration stores are built here as well — the store factory,
/// the §4.2 container converter and the D28 §9 sync-unit factory — because
/// both desktop hosts hand their annotation controller the same three
/// builders, and one builder with two callers is the shape the seam audit
/// names this package for (D11-5). They build what a controller has already
/// chosen; the *choice* stays with the controller and the settings pin.
///
/// What is **not** here is anything a composition root decides — no storage
/// backend list, no codec registration, no AI transport. A host still states
/// what its build contains; this package supplies capabilities it binds.
library;

export 'src/annotation_stores.dart';
export 'src/app_settings.dart';
export 'src/desktop_print.dart';
export 'src/protected_clipboard.dart';
export 'src/rich_clipboard.dart';
export 'src/secret_store.dart';
