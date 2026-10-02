/// The browser-local [WebworkBundleMedium] this root keeps its D3 §4 commit journal
/// in, selected at compile time.
///
/// IndexedDB (`IndexedDbBundleMedium`): bytes stored as they are, a quota that
/// is a share of the disk rather than a few megabytes, and a refused write
/// that surfaces as an error the sync engine reports instead of a commit that
/// disappears (woneprpd157).
///
/// The conditional import is what lets this package be tested. A library that
/// imports `package:web` does not compile on the VM, so a `flutter test` of the
/// composition root would fail to load before asserting anything; off-web the
/// stub supplies an in-memory medium instead, which is the truthful stand-in
/// because off-web there is no browser storage to be durable in.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'session_storage_stub.dart'
    if (dart.library.js_interop) 'session_storage_web.dart';

/// The medium holding [namespace]'s durable state for this origin.
WebworkBundleMedium openBrowserMedium(String namespace) =>
    openBrowserMediumImpl(namespace);
