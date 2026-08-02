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

**Desktop only today.** `macos/`, `linux/` and `windows/` are configured and
build. A `web/` scaffold is checked in but `flutter build web` **fails**:
`tom_webwork_core`'s storage layer uses 64-bit integer literals that dart2js
cannot represent, and reaches `dart:io` directly. Mobile targets are not
scaffolded; the phone layout itself is exercised by `tom_webwork_ui`'s widget
tests.

## Entry point

`package:tom_webwork_app/main.dart` — an application, not a library: nothing
here is meant to be imported by another package. Reusable behaviour belongs one
level down, in `tom_webwork_ui` or `tom_webwork_core`.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D3 §1, §2; D4; strategy §3.9, P5, P6).

Status: 0.1.0 — 6 tests passing (`flutter test`).
