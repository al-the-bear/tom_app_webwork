# tom_webwork_md_probe

The feasibility probes of Webwork's review (idea webwork_redesign,
part-review), measured on every platform Webwork runs on. The figures are in
the webwork quest's `md_browser_probe.webwork.md`.

- **Route 1** (webwork todo `02a_woneb4`): the Tom AI extension's MD Browser
  page, shown in Webwork's webview fork
  (`tom_ai/xternal/tom_flutter_inappwebview`) and answered by a host written
  in Dart.
- **Route 2** (webwork todo `02a_woneb5`): the MD Browser component as a
  Flutter widget over `tom_som_dart_runtime` and Flutter only (below).

A probe, not a product: `publish_to: none`, and `buildkit_skip.yaml` keeps it
out of buildkit's scans, Webwork's manual CI and the seam audit.

## What it is

- **The page** — `assets/page/`, copied from the extension's checkout by
  `tool/copy_page.cjs` (its `index.html` rendered once with the extension's own
  composition; `SOURCE.txt` names the commit). At run time
  `lib/src/page_assets.dart` inlines the files into one HTML string, puts the
  host bridge and the theme in front of the page's scripts and fills
  `window.__INIT__` (protocol version 1, all six capabilities).
- **The transport** — page → host through the webview's JavaScript handler
  (`callHandler('tomPage', json)`), on the web through `window.parent.postMessage`;
  host → page as `message` events (`evaluateJavascript('window.postMessage(…)')`).
  `lib/src/bridge_script.dart`.
- **The host** — `lib/src/host.dart` answers every page → host message of
  `doc/md_browser_page_protocol.md`. The text-changing decisions —
  the guarded line edit and the inline marks — are `lib/src/decisions.dart`,
  through `tom_som_dart_runtime`; `test/decisions_test.dart` holds them to the
  extension's own TypeScript answers (`test/fixtures/decisions.json`, written by
  `tool/decision_fixture.cjs`).
- **How the page is loaded** — `loadData` on macOS, iOS, Android and Linux; a
  file URL on Windows (WebView2's `NavigateToString` refuses more than 2 MB, and
  the inlined page is larger); a same-origin blob URL on the web (an iframe's
  `data:` URL is capped near 2 MB).
- **The measurements** — `lib/src/measure.dart`: load and first render of a
  small and a large SOM document, scrolling, the round trip of a message and of
  an edit, every protocol message both ways with 1 KiB, 1 MiB and 4 MiB
  payloads, every text-changing decision through the page, memory with one,
  three and five panels, and on a phone touch, selection and the keyboard.

## Route 2

`lib/src/route2/`, shown with `--dart-define=PROBE_ROUTE=2` (on the web with
`route=2` in the address, or the *Route 2* button of route 1's screen):

- **Blocks** — `md_blocks.dart` cuts the document into blocks that keep
  their source lines, so a decision rewrites only its block.
- **Inline** — `md_inline.dart` turns a block's text into segments that know
  their source range: a selection maps back to the Markdown, and a mark is
  the n-th mark of its block, as the runtime counts.
- **The engine** — `md_review_engine.dart`: decide a mark, comment a passage
  as `{== … ==}{>> … <<}{@author time}`, track an edit (`setMarked`), write an
  answer — each through `tom_som_dart_runtime`.
- **The view** — `md_browser_view.dart`: built lazily and anchored at a block,
  so a link to a far heading lays out nothing in between; marks with their
  menu, *Comment* in the selection's menu, *Edit* tracked, question blocks
  with options and an answer field.
- **Copied from `tom_md_editor`** — `md_link_resolver.dart`, unchanged.
- **TomSpecs YAML (probe 3, webwork todo `02a_woneb6`)** —
  `md_spec_yaml.dart` and `md_spec_yaml_view.dart` show a `*.tomspecs.yaml`
  as its Markdown rendition, made in memory, and write each decision into the
  document value behind the block, encoding the YAML again (no rendition file).
  `tool/copy_spec.sh` copies the TomSpecs model (11 MB) and the sample into
  `assets/spec/`, untracked; then the *YAML sample* button shows it and the
  `yaml` step measures it. `test/route2_yaml_test.dart` reads both straight
  from the workspace.
- **The measurements** — `route2_runner.dart`: render, scrolling, edit
  latency, the decisions held to the runtime, memory with several views, and
  on a phone touch, selection and the keyboard. `test/route2_test.dart` and
  `test/route2_widget_test.dart` test the parts and the view.

Route 2 needs no webview, so it builds and runs as route 1 does but without
the webview's requirements at run time; on Windows it runs from SSH too (the
engine then reports no frame timings, so scrolling is not measured there).

## Running it

```sh
node tool/copy_page.cjs        # after the page changed (npm run compile in the extension first)
node tool/decision_fixture.cjs # the same, for the decisions' reference answers
flutter test                   # the host and the decisions
```

A measured run builds the app with `--dart-define=PROBE_AUTO=true` (and
`--dart-define=PROBE_EXIT=true` on a desktop; `--dart-define=PROBE_ROUTE=2`
for route 2) and drives it with `tool/run_probe.py <platform> --out <file>`
(`--route 2` for route 2), which samples the webview's own processes and, on
Android, touches the screen by `adb`:

| Platform | Build | Run |
| --- | --- | --- |
| macOS | `flutter build macos --release --dart-define=…` | `python3 tool/run_probe.py macos` |
| Linux | `flutter build linux --release --dart-define=…` (WPE WebKit installed) | `DISPLAY=:10 python3 tool/run_probe.py linux` |
| Windows | NuGet on the PATH; `subst W:` for the container, then `flutter build windows --release --dart-define=…` from `W:` (below) | `py -3 tool/run_probe.py windows`, logged on to the desktop |
| iOS simulator | `flutter build ios --simulator --debug --dart-define=…` (Flutter builds the simulator in debug only), `xcrun simctl install booted build/ios/iphonesimulator/Runner.app` | `python3 tool/run_probe.py ios` (reads the unified log) |
| Android emulator | `flutter build apk --release --dart-define=…`, `adb install …` | `python3 tool/run_probe.py android` |
| Web | `flutter build web --release` | `python3 tool/run_probe.py web` (opens Chrome with a profile of its own) |

What each platform needs:

- **Windows** — the fork's plugin runs `nuget install` while it builds, so
  NuGet must be on the PATH. MSVC's compiler opens at most 259 characters,
  even with long paths enabled in Windows; the fork's Windows plugin keeps its
  paths short (its header `in_app_web_view_c_api.h`, no `..` includes, objects
  under `build\windows\x64\iawv\`), so the probe builds from its own folder
  under `C:\Code\al_the_bear` with six characters to spare on its longest
  path. A package deeper than that builds from a shorter path to the
  container: a drive letter (`cmd //c "subst W: C:\\…\\tom_agent_container"`,
  then `subst W: /d`) or a junction (`mklink /J C:\ws C:\Code\al_the_bear`
  in `cmd`, then build from `C:\ws\…`). WebView2 needs an interactive
  desktop: run it logged on to the machine, not from SSH.
- **macOS** — the sandboxed app carries `com.apple.security.network.client`,
  which WKWebView needs even for local content.
- **Android** — the manifest carries the `INTERNET` permission, which the
  fork requires when it creates a webview. On the emulator, use
  `-gpu swiftshader_indirect` if the host GPU draws nothing.
- **Linux** — WPE WebKit installed (the fork's `WPE_BACKEND.md`); a display
  (`DISPLAY`).
- **Web** — `web/index.html` loads the fork's `web_support.js`.

`--dart-define=PROBE_ONLY=memory,touch` runs only the steps named;
`--dart-define=PROBE_VERBOSE=true` prints what happens to each panel.

Started by a person, never scheduled.

## Where WebKit spends a large render (macOS)

`python3 tool/lex_timing/lex_timing.py [--main <main.js>] [--lex-part <chars>]`
runs the page (the probe's copy, or another `main.js`, e.g. the extension's
`media/markdownBrowser/main.js`) with its task runner instrumented, in a
visible WKWebView and in headless Chrome. It posts the large SOM document and
prints the render time, the time per task kind, the gaps between tasks and
one lexer part timed with and without the page's `marked` extensions.
`--lex-part` replaces the page's `LEX_PART_CHARS`. It needs `swiftc`, Google
Chrome and `dart`, and writes under `build/lex_timing/`. Its findings are in
the webwork quest's `md_browser_probe.webwork.md` (Route 1, Findings, item 2).
