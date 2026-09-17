/// The browser-local [BundleMedium] this root keeps its D3 §4 commit journal
/// in, selected at compile time.
///
/// `localStorage` rather than IndexedDB, and the reason is the interface rather
/// than a preference: [BundleMedium] is **synchronous** — `readString`,
/// `writeString`, `delete` all return without a future — and IndexedDB has no
/// synchronous API at all. `localStorage` is the only durable browser store
/// that fits the shape the journal is written against. D3 §5's "IndexedDB" is
/// about the content *cache*, which is a different thing with a different
/// interface.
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
BundleMedium openBrowserMedium(String namespace) =>
    openBrowserMediumImpl(namespace);
