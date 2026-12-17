# tom_webwork_webforge

**Webforge**, the desktop application (D37 §1.2): Tom Forge with all of its
functionality — the tom_forge application — and the **Webwork full-screen
application**, switched by Forge's application switcher. The quest extension's
modules join as they land. Desktop only: macOS, Linux and Windows. It is a
composition root, separate from the standalone `tom_webwork_app`; both depend
on Forge, and nothing in Forge depends on either (D12 §8).

## What it composes

- **Forge, whole.** `ForgeSuiteLauncher` from the suite library
  (`tom_forge_suite`'s `forge_suite.dart`, the library Tom Forge's own app
  starts too) composes Forge's modules and the tom_forge application exactly
  as Tom Forge's own app does; Webforge depends on that library, not on the
  Tom Forge application. Forge's Dart editor reads the summaries
  `tom_forge_suite` carries, under its package prefix
  (`forgeSuiteDartSummaries`), so the 35 MB of them are not copied here.
- **Webwork, as an extension** (`webforgeExtensions`). One
  `WebworkForgeModule`, which adds the Webwork full-screen application
  (`webwork`) after the tom_forge application, and whose section editors and
  views Forge's applications open too.
- **The TomSpecs editor, for spec documents** (`webforgeTomSpecsEditor`). A
  `*.docspecs.yaml` or `*.tomspecs.yaml` opens in Forge's YAML editor; Open
  With offers the TomSpecs document editor (`tom_specs_editor`'s
  `SpecFileEditor`) beside it, which edits the file over the spec model the
  editor package carries and saves it back through Forge. The TomSpecs editor
  itself, as an app, has no quest applications: quests are worked in Tom Forge
  and Webforge.
- **The process-level choices**, made in `main.dart` before the first frame,
  as the standalone root makes them: the D35 §6 audit stream
  (`openWebworkAuditLog`), D33 §3's analyzer-backed script editor over this
  root's summary scope, the device settings file — read once and handed to the
  settings container, one object per file — and the D34 formula backend chosen
  from it (`selectWebworkFormulaBackend`), and the D13 transports
  (`webworkDesktopAiTransports`).

## Device data

Everything Webwork keeps on this machine for Webforge lives in Webforge's own
app-support directory (on macOS `~/Library/Application
Support/com.althebear.webforge`): the D3 §1.1 device file and the settings
container (its key in the platform keychain), the D3 §4 commit journal, the
D11 queues, the D3 §3 cache, the D35 audit stream and the AI server install.
Nothing is shared with the standalone app's directory, and nothing is written
to Forge's configuration, module storage or secret store. Forge keeps its own
workspace state in the workspace's `.forge` folder.

## Running it

```bash
flutter run -d macos                                          # the welcome page
flutter run -d macos --dart-entrypoint-args --workspace=$HOME/notes
flutter run -d macos --dart-entrypoint-args $HOME/notes/handbook.webwork.zip
```

`--workspace=<folder>` opens Forge over the folder at once; every other
argument is a file opened once the shell is up, through Forge's own open path,
so a Webwork container reaches the module and any other file Forge's editors.
Files without `--workspace` open in the first file's folder.

## Packaging a release

```bash
dart run tool/package_app.dart macos     # flutter build + the AI server's source
dart run tool/package_app.dart --verify  # the release gate on an existing build
```

The packaging is `tom_webwork_ai`'s `packaging.dart`, the one the standalone
app runs: the build carries the AI server's three BSD-3 source files in
`<app-executable-dir>/ai/` and no `node_modules` — Anthropic's Agent SDK is
installed by the user, from the D13 §8 notice, never shipped — and
`--verify` refuses a build missing the source or carrying any part of the SDK.
The manual CI's `:desktop` and `:package` stages run it for both desktop
roots.

The macOS app is **not sandboxed**, as the standalone app is not: the
standalone AI transport runs the user's Node, which the App Sandbox hides and
blocks. The runners answer the `tom_webwork_app/clipboard` channel with the
standalone app's own native code — the rich copy on Linux and Windows, the
protected copy on macOS — held byte-identical by a test.

## The script editor's summary scope (D33 §3.2)

Like every root that carries the analyzer-backed script editor, Webforge keeps
its own bundles: asset keys are package-relative. `buildkit.yaml` says how
to regenerate them; `test/woneprpd143_script_editor_scope_test.dart` fails
while they lag.

## Tests

`flutter test` composes Forge's suite with Webforge's extensions on Forge's
in-memory shell — both applications in the switcher, Forge's modules and the
Webwork module registered, a document opened through Forge's open path, every
desktop storage tier and the settings container in this application's
directory, the Webwork application filling the content area — reads the
launch the way `main` does, runs the release gate on a plain build, and holds
the runners to the standalone app's. Over a local folder Forge starts a PTY
terminal and the platform keychain, which a widget test cannot load: the
release build is started by hand.

## Entry point

```dart
import 'package:tom_webwork_webforge/webforge.dart';
```

## Example

```dart
import 'package:flutter/material.dart';
import 'package:tom_webwork_webforge/webforge.dart';

/// Webforge over [dataDirectory], opening [arguments] as the command line
/// does: Tom Forge whole, with the Webwork module added as an extension.
Widget webforge(String dataDirectory, List<String> arguments) => WebforgeApp(
  launch: WebforgeLaunch.parse(arguments),
  extensions: webforgeExtensions(dataDirectory: dataDirectory),
);
```

The snippet is compiled as
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim.

License: BSD-3-Clause (see `LICENSE`).

Quest context: `_ai/quests/webwork/` (D37 §1.2, §5; D12).

Status: 0.1.0 — builds and starts on macOS. Builds on Linux and on
Windows (from a `subst` drive, with NuGet on the PATH) with
`tool/package_app.dart`, and `--verify` passes on both. Starting it there and
seeing both applications waits for a person at those desktops (the quest's
exit-guard and clipboard todo); the hosts are in tom_webwork_build's README.
