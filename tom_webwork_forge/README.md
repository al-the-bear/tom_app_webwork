# tom_webwork_forge

Webwork's **Tom Forge adapter** (D12): the seam that presents the standalone
Webwork editor to the Forge shell without duplicating it.

It lives on the Webwork side of the licence boundary, and that placement is the
whole reason the package exists. The built-in Forge editors keep their thin
adapters inside `tom_forge_ui`; Webwork cannot, because an adapter must depend
on `tom_forge_ui` *and* `tom_webwork_ui`, and every `tom_webwork_*` package is
GPL/AGPL while Forge is BSD-3-Clause. The arrow runs `Webwork → Forge` and never
back, so the adapter sits here and the copyleft stays on this side of it.

## What is here today

`ForgeWebworkEditor` — a `ForgeSchemaEditor` that owns its model, renders the
same `tom_webwork_ui` pane the standalone app renders, and answers the D12 §3.1
standard editing actions.

The **undo/redo routing** is the part that is finished and guarded, because it
is the part that fails silently. Forge has two undo entry points and they do not
lead to the same place:

| Entry point | Registered by | Goes to |
| --- | --- | --- |
| `forge.edit.undo` | the standard editing action set | `DefaultShellApi` → the **active editor**'s `EditorActionProvider` |
| `edit.undo` | `tom_forge_app`'s Edit menu | `shellApi.undoManager` — Forge's own `DefaultUndoManager` |

This editor answers the first against the hosted document's D2 §7
`WebworkUndoStack`, reached through `WebworkAppState.undo` — the *same* call the
standalone icon bar and Ctrl-Z make. The two hosts therefore share a history
implementation and not a history.

**No shadow entry is pushed into Forge's manager**, and that is a decision. The
text editors bridge (`ShellEditorIntegration.notifyTextEdit`) so `edit.undo`
reaches them too. Webwork does not, because its history is per *document* and
composite-grouped: a shadow stack would be a second record of the same facts,
and the two diverge the first time somebody uses Webwork's own undo button,
which pops one and leaves the other standing. One history with one owner is the
rule Webwork already applies to writes.

The cost is stated rather than hidden: with a Webwork editor focused, Forge's
`edit.undo` menu item still reaches Forge's manager, holding whatever another
editor last pushed. That is a Forge arrangement — `ForgeYamlEditor` in tree mode
is in the same position — and it is not fixable from this side, because
`edit.undo` is registered by `tom_forge_app`, which may not know Webwork exists.

## What is not here yet

The rest of D12, each piece with a todo of its own: persisting hosted settings
and remembered keys, and print/export in Forge.

The undo history is **not** handed to Forge: `getUndoHistoryMetadata` returns
null and a restore is ignored. Forge uses that hook to persist the history to
`.forge/undo/` in plain text, D2 §7 keeps it in-session only, and a label can
name a section of an encrypted document.

## Keys, settings and problems when hosted

Pass the Forge app's navigator key to `WebworkForgeModule(navigatorKey: …)`.
A document whose KDBX container needs a key then raises Webwork's own masked
key dialog on that navigator, and the key goes to the module's one
`WebworkKeyController` — never to Forge's config, storage or secrets. The
config panel is the standalone settings panel. Warnings and errors from
Webwork's diagnostics port appear in Forge's Problems panel
(`WebworkForgeDiagnostics`), filed under the document they name.

## Registering it with a Forge shell

`WebworkForgeModule` is the D12 §4 module. Register and activate it, and Forge
opens the three container forms — a `.webwork` folder, a `.webwork.zip`, a
`.webwork.kdbx` — through the module's `openUri`, which Forge asks before it
reads a file as text. Each document opens into its own `WebworkAppState`
(`webworkForgeDefaultApp`: local-filesystem storage, both codecs, the content
views), so two Webwork tabs show two documents; closing a tab releases its
state. The module contributes the `webwork.*` actions (open, open folder
bundle, extract, inline, insert reference, show conflicts) with shortcuts and
context menus, five side-panel views (Explorer, Search, Outline, Boards,
Collaboration), a status item and a settings panel — all following the active
Webwork editor.

## What it offers, by what the keyboard is in

The action set follows the real focus (D12 §3.1). With the keyboard outside
any editing surface — or in a password field — Forge is offered undo, redo and
save. In a rich-text body or a spreadsheet cell editor it is also offered cut,
copy, paste and select all, which the surface performs itself; the grid with no
cell open is structural. Undo and redo always reach the document's own history.
The line actions are never offered, because nothing here has lines.

## Saving, and what Forge keeps of the view

Forge's save paths write what `getContent()` returns, and this editor returns
null — the container is many files or KDBX entries, written by Webwork's own
store. So the editor advertises `forge.file.save`, and Forge hands an explicit
save to it (and leaves it out of auto-save) instead of writing anything itself.
The save is the standalone Save button's flow, run from the editor's rendering,
with its strip warning, key prompt and conflict view. The store clears the
dirty flag when its write lands; `markClean()` clears nothing, because the host
never wrote this editor's content.

`saveState` / `restoreState` carry the document's open section tabs and the
active one — section ids, never content.

## Which files it claims

D12 §2.1's three container forms. `canHandle` claims a `.webwork` directory
bundle outright, sends `.webwork.zip` and `.webwork.kdbx` to content
inspection, and refuses every other file without reading it.
`canHandleContent` then accepts exactly what `WebworkDocumentFormat.probe`
confirms: a ZIP that holds the bundle manifest, or a file with the KDBX
signature. A plain KeePass database named `*.kdbx` is never claimed, so TomPass
can open it; the `webwork.*` meta data that would tell the two apart is
encrypted, so it is checked when the store opens the file.

## Why there is a `pubspec_overrides.yaml`

Source unification, not an API workaround — the identical, tracked file that
`tom_forge_ui`, `tom_md_editor` and `tom_forge_app` each already carry.
`tom_md_editor` takes `tom_doc_scanner` as a path dependency while
`tom_doc_specs` declares the same package as hosted, and pub will not unify two
sources for one package. Nothing here reaches for an unpublished API.

## Entry point

`package:tom_webwork_forge/tom_webwork_forge.dart` — one library, exporting the
adapter. There is no second entry point: unlike `tom_webwork_core`, nothing here
needs confining behind one, because the package's whole dependency set is the
host contract.

## Example

```dart
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Builds the editor a Forge shell hosts for one open Webwork document.
///
/// The `app` is the ordinary [WebworkAppState] a standalone build assembles —
/// the adapter picks no implementations of its own, so which storage backends
/// and which content views exist stays a composition-root decision.
ForgeWebworkEditor hostWebworkInForge(String locator) {
  final keys = WebworkKeyController(
    provider: WebworkMemoryKeyRegistry(),
    store: InMemoryWebworkKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
  );

  // The editor is bound to a document, not to the workspace: D2 §7 scopes the
  // undo history to a document, so one editor per open locator is what keeps
  // Ctrl-Z in one Forge tab from reversing an edit made in another.
  final editor = ForgeWebworkEditor(app: app, documentLocator: locator);

  // `forge.edit.undo` and `forge.edit.redo` are the whole advertised set
  // (D12 §3.1). The shell reads `isActionEnabled` for the button and calls
  // `executeAction` when it is pressed; both answer from the Webwork stack.
  assert(editor.supportedActionIds.length == 2);
  return editor;
}
```

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D12, the Forge integration spec; D2 §7 for
the history it routes to; constraint 3 for the direction the dependency runs).

Status: 0.1.0 — the undo/redo seam is complete and guarded; the rest of the
Forge-integration surface is named above and not yet built.
