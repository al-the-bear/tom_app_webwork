# tom_webwork_app

The **standalone Webwork application** — the `tom_webwork_ui` shell (D4) hosted
over the local-filesystem storage backend (D3 §2). This package is a
composition root and almost nothing else: four files that pick the concrete
implementations the shell's seams ask for.

- **`main.dart`** — assembles `WebworkAppState` from a
  `WebworkWorkspaceController`, a `WebworkLifecycleController`, a
  `WebworkKeyController` over an `InMemoryWebworkKeyStore` (P8: an in-session
  key store), and a `WebworkSyncController` driven by a
  `WebworkSyncScheduler`.
- **`WebworkLocalFileActions`** — the shell's `WebworkShellActions` over the
  local filesystem (D3 §2). A locator is a path whose extension picks the
  format: `…/doc.webwork/` (bundle directory), `…/doc.webwork.zip`,
  `…/doc.webwork.kdbx`. It performs no IO itself — it picks locators, runs the
  dialogs, and hands the work to the lifecycle controller, so a save is one
  compare-and-swap commit here exactly as on any other backend. Registering the
  direct GitHub backend (D3 §2.3) is a change of `WebworkStorage`, not of this
  class.
- **`registerWebworkContentViews`** — wires the production content editors into
  the shell's `WebworkContentViewRegistry`. This lives in the **app**, not in
  `tom_webwork_ui`, which is why the shell stays on `tom_webwork_core` alone
  and never hard-depends on `appflowy_editor` / `pluto_grid` /
  `table_calendar`. Registered: `text` and `todo` → `WebworkSectionView`,
  `spreadsheet` → `WebworkSheetGrid`, `calendar` → `WebworkCalendarView`;
  `container`, `kanban` and `password` keep the read-only fallback until their
  editors land.
- **`WebworkAppSettings`** — the D3 §1.1/§1.2 settings container in the
  platform app-support directory, reached through the *same* `WebworkStorage`
  backend the documents use, and supplied to the shell through its settings
  **callback**. There is no plaintext fallback by design: the container holds
  tokens and P8 keys, so D3 §1.3 forbids an unencrypted copy — until a key
  exists, user settings cannot be stored at all, and `isWritable` is how the
  settings UI says so instead of silently discarding an edit.

## Running it

```bash
cd tom_webwork_app
flutter run -d macos     # or: -d linux, -d windows
```

**This app is the desktop composition root**, and only that. `macos/`, `linux/`
and `windows/` are configured and build; there is deliberately **no `web/`
scaffold**.

That is a design statement, not a gap. D3 §5 gives web *GitHub only* — no
local-filesystem backend — whereas everything distinctive about this app is the
local filesystem: `WebworkLocalFileActions` picks filesystem locators, and
`WebworkAppSettings.local` sits in the platform app-support directory. A web
build is therefore a **different composition root** over the same
`tom_webwork_ui` shell, not a build flag on this one, and it is tracked
separately.

`tom_webwork_core` itself *is* web-safe: its default entry point compiles under
dart2js on every test run, and the `dart:io` half lives behind
`package:tom_webwork_core/tom_webwork_io.dart`, which this app imports and a web
root would not. Mobile targets are not scaffolded; the phone layout itself is
exercised by `tom_webwork_ui`'s widget tests.

## Entry point

`package:tom_webwork_app/main.dart` — an application, not a library: nothing
here is meant to be imported by another package. Reusable behaviour belongs one
level down, in `tom_webwork_ui` or `tom_webwork_core`.

## Example

The worked example *is* the composition root, so what follows is the smallest
one that stands the shell up — the four decisions this package exists to make.
A different root (web, Forge) changes these lines and nothing below them.

```dart
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

// In-package, because an application exports nothing.
import 'src/content_views.dart';
import 'src/local_file_actions.dart';

WebworkAppState buildDesktopRoot() {
  // 1. Which key store — in-session here (P8), so keys never touch the disk.
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: InMemoryWebworkKeyStore(),
  );

  // 2. Which storage backends exist. This is the desktop root, so: the local
  //    filesystem. A web root registers GitHub alone and never imports
  //    `tom_webwork_io.dart` (D3 §5).
  final lifecycle = WebworkLifecycleController(
    keys: keys,
    backends: const [LocalFileSystemStorage()],
  );

  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: lifecycle,
    keys: keys,
    sync: WebworkSyncController(
      scheduler: WebworkSyncScheduler()..start(),
      // The same store save uses — two stores would reconcile different files.
      documentStore: lifecycle.store,
    ),
  );

  // 3. Which lifecycle commands the chrome runs (open/save locators).
  app.actions = WebworkLocalFileActions(app);
  // 4. Which content-type editors exist. Registering them *here* is what keeps
  //    `tom_webwork_ui` off `appflowy_editor` / `pluto_grid` / `table_calendar`.
  registerWebworkContentViews(app);
  return app;
}

Widget host(WebworkAppState app) => WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    );
```

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D3 §1, §2; D4; strategy §3.9, P5, P6).

Status: 0.1.0 — green under `flutter test`, with no network, credential or
device needed.
