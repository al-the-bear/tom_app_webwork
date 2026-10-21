# tom_webwork_workspace

Webwork's **Workspace browser** (D36): the activity area that shows a local
folder as a tree, filters it, and opens what is in it.

A second brain lives in folders as much as in documents — quest folders, todo
files, Markdown notes, `.env` files, YAML. This package lets the shell browse
those folders beside the Webwork documents it already opens, so a file is a tab
in the editing area like a section is.

## What is here

- **Registered roots.** A root is a folder the user chose with the native
  picker, kept in the device settings (`workspaceRoots`), named and switched
  from the area's header. The last root is reopened on launch.
- **`WebworkFileTree`** — the port every read and write goes through.
  `WebworkLocalFileTree` is the local implementation: a write goes to a
  temporary file beside the target and is renamed over it, and is refused with
  a `WebworkFileConflict` when the file on disk is no longer the revision the
  caller read (size and SHA-256). A symbolic link that leaves the root is shown
  and never followed. Deleting moves to the platform's trash: Finder's on
  macOS; on Linux `gio trash` or `trash-put`, and with neither installed the
  home trash of the freedesktop.org Trash specification, written directly;
  on Windows the Recycle Bin, through the shell's `SHFileOperationW`. `readSlice` reads
  at most a given number of bytes from a file's start or end, cut at a whole
  line — what the quest view reads a growing log with.
- **Filters.** Ordered rules — include or exclude a glob, an extension set,
  hidden entries, gitignored entries, archived and deleted todo siblings — and
  the last rule that matches an entry decides. A hidden or gitignored folder
  hides everything inside it. Every hidden entry is counted in the area's
  header, and the list of them is one click away, so nothing vanishes silently.
- **Presets.** Three built in — *All files*, *Text files* and *Tom quest
  folder* — and any number the user saves (`workspacePresets`). A root
  remembers its preset and any unsaved edit of it (`workspaceFilters`).
- **File kinds.** A Webwork document (`.webwork`, `.webwork.zip`,
  `.webwork.kdbx`) opens through the shell's document lifecycle. Every other
  file opens in a file tab, whose kind — todo file, Markdown, `.env`, YAML,
  other text, binary — is decided by its name; only text-or-binary is read
  from its bytes. The kind sets the icon and colour in the tree: quest todo
  files and session todo files are told apart by colour, and archived and
  deleted siblings are dimmed and badged.
- **Watching.** The tree refreshes when the folder changes on disk, and when
  the app is brought back to the front. On macOS and Windows the platform's
  own recursive watch is used. On Linux `Directory.watch` is not recursive, so
  every folder the walk enters is watched on its own, a folder that appears
  is watched as it appears, and a folder the walk skips (`.git`, a gitignored
  build folder) is not watched at all. The watch is not trusted alone: on
  macOS a watch can deliver nothing for its whole life while the machine is
  busy, and any watch misses what happens just before it starts. So the
  browser also stats the folders the walk entered, a batch every four seconds
  (the browser's `verifyEvery`), and walks again when one's
  modification time changed — the tree converges within seconds either way.
  The footer says whether the tree is
  watched and names the root, shortened against the user's home directory
  (`~/…`); a host can name another home (`WebworkWorkspaceBrowser.home`), as
  the golden harness does so its shots read the same on every machine.

## Checking it on Linux and Windows

`tool/platform_check/run.sh` runs the parts that differ per platform without
any machine but the one it is started on, in Docker:

- **linux** — Flutter in a Linux container: this package's suite; the
  plain-Dart check `tool/platform_check/check.dart` (atomic writes, the
  watch one folder down and in a folder made later, the trash); and the
  desktop app itself under Xvfb
  (`tom_webwork_app/integration_test/wonetestb15_workspace_platform_test.dart`),
  the GTK folder picker answered with `xdotool`, a file deleted from the tree
  found in the trash, a file written outside the app reaching the tree, and
  each preset.
- **windows** — the same plain-Dart check on the Windows Dart VM under Wine:
  atomic writes and the Recycle Bin call. Wine reports no file-system events
  to Dart at all, so the watch is printed as not measured there.

It is started by hand and writes its logs to `testlog/platform_check/`.
- **`WebworkFileTabView`** — a file tab's body. Where this build registers an
  editor for the file's kind (`WebworkAppState.fileEditors`) that editor draws
  it — `registerWebworkWorkspace` registers one for every text kind — and
  otherwise the text is shown read-only under the sentence saying so. A
  file larger than 2 MiB opens read-only, one larger than 50 MiB is not
  opened, and a binary file is refused with its reason.

## Editing a file (D36 §6)

Every file editor works through one `WebworkFileSession`, shared by every tab
showing the same file:

- **Bytes.** The file is decoded once — UTF-8, UTF-8 behind a BOM, or UTF-16
  behind its mark (`tomDecodeTextBytes`) — and a save writes the same
  encoding back. Every edit is a splice into the decoded text, so the line
  endings and every byte outside the edit stay as they were. Opening never
  writes.
- **Save.** Only explicit: the shell's Save, `Ctrl`/`Cmd`-`S`, save-all, or
  the close and quit prompts. Before writing, the disk is checked; a file that
  changed since it was read is never written over.
- **External changes.** A clean tab reloads with a notice. A dirty one shows a
  bar — *Keep mine* (after confirming), *Take theirs*, *Compare* (a line diff
  of both and a text to save: either side, or a hand merge). A file deleted on
  disk is marked; Save recreates it.
- **History.** Each file has its own undo and redo, independent of any
  document's, one entry per edit, at most a thousand.
- **Limits.** Larger than 2 MiB opens read-only; larger than 50 MiB, binary,
  or unreadable does not open, and says why.

## Todo files (D36 §7)

A `*.todo.yaml` opens in `WebworkTodoFileEditor`, which reads the file into
the shared todo model and draws it with `tom_reusable_ui`'s row, menu and
details editor — the same widgets a todo section uses. The model and the file
codec are `tom_worktracker_core`'s, so Worktracker edits a todo file the same
way.

- **Writing keeps the file.** `TomTodoFile` locates each todo by the
  parser's spans; a change rewrites only that todo's changed keys and copies
  every other key, comment and todo verbatim, so the header — the schema line,
  an ACTIVE SET block — keeps its bytes. Keys the model does not know are kept.
  A value is written so a YAML 1.1 reader (the workspace's validator) reads the
  same string back: dates, numbers and words such as `yes` are quoted,
  multi-line text is a literal block.
- **Validation.** Against the schema the file's `yaml-language-server` comment
  names, resolved next to the file; problems show on the row they belong to,
  and a save is refused while the file is invalid unless the user insists.
- **Who and when.** A todo added here is created today by the D3 §1.2
  identity's author id, unless it says otherwise (a pasted or moved todo); a
  todo ticked or completed in the details editor records `completed_date` and
  `completed_by`, and reopening clears both. With no identity set, `author`
  and `completed_by` are left out.
- **Ids.** `<base>_<date code>-<slug>`, the date code being the workspace id
  tool's, with the warning when the base is already used under another code.
- **Archive and delete** move a todo to the `-archived` or `-deleted` sibling,
  stamped with the date, and an archived completed todo's decisions are copied
  to `decisions.<quest>.md` in the workspace tooling's format. What the three
  files read afterwards is `tom_worktracker_core`'s `tomPlanTodoRelocation`;
  `WebworkTodoRelocator` writes them, target first. The move is one
  entry in the file's history; undoing it puts all three files back, and
  refuses when one of them changed since.
- **Views.** The list (filters, drag to reorder, the header's file-level keys),
  a board — `tom_webwork_todos`'s board, drawn over the file, with a column per
  status until the user changes its columns — and *All files*, every todo file under the root with filters by
  status, priority, tag, quest, kind of file, blocked and decision-needed.
- **A file's board is kept beside the file.** A todo file has no place for a
  board, so the columns the user adds, renames, removes, converts, sorts or
  pins are kept in the device settings (`workspaceBoards`, by the file's
  absolute path) and read back when the board is built — after an edit of the
  file, a reopened tab and a restart alike. The file is never touched by a
  column. Renaming the file, or a folder above it, in the tree takes its board
  along (`WebworkWorkspaceBrowser.moveBoards`).
- **Moving and copying** (D36 §10). Todos move and copy to and from C3
  sections and boards by drag and by the clipboard, with the gestures of
  `tom_webwork_todos`. Into a file every todo gets a new date-code id
  (`webworkTodosIntoFile`), on a move as well: the base is offered in the
  confirmation, a later todo of the same paste takes the next base of the
  series, and a todo with no description gets its title as one, the schema
  requiring it. `webworkReceiveTodosIntoFile` is the one receive, shared by
  the list and the file's board. Inserting and removing several todos is one
  history entry each (`insertMany`, `removeMany`).

## Markdown files (D36 §8)

A `*.md` file opens in `WebworkMarkdownFileEditor`, with the view switch a
section has: *Rendered*, *Source* and *Split*.

- **Rendered** is drawn from the `markdown` package's GitHub-flavoured AST —
  headings, lists and task lists, tables with their alignment, block quotes,
  fenced code with highlighting, links and images. Front matter is a muted
  block at the top and HTML comments (a `<!-- docspec: … -->` line) are muted
  notes: shown, never dropped. A `<details><summary>…</summary>` line is drawn
  as its label and `</details>` as nothing, with the content between them
  shown, so an AI trail's tool results read as results rather than as tags.
  Every code block, table, comment and image carries its own key
  (`webwork-markdown-<kind>-<n>`). A relative link opens its file in a tab,
  reveals a folder in the tree or, with `#anchor`, scrolls to the heading;
  a web address opens outside; images resolve against the file's folder.
- **Source** is the editing surface: monospaced, with line numbers,
  highlighting and *Find in file*. A burst of typing is one entry in the
  file's history, and Undo and Redo inside the editor reach that history.
- **Split** shows both, the rendered side following the source's scroll.
- **The outline** of the headings is in all three and jumps to a heading.
- **Editing in the rendered view** is offered only when the file survives the
  round trip through the D6 block model byte for byte — which every file
  does except one with CRLF line endings, because unedited blocks are written
  back as they were read. Front matter and comments show as "kept as written"
  blocks; a link is followed with Cmd/Ctrl-click, as a click follows it in the
  reader. A CRLF file's rendered view is read-only and says why, with *Edit
  source* beside it — so opening a file never rewrites it and a save writes
  only the bytes that were typed.

## Text, `.env` and YAML files (D36 §9)

All three edit in `WebworkTextSource`, the one source editor this package has —
monospaced, with line numbers, *Find in file*, and Undo and Redo reaching the
file's history. The Markdown source view is the same editor with Markdown
highlighting.

- **Text.** Any other text file opens in `WebworkTextFileEditor`. Its header
  names the encoding and the line endings the file has (*UTF-8 · CRLF*), and
  both are written back as they were. A file over 2 MiB opens read-only with
  the reason; a binary file is refused.
- **`.env`.** A `.env` file opens in `WebworkEnvFileEditor` as a table — key,
  value, inline comment — with comment lines that are not entries shown as
  section headings and commented-out entries told apart by their checkbox.
  An entry can be added, renamed, deleted, given a new value and toggled
  between active and commented out; each change rewrites the one token or line
  it concerns (`WebworkEnvFile`), so quoting, `export`, spacing and comments
  stay as they were. A new value keeps its line's quotes, and is double-quoted
  when it has no quotes and needs them.
  **Show values** is one switch for every value and is off whenever the file
  is opened. While it is off, a value is a three-dot link offering *Copy*
  (through the protected clipboard, which clears it again), *Show* (that one
  value) and *Edit…* (in a masked field); the *Raw* view shows the file with
  every value as `•••` and is read-only. No value reaches a label, the file's
  history, a notice or an error: a line that cannot be read is named by its
  number.
- **YAML.** A `*.yaml` file that is not a todo file opens in
  `WebworkYamlFileEditor`: a collapsible tree of the document beside its
  source. Edits are made in the source and the tree follows; selecting a node
  selects its text. A parse error is shown at its line with the last good tree
  greyed beneath it. The file is validated against the schema its
  `# yaml-language-server: $schema=` comment names (`WebworkSchemaCache`,
  shared with the todo editor), and each finding is listed at its line. A todo
  file's *Source* view is this editor over the same file.

The shell names this package nowhere. It declares a host seam,
`WebworkWorkspaceHost`, and shows the Workspace area only when a root has set
one through `registerWebworkWorkspace`. The desktop root does; the browser
root has no local folders to browse, and the Forge host has a file explorer of
its own.

## The quest view (D36 §11)

*Open quest view* on a quest-shaped folder — one holding
`overview.<folder name>.md` — opens `WebworkQuestView` in a view tab.
`registerWebworkWorkspace` registers it under `webworkQuestViewId`. It is
modeled on the VS Code extension's @WS Logs panel: the same sub-tabs in the
same order, plus Todos.

| Sub-tab | File, relative to the quest folder `<q>` |
| --- | --- |
| MD Trail, Trail | the session's `live-trail.<session>.md` |
| Prompts, Answers | `history/<q>.<session>.prompts.md` / `.answers.md` |
| Progress, Overview, Notes, Refresh, DocUpdate | `progress.<q>.md`, `overview.<q>.md`, `quest-notes.<q>.md`, `quest_refresh.<q>.md`, `quest_documentation_update.<q>.md` |
| Deferred, Questions, Decisions | `deferred.<q>.md`, `questions.<q>.md`, `decisions.<q>.md` |
| Current Prompt | `../../trail/anthropic/<q>/current_prompt.<chat\|queue>.<literal\|user\|system>.md` |
| Todos | the D36 §7 aggregate over the folder's todo files |

The mapping is pure (`webworkQuestLogFile`, `webworkQuestSessions`).

- **Sessions.** The selector lists `chat`, `default`, every other session
  with a live trail or a history file, and *(extension)*. The last is offered
  when the extension's single-file shape is there: `live-trail.md` and
  `history/<q>.anthropic.*`.
- **Reading.** A sub-tab reads at most the newest 256 KiB from the end its
  file grows at — the trail and the three journals from the end, the rest
  from the start. It opens scrolled to that end, and the toolbar says when the
  file is larger. Reads go through the file-tree port, the trail bucket's
  through a tree over the bucket.
- **Refreshing.** The view looks again every two seconds and on every
  Workspace change, and reads a file again only when its size or modification
  time moved.
- **Missing files.** A missing file is a sentence, never a removed sub-tab.
  A quest with no trail bucket says so on Current Prompt.
- **Open file** opens the file in its own editor tab: under the Workspace
  root when it lies there, and over the file's own folder when it does not
  (the trail bucket).
- **Quest sessions** (D13 §12.8). `webworkQuestFoldersUnder` finds the
  quest-shaped folders (`webworkIsQuestShaped`) under the registered roots —
  four folders deep, never into a hidden folder, `node_modules`, `build`,
  `history` or `trail`, nor below a quest folder — and those are what a quest
  AI session is bound to. Such a session writes its `live-trail.<session>.md`
  and its `history/<q>.<session>.prompts.md` / `.answers.md` into the quest
  folder, so the session selector lists it by those names.

## Entry point

`package:tom_webwork_workspace/tom_webwork_workspace.dart` — the only one. It
imports `dart:io`, so it is linked by a desktop root and never by a browser
build.

## Example

```dart
import 'package:flutter/material.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

Future<void> main() async {
  final keys = WebworkKeyController(
    provider: TomMemoryKeyRegistry(),
    store: TomInMemoryKeyStore(),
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
no network, credential or device needed. Every file kind has its
editor: todo files, Markdown, `.env`, YAML and any other text.
