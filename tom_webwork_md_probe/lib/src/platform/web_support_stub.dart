/// Outside the web: the page talks through the webview's JavaScript handler,
/// and HTML is loaded as data.
library;

/// A same-origin URL holding [html]; only the web build has one.
String? blobUrlFor(String html) => null;

/// A page → host message posted to the parent window (the web build).
class ParentMessage {
  const ParentMessage(this.panel, this.channel, this.json, [this.source]);
  final String panel;
  final String channel;
  final String json;

  /// The page's window (the web build): where the host's messages go.
  final Object? source;
}

/// Posts [message] to the page's window [source] (the web build).
void postToWindow(Object source, Map<String, Object?> message) =>
    throw UnsupportedError('Only the web build posts to a window');

/// The page messages posted to this window; none outside the web.
Stream<ParentMessage> parentMessages() => const Stream.empty();

/// Memory of this process in bytes, where the platform tells it.
int? processRss() => null;

/// The web build's JavaScript heap in use, or null elsewhere.
int? jsHeapBytes() => null;

/// The web build asked for route 2 (`&route=2`).
bool route2Requested() => false;

/// The web build started by tool/run_probe.py (`?tom_md_probe_web=1`).
bool webRunRequested() => false;

/// Hands one log line to tool/run_probe.py's server (the web build).
void postLogLine(String line) {}
