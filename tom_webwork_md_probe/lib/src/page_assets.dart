/// The MD Browser page composed from this probe's assets into one HTML
/// string a webview loads with `loadData`.
///
/// `assets/page/index.html` is the page as the extension composes it
/// (tool/copy_page.cjs), with `tomasset:<path>` for each of its files. Loading
/// those by URL differs on every platform (a `file:` URL, an Android asset, an
/// iframe of the web build), so they are inlined instead: every stylesheet as
/// a `<style>`, every script as an inline script, the codicon font as a data
/// URI. Before the page's scripts run, the host bridge publishes
/// `window.__tomVscodeApi` (lib/src/bridge_script.dart), the theme defines the
/// `--vscode-*` variables the page's styles read, and `window.__INIT__`
/// carries the protocol version and the capabilities.
library;

import 'dart:convert';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'bridge_script.dart';

/// The protocol version this host speaks
/// (`doc/md_browser_page_protocol.md`, section 2).
const int mdBrowserProtocolVersion = 1;

/// Every capability a host may declare (page protocol section 3).
const List<String> mdBrowserCapabilities = [
  'editing',
  'reviewMarks',
  'teamReview',
  'assists',
  'askBar',
  'navigation',
];

/// The theme variables this host defines: the extension's test host's dark
/// set.
const String probeTheme = ''':root {
    --vscode-font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
    --vscode-font-size: 13px;
    --vscode-editor-font-family: Menlo, Consolas, monospace;
    --vscode-foreground: #cccccc;
    --vscode-descriptionForeground: #9d9d9d;
    --vscode-editor-background: #1f1f1f;
    --vscode-editor-foreground: #cccccc;
    --vscode-sideBar-background: #181818;
    --vscode-panel-border: #2b2b2b;
    --vscode-input-background: #313131;
    --vscode-input-foreground: #cccccc;
    --vscode-input-border: #3c3c3c;
    --vscode-dropdown-background: #313131;
    --vscode-dropdown-foreground: #cccccc;
    --vscode-dropdown-border: #3c3c3c;
    --vscode-button-background: #0078d4;
    --vscode-button-foreground: #ffffff;
    --vscode-textLink-foreground: #4daafc;
    --vscode-textCodeBlock-background: #2b2b2b;
    --vscode-textBlockQuote-background: #2b2b2b;
    --vscode-textBlockQuote-border: #616161;
    --vscode-focusBorder: #0078d4;
}
body { background: var(--vscode-editor-background); color: var(--vscode-foreground); font-family: var(--vscode-font-family); font-size: var(--vscode-font-size); }''';

const String _assetRoot = 'assets/page/';
const String _initSentinel = '{"__tomProbeInit":true}';

/// The page's template and files, read once.
class PageAssets {
  PageAssets._(this._template, this._files);

  final String _template;
  final Map<String, String> _files;

  /// Reads `assets/page/` from [bundle].
  static Future<PageAssets> load([AssetBundle? bundle]) async {
    final assets = bundle ?? rootBundle;
    final template = await assets.loadString('${_assetRoot}index.html');
    final files = <String, String>{};
    for (final match in RegExp(
      r'tomasset:([A-Za-z0-9_./-]+)',
    ).allMatches(template)) {
      final name = match.group(1)!;
      if (files.containsKey(name)) continue;
      var text = await assets.loadString('$_assetRoot$name');
      if (name == 'vendor/codicon.css') {
        final font = await assets.load('${_assetRoot}vendor/codicon.ttf');
        final data = base64Encode(font.buffer.asUint8List());
        text = text.replaceAll(
          RegExp(r'url\("\./codicon\.ttf[^"]*"\)'),
          'url("data:font/ttf;base64,$data")',
        );
      }
      files[name] = text;
    }
    return PageAssets._(template, files);
  }

  /// The bytes of the page's own files (scripts, styles, the font).
  int get assetBytes =>
      _files.values.fold(0, (sum, text) => sum + utf8.encode(text).length);

  /// The page for one panel: the files inlined, the host bridge, the theme
  /// and the first-paint data with [capabilities] (and [content], an
  /// `mdContent` message, when given).
  String compose({
    List<String> capabilities = mdBrowserCapabilities,
    Map<String, Object?>? content,
    String panelId = 'panel',
    bool toParent = false,
  }) {
    var html = _template;
    html = html.replaceAllMapped(
      RegExp(r'<link href="tomasset:([^"]+)" rel="stylesheet" ?/?>'),
      (m) =>
          '<style data-asset="${m.group(1)}">\n${_files[m.group(1)]}\n</style>',
    );
    html = html.replaceAllMapped(
      RegExp(r'<script src="tomasset:([^"]+)"([^>]*)></script>'),
      // A `</script>` inside a script ends the element: escape it.
      (m) =>
          '<script${m.group(2)} data-asset="${m.group(1)}">\n'
          '${_files[m.group(1)]!.replaceAll('</script', r'<\/script')}\n</script>',
    );
    final init = <String, Object?>{
      'protocolVersion': mdBrowserProtocolVersion,
      'capabilities': capabilities,
      'content': ?content,
    };
    if (!html.contains(_initSentinel)) {
      throw StateError(
        'assets/page/index.html carries no first-paint sentinel',
      );
    }
    html = html.replaceFirst(
      _initSentinel,
      jsonEncode(init).replaceAll('<', r'<'),
    );
    final head =
        '<style id="tomHostTheme">\n$probeTheme\n</style>\n'
        '<script nonce="tom-md-probe">\n${bridgeScript(panelId, toParent: toParent)}\n</script>';
    return html.replaceFirstMapped(
      RegExp(r'<head[^>]*>', caseSensitive: false),
      (m) => '${m.group(0)}\n$head',
    );
  }
}
