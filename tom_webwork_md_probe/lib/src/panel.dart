/// One MD Browser panel: a webview of the fork showing the page, its Dart
/// host, and the two channels between them.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'host.dart';
import 'platform/page_file.dart';
import 'platform/web_support.dart';

/// Print what happens to the panels (`--dart-define=PROBE_VERBOSE=true`, and
/// always in a debug build).
const bool probeVerbose = bool.fromEnvironment('PROBE_VERBOSE') || kDebugMode;

/// One verbose line: printed, and on the web posted to tool/run_probe.py.
void probeLog(String line) {
  debugPrint(line);
  postLogLine(line);
}

/// How a panel's page is loaded, which differs by platform.
enum PageLoad {
  /// `loadData`: macOS, iOS, Android, Linux.
  data,

  /// A file URL: Windows, where WebView2's `NavigateToString` refuses more
  /// than 2 MB and the composed page is larger.
  file,

  /// A same-origin blob URL: the web, where an iframe's `data:` URL is
  /// capped near 2 MB.
  blob,
}

/// The load path of this platform.
PageLoad get platformPageLoad {
  if (kIsWeb) return PageLoad.blob;
  if (defaultTargetPlatform == TargetPlatform.windows) return PageLoad.file;
  return PageLoad.data;
}

/// One panel's state, which the measurement runner drives.
class PanelSlot {
  PanelSlot({required this.id, required this.html, required this.host});

  final String id;
  final String html;
  final ProbeHost host;
  final Stopwatch sinceCreated = Stopwatch()..start();

  InAppWebViewController? controller;
  final _created = Completer<void>();
  final _probe = StreamController<Map<String, Object?>>.broadcast();

  /// When the page posted `webviewReady`, from the panel's creation.
  Duration? readyAfter;

  /// Page → host bytes received, and messages.
  int pageBytes = 0;

  /// The webview exists and its handlers are registered.
  Future<void> get created => _created.future;

  /// The hooks' reports (`window.__tomProbe` → `tomProbe`).
  Stream<Map<String, Object?>> get probe => _probe.stream;

  /// Errors the page wrote to its console.
  final List<String> consoleErrors = [];

  void onCreated(InAppWebViewController c) {
    controller = c;
    if (!_created.isCompleted) _created.complete();
  }

  /// A page → host message arrived on [channel] as [json].
  bool _disposed = false;

  void receive(String channel, String json) {
    // A message the page posted while its panel was closing.
    if (_disposed) return;
    final value = jsonDecode(json);
    if (value is! Map) return;
    final message = value.cast<String, Object?>();
    if (channel == 'tomProbe') {
      _probe.add(message);
      return;
    }
    if (probeVerbose) probeLog('PROBE_DEBUG $id page ${message['type']}');
    pageBytes += json.length;
    if (message['type'] == 'webviewReady') {
      readyAfter ??= sinceCreated.elapsed;
    }
    unawaited(host.handle(message, bytes: json.length));
  }

  /// The page's window on the web, where the host's messages are posted
  /// (the fork's `evaluateJavascript` does not reach into its sandboxed
  /// iframe); learnt from the page's first message.
  Object? webWindow;

  /// Sends [message] to the page as a `message` event.
  Future<void> post(Map<String, Object?> message) async {
    await created;
    if (kIsWeb && webWindow != null) {
      postToWindow(webWindow!, message);
      return;
    }
    final json = jsonEncode(message);
    await controller!.evaluateJavascript(
      source: 'window.postMessage($json, "*"); void 0;',
    );
  }

  /// Calls the hook `window.__tomProbe[name](...args)`.
  Future<void> call(String name, [List<Object?> args = const []]) =>
      post({'__tomProbeCall': name, 'args': args});

  /// The next hook report of [kind] (and [where]), within [timeout].
  Future<Map<String, Object?>> next(
    String kind, {
    bool Function(Map<String, Object?>)? where,
    Duration timeout = const Duration(seconds: 60),
  }) => probe
      .firstWhere((m) => m['kind'] == kind && (where?.call(m) ?? true))
      .timeout(timeout);

  Future<void> dispose() async {
    _disposed = true;
    await _probe.close();
    await host.dispose();
  }
}

/// The webview of a [PanelSlot].
class ProbePanelView extends StatefulWidget {
  const ProbePanelView({super.key, required this.slot});

  final PanelSlot slot;

  @override
  State<ProbePanelView> createState() => _ProbePanelViewState();
}

class _ProbePanelViewState extends State<ProbePanelView> {
  late final URLRequest? _request;
  late final InAppWebViewInitialData? _data;

  @override
  void initState() {
    super.initState();
    final html = widget.slot.html;
    switch (platformPageLoad) {
      case PageLoad.data:
        _request = null;
        _data = InAppWebViewInitialData(
          data: html,
          baseUrl: WebUri('https://probe.tom.local/'),
        );
      case PageLoad.file:
        _request = URLRequest(url: WebUri(writePageFile(widget.slot.id, html)));
        _data = null;
      case PageLoad.blob:
        _request = URLRequest(url: WebUri(blobUrlFor(html)!));
        _data = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final slot = widget.slot;
    return InAppWebView(
      initialData: _data,
      initialUrlRequest: _request,
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        isInspectable: kDebugMode,
        allowFileAccessFromFileURLs: true,
        allowUniversalAccessFromFileURLs: true,
        supportZoom: false,
        transparentBackground: false,
      ),
      onWebViewCreated: (controller) {
        controller.addJavaScriptHandler(
          handlerName: 'tomPage',
          callback: (data) {
            try {
              slot.receive('tomPage', _firstArg(data));
            } on Object catch (e, st) {
              probeLog('PROBE_DEBUG receive failed: $e\n$st');
            }
            return null;
          },
        );
        controller.addJavaScriptHandler(
          handlerName: 'tomProbe',
          callback: (data) {
            try {
              slot.receive('tomProbe', _firstArg(data));
            } on Object catch (e, st) {
              probeLog('PROBE_DEBUG receive failed: $e\n$st');
            }
            return null;
          },
        );
        if (probeVerbose) probeLog('PROBE_DEBUG ${slot.id} created');
        slot.onCreated(controller);
      },
      onLoadStop: (controller, url) {
        if (probeVerbose) probeLog('PROBE_DEBUG ${slot.id} loaded $url');
      },
      onReceivedError: (controller, request, error) {
        slot.consoleErrors.add('load: ${error.description}');
        if (probeVerbose) {
          probeLog('PROBE_DEBUG ${slot.id} load error ${error.description}');
        }
      },
      onConsoleMessage: (controller, message) {
        if (message.messageLevel == ConsoleMessageLevel.ERROR) {
          slot.consoleErrors.add(message.message);
        }
      },
    );
  }
}

/// The first argument of a JavaScript handler call: this fork passes a
/// [JavaScriptHandlerFunctionData], older versions the arguments' list.
String _firstArg(Object? data) {
  final args = data is JavaScriptHandlerFunctionData
      ? data.args
      : data is List
      ? data
      : const <Object?>[];
  return args.isEmpty ? '' : '${args.first}';
}
