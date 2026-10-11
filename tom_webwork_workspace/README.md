# tom_webwork_workspace

Webwork's **Workspace browser** (D36): the activity area that shows a local
folder as a tree, filters it, and opens what is in it.

A second brain lives in folders as much as in documents — quest folders, todo
files, Markdown notes, `.env` files, YAML. This package lets the shell browse
those folders beside the Webwork documents it already opens, so a file is a tab
in the editing area like a section is.

## What is here

- **Registered roots.** A root is a folder the user chose with the native
  picker, kept in the device settings (`workspace.roots`), named and switched
  from the area's header. The last root is reopened on launch.
- **`WebworkFileTree`** — the port every read and write goes through.
  `WebworkLocalFileTree` is the local implementation: a write goes to a
  temporary file beside the target and is renamed over it, and is refused with
  a `WebworkFileConflict` when the file on disk is no longer the revision the
  caller read (size and SHA-256). A symbolic link that leaves the root is shown
  and never followed. Deleting moves to the platform's trash.
- **Filters.** Ordered rules — include or exclude a glob, an extension set,
  hidden entries, gitignored entries, archived and deleted todo siblings — and
  the last rule that matches an entry decides. A hidden or gitignored folder
  hides everything inside it. Every hidden entry is counted in the area's
  header, and the list of them is one click away, so nothing vanishes silently.
- **Presets.** Three built in — *All files*, *Text files* and *Tom quest
  folder* — and any number the user saves (`workspace.presets`). A root
  remembers its preset and any unsaved edit of it (`workspace.filters`).
- **File kinds.** A Webwork document (`.webwork`, `.webwork.zip`,
  `.webwork.kdbx`) opens through the shell's document lifecycle. Every other
  file opens in a file tab, whose kind — todo file, Markdown, `.env`, YAML,
  other text, binary — is decided by its name; only text-or-binary is read
  from its bytes. The kind sets the icon and colour in the tree: quest todo
  files and session todo files are told apart by colour, and archived and
  deleted siblings are dimmed and badged.
- **Watching.** The tree refreshes when the folder changes on disk, and when
  the app is brought back to the front.
- **`WebworkFileTabView`** — a file tab's body. Where this build registers an
  editor for the file's kind (`WebworkAppState.fileEditors`) that editor draws
  it; otherwise the text is shown read-only under the sentence saying so. A
  file larger than 2 MiB opens read-only, one larger than 50 MiB is not
  opened, and a binary file is refused with its reason.

The shell names this package nowhere. It declares a host seam,
`WebworkWorkspaceHost`, and shows the Workspace area only when a root has set
one through `registerWebworkWorkspace`. The desktop root does; the browser
root has no local folders to browse, and the Forge host has a file explorer of
its own.

## Entry point

`package:tom_webwork_workspace/tom_webwork_workspace.dart` — the only one. It
imports `dart:io`, so it is linked by a desktop root and never by a browser
build.

## Example

```dart
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

Future<void> main() async {
  final keys = WebworkKeyController(
    provider: WebworkMemoryKeyRegistry(),
    store: WebworkInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
  );

  // The browser keeps its roots, filters and presets through a writer the
  // root binds to its device settings; with none, they last for the session.
  final browser = WebworkWorkspaceBrowser();
  await browser.addRoot('/Users/me/notes');

  // After this call the activity rail carries Workspace, and a file opened
  // from its tree is a tab in the editing area.
  registerWebworkWorkspace(app, browser: browser);

  runApp(MaterialApp(
    home: WebworkAppScope(state: app, child: const WebworkShell()),
  ));
}
```

The compiled form is `example/readme_example.dart`.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D36, the Workspace browser).

Status: 0.1.0 — green under `flutter test` over synthetic fixture trees, with
no network, credential or device needed. The todo, Markdown, text, `.env` and
YAML editors are not yet registered, so every file opens read-only.
