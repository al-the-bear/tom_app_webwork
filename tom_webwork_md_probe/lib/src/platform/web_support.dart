/// What differs between the web build and the others.
library;

export 'web_support_stub.dart'
    if (dart.library.js_interop) 'web_support_web.dart'
    if (dart.library.io) 'web_support_io.dart';
