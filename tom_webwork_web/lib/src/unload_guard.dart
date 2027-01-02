/// D4 §4.5 in a browser: the page's `beforeunload` guard.
///
/// A tab has no exit request the shell can answer with its own dialogs — the
/// desktop's `AppLifecycleListener.onExitRequested` never fires here — so the
/// only warning a browser build can give is the browser's own "Leave site?"
/// prompt, raised by cancelling `beforeunload`. It cannot say which kind of
/// work is at risk and it always lets the user leave, which is exactly right
/// for the journal half of D4 §4.5 and the best a page can do for the unsaved
/// half.
///
/// Conditional import, for the reason `download.dart` gives: a library that
/// imports `package:web` does not compile on the VM.
library;

import 'unload_guard_stub.dart'
    if (dart.library.js_interop) 'unload_guard_web.dart';

/// Makes the page ask before it unloads whenever [atRisk] answers true, and
/// returns the function that removes the guard. A no-op off the web.
void Function() installUnloadGuard(bool Function() atRisk) =>
    installUnloadGuardImpl(atRisk);
