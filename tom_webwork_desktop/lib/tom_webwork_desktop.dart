/// Webwork's desktop host capabilities, shared by both desktop hosts.
///
/// The standalone application (`tom_webwork_app`) and the Tom Forge adapter
/// (`tom_webwork_forge`) run on the same machine class and owe the user the
/// same things: settings and remembered keys that outlive the process, and a
/// clipboard bound to the runners' channel. Those answers live here once, so
/// the two hosts bind one implementation rather than two copies. The print
/// path and the clipboard implementations themselves are `tom_reusable_ui`'s
/// (`package:tom_reusable_ui/desktop.dart`).
///
/// The D11 collaboration stores are built here as well — the store factory,
/// the §4.2 container converter and the D28 §9 sync-unit factory — because
/// both desktop hosts hand their annotation controller the same three
/// builders, and one builder with two callers is the shape the seam audit
/// names this package for (D11-5). They build what a controller has already
/// chosen; the *choice* stays with the controller and the settings pin.
///
/// The D3 §5 wave-1 storage tiers are built here on the same terms
/// (`webworkDesktopStorageTiers`): both desktop hosts register the local
/// filesystem and GitHub over the D3 §3 device cache, and one builder with
/// two callers is what keeps a tier from existing in one host's list and not
/// the other's (woneqrc1).
///
/// The D34 §4.1 formula backend a desktop root chooses before its first frame
/// (`selectWebworkFormulaBackend`, from the device's settings) and the D35 §6
/// audit stream it opens (`openWebworkAuditLog`) are here for the same
/// reason: both desktop roots — the standalone app and Webforge — call them.
///
/// The settings binding and the collaboration sync-unit factory are also
/// reachable through `portable.dart`, which needs no `dart:io`: the browser
/// root binds the same `WebworkAppSettings` over a container in IndexedDB,
/// unlocked by a passphrase per session (kpass2).
///
/// What is **not** here is anything a composition root decides on its own —
/// no codec registration, no AI transport, no choice of collaboration
/// backend. A host still states what its build contains — it is the root
/// that calls the formula-backend selection or does not; this package
/// supplies capabilities it binds, and builds what both hosts have already
/// decided to register.
library;

export 'src/annotation_stores.dart';
export 'src/app_settings.dart';
export 'src/audit_log.dart';
export 'src/clipboard_channel.dart';
export 'src/collaboration_sync_units.dart';
export 'src/device_binding.dart';
export 'src/device_cache.dart';
export 'src/formula_backend.dart';
export 'src/secret_store.dart';
export 'src/storage_tiers.dart';
export 'src/trail_directory.dart';
