/// The VM half of `unload_guard.dart`: there is no page to unload.
library;

void Function() installUnloadGuardImpl(bool Function() atRisk) => () {};
