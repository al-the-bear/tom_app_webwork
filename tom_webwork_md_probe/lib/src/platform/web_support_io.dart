/// Desktop and mobile: the page talks through the webview's JavaScript
/// handler, and HTML is loaded as data.
library;

import 'dart:io';

export 'web_support_stub.dart'
    show
        ParentMessage,
        blobUrlFor,
        jsHeapBytes,
        parentMessages,
        postLogLine,
        postToWindow,
        route2Requested,
        webRunRequested;

/// The resident memory of this process (the Flutter app; the webview's own
/// processes are measured from outside, tool/run_probe.sh).
int? processRss() => ProcessInfo.currentRss;
