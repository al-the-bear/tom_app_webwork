/// The web build: the page is an iframe of this page, loaded from a blob URL
/// (same origin, no size limit — a `data:` URL is capped near 2 MB, and the
/// page with its libraries is larger), and it posts its messages to this
/// window.
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

String? blobUrlFor(String html) {
  final blob = web.Blob(
    [html.toJS].toJS,
    web.BlobPropertyBag(type: 'text/html'),
  );
  return web.URL.createObjectURL(blob);
}

class ParentMessage {
  const ParentMessage(this.panel, this.channel, this.json, [this.source]);
  final String panel;
  final String channel;
  final String json;
  final Object? source;
}

void postToWindow(Object source, Map<String, Object?> message) {
  (source as web.Window).postMessage(message.jsify(), '*'.toJS);
}

Stream<ParentMessage> parentMessages() => web.window.onMessage
    .where((e) {
      final data = e.data;
      return data != null &&
          data.isA<JSObject>() &&
          (data as JSObject).has('__tomMdProbe');
    })
    .map((e) {
      final data = e.data as JSObject;
      return ParentMessage(
        (data.getProperty('__tomMdProbe'.toJS) as JSString).toDart,
        (data.getProperty('channel'.toJS) as JSString).toDart,
        (data.getProperty('json'.toJS) as JSString).toDart,
        e.source,
      );
    });

int? processRss() => null;

/// The page's JavaScript heap in use (Chrome's `performance.memory`), or null.
int? jsHeapBytes() {
  final memory = web.window.performance.getProperty<JSObject?>('memory'.toJS);
  if (memory == null) return null;
  final used = memory.getProperty<JSNumber?>('usedJSHeapSize'.toJS);
  return used?.toDartInt;
}

/// The web build asked for route 2 (`&route=2`).
bool route2Requested() => web.window.location.search.contains('route=2');

bool webRunRequested() =>
    web.window.location.search.contains('tom_md_probe_web=1');

/// Lines go to the server in order: each waits for the one before.
Future<void> _posted = Future.value();

void postLogLine(String line) {
  if (!webRunRequested()) return;
  _posted = _posted.then(
    (_) => web.window
        .fetch(
          '/probe-log'.toJS,
          web.RequestInit(method: 'POST', body: line.toJS),
        )
        .toDart
        .then((_) {}, onError: (_) {}),
  );
}
