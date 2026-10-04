# tom_webwork_forge_example

The **Forge-hosted Webwork application** (D12 §1.2): a runnable Tom Forge
shell with Forge's built-in editors module and `WebworkForgeModule`
registered in it. It is the second of Webwork's two desktop hosts and a
separate project from the standalone `tom_webwork_app`; both depend on Forge,
and nothing in Forge depends on either.

## Running it

```bash
flutter run -d macos
flutter run -d macos --dart-entrypoint-args /path/to/handbook.webwork.zip
```

Without arguments it opens Forge's welcome page to choose a workspace folder.
Every argument is a document or folder bundle opened once the shell is up; it
takes Forge's own open path, so a Webwork container reaches the module's
`openUri` and anything else one of Forge's editors. The module's File-menu
actions (*Open Webwork Document…*, *Open Webwork Folder Bundle…*) open more.

## What it wires, and what it does not

- **Settings.** The module is given
  `webworkForgeDeviceSettings(directory: <app-support directory>)`, so
  Webwork's settings and remembered keys live in this application's own D3
  §1.1 container. A sandboxed macOS app cannot share the standalone app's
  container or keychain: the format is shared, the file is per application.
  Forge's configuration, module storage and secret store are never written.
- **Panels.** Webwork's Explorer and Search dock on the left, Outline and
  Boards on the right, Collaboration at the bottom; each follows the active
  Webwork editor.
- **Rich clipboard.** The Linux and Windows runners answer the
  `tom_webwork_app/clipboard` method channel with the same native code as
  `tom_webwork_app`'s runners (`webwork_clipboard_gtk.cc`,
  `webwork_clipboard_win32.cpp`), so copy with formatting places both flavors
  there; macOS places both through `osascript`. A test holds the two copies
  byte-identical.
- **No fork.** Everything Webwork-specific is the module's. A capability the
  standalone app has and this one lacks — the formula backend choice — is
  absent because this root does not hand it in, not because anything here
  replaces shared code.

## Tests

`test/woneqr50_forge_hosted_app_test.dart` boots the whole application over a
workspace in the workspace `ztmp`, opens a document named on its command line,
and checks the settings directory, the runners' clipboard code and the payload
each runner reads.

`readme_example.dart` is the compiled form of the parent package's README
`## Example` section, analysed by the repository's example check.

License: GPL-3.0-or-later.
