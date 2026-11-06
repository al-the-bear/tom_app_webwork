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
is the part that fails silently. Forge has two undo entry points, and both now
reach the active editor:

| Entry point | Registered by | Goes to |
| --- | --- | --- |
| `forge.edit.undo` | the standard editing action set | `DefaultShellApi` → the **active editor**'s `EditorActionProvider` |
| `edit.undo` | `tom_forge_app`'s Edit menu | the active editor's `forge.edit.undo`, through the same route; disabled when no editor is active |

This editor answers both against the hosted document's D2 §7
`WebworkUndoStack`, reached through `WebworkAppState.undo` — the *same* call the
standalone icon bar and Ctrl-Z make. The two hosts therefore share a history
implementation and not a history.

**No entry is pushed into Forge's manager**: Forge's `DefaultUndoManager`
holds shell actions only, and no Forge editor pushes into it. Webwork's history
is per *document* and composite-grouped, so a second record in Forge would
diverge the first time somebody used Webwork's own undo button. The undo keys
(Primary+Z, Shift+Primary+Z, Ctrl+Y on Windows and Linux) and the Edit menu
both reach this editor through the shell's binding table and the active
editor.

## What is deliberately not handed to Forge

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

**Settings and remembered keys outlive the process.** Pass
`openSettings: webworkForgeDeviceSettings(directory: …)` and the module opens
the D3 §1.1 device container on `activate` — `settings.webwork.kdbx` and its
device file in the directory the host names, the container's key in the
platform keychain — the same `WebworkAppSettings` the standalone root binds,
from `tom_webwork_desktop`. The module moves its `WebworkKeyController` onto the
container's `keys` group, so a key remembered at the prompt is committed there
and opens the document on the next launch with no prompt. **A key remembered
before the container has opened is kept too**: the container opens after
`activate` returns, and a document opened in that window prompts on the
in-session store; the module holds what the prompt was told to remember and
carries it into the `keys` group the moment the container is open
(`WebworkKeyController.adoptStore`). The alternative — withholding the
"remember" option until the container is open — was not taken, because a
prompt that cannot offer it looks like a bug in the seconds a user is most
likely to meet it. Every hosted document state binds its settings callbacks —
preferences, AI and agent tools, scripting — over that one object
(`WebworkForgeHosting.settings`), and adopts each group once the container is
read; the session's sync and annotation controllers bind sync, collaboration
and identity the same way, once. Opening a document registers its folder in
the `locations` group, as the standalone open does. The Settings area shows the
container's banner — writable, no key yet, key unavailable (with "Try again"),
locked (with start-fresh) or unreadable — and `settingsLoaded` completes once
the container has been read. A secret store that cannot be asked (a locked or
denied keychain) activates the module all the same: the container object is
there without its key, the sentence goes once to Forge's notifications, every
hosted state's Settings panel — the module's config panel — leads with the
state, and "Try again" re-runs the bootstrap and tells every open document
about the container it opened (woneqrb9; WONEQRB9-13..15).
Without `openSettings` nothing persists, and each edit is reported "applied,
but not saved". Nothing is ever written to Forge's configuration, module
storage or secret store.

## Collaboration when hosted

A Forge session is one workspace, so the module builds on `activate` what the
standalone root builds once per process: the session's document store
(both wave-1 storage tiers, the bundle and KDBX codecs), its D28 §9 sync loop
over the D3 §4 commit journal, and **one `WebworkAnnotationController`** — a
folder-scoped store per folder, shared by every document Forge has open in it.
The stores are built by the D11 factory `tom_webwork_desktop` supplies to both
desktop hosts (`webworkAnnotationStores`): the sidecar in either §4.2 form,
GitHub Issues for a `github:` folder with a token in the container, and a
refusal rather than a silent fallback when the configured backend cannot be
built. The §4.2 converter and the collaboration sync units come from the same
package, and a folder's container joins the session's loop through
`trackUnit`, as the standalone shell's does. Pass `dataDirectory:` — in the
production host the settings directory — and the D11 §7.3 annotation queue,
the §7.1.1 unpushed queue and the commit journal live under it; without it they
are in memory, which is honest rather than convenient. The session state
carries the controller, so the D11 §8.1 annotation panel (the `webwork.annotate`
action, from the editor's frame or the Explorer row), the Collaboration view
and the Collaboration and Identity settings sections are present in Forge as
they are standalone. `deactivate` disposes the controller, the loop and the
store; a document still opening at that moment closes its store rather than
reporting to nobody.

## Every storage tier when hosted

D3 §5 gives every desktop every tier, and the module registers them: the
session's document store resolves locators through the set
`tom_webwork_desktop` builds for both desktop hosts
(`webworkDesktopStorageTiers`) — the local filesystem; GitHub, over the D3 §3
device cache under `dataDirectory` (`cache/`, in memory without one) and the
container's `tokens` group; and git on a server or in a folder (D3 §2.5),
its commits by the container's `identity`. So a `github:` document opens into a
Forge tab, saves through Forge's save action and joins the session's sync loop
exactly as a local one does, and the D11 store factory is given the same set
(woneprpc76). The open command (`webwork.openDocument`) is the standalone
root's location picker on the shell's navigator, through the shell's
`WebworkLocationSteps` — the registered places of every tier, then one row per
tier: a folder (the platform's file dialogs), a GitHub repository (the shell's
locator dialog), a git repository on a server or on this computer (the
shell's git dialog); without a navigator it is the file dialog alone. A
`github:` or `git:` document registers its repository folder in
the `locations` group, the session state's actions carry the module's
`locations` ports (`WebworkForgeLocations`: the Explorer's LOCATIONS rows, the
Settings area's Add, D3 §6 forget), and the Settings area shows the cache
section. A token the hosted prompt is given — the shell's own token dialog,
raised by the module when the backend has none for the host or the host
refused the one it had — is kept for the session and written to the
container's `tokens` group when the container is open, through the same
`WebworkAppTokenSource` the standalone root uses. A test hands the module its
own tiers through `storageTiers:`, as it hands `annotationStores:`.

## Print, copy with formatting, iCalendar export

The session state carries a `WebworkForgeShellActions`, built from what a Forge
host has: the shell's save and open dialogs and its file system for files a
flow writes or reads, and the desktop print path and two-flavor clipboard
channel from `tom_webwork_desktop` (both injectable — `printHtml`,
`placeOnClipboard`). The module contributes `webwork.print` (D5 §8),
`webwork.copyFormatted` (D5 §7) and `webwork.exportICalendar` (D9 §6.2) to the
File and Edit menus and the editor context menu, disabled while no Webwork
editor is on screen like the shared actions, and the Explorer view's row
menu offers print and copy for the row it was opened on. The flows are the
shell's own; only the host capabilities differ from the standalone root's.

New, Open and Save as (D4 §4.1, §4.2, §4.4) are the shell's own flows
(`runWebworkCreate`, `runWebworkOpen`, `runWebworkSaveAs`) over the module's
location picker, the new save location through the platform's save panel.
What they produce lands in the session, and the module gives it its Forge
tab: a Save as moves the open document to the copy, and its tab moves with it.

The clipboard's native halves on Linux and Windows are an application's
runners: the standalone application's, and the Forge-hosted application's in
[`example/`](example/), which carries the same native code. A Forge build whose
runner does not answer the `tom_webwork_app/clipboard` channel places the plain
flavor and says so; macOS places both through `osascript`.

## The Webwork full-screen application

Activating the module adds a static Forge application, `webwork`
(`webworkApplicationId`), with a `FullScreenLayout` whose view
(`WebworkApplicationView`) is **Webwork's own shell** — `WebworkShell` over
the module's session state, in Webwork's light or dark theme as the
`preferences` group and this device's theme say. Forge keeps its title bar,
with the application switcher and the command search, and its status bar; its
panels and in-window menu bar are absent (D37 §2). The view stays mounted while
another application is shown, so switching back finds the shell as it was. On
`deactivate` the application stays in the registry and its view says Webwork
is not active.

Quitting Forge asks one question for everything it shows. The hosted shell
does not guard the exit itself (`WebworkShell(guardsExit: false)`); the
application's lifecycle (`WebworkApplicationLifecycle`) answers Forge's quit,
and a close of the application, with `webworkWorkAtRiskReason` — unsaved
documents and file tabs, changes not yet sent, annotations not yet delivered —
and Forge's quit dialog lists it with the other applications' objections.

Every document of the session has exactly one Forge tab, however it arrived —
Forge's open command, the shell's Open or New, a Save as that moved it. The
module makes, moves and closes the tabs by following the session workspace,
but only while a panel application is shown, because Forge keeps open editors
per application; switching to one catches its tabs up.

The hosted state is wired as the standalone desktop root wires its own, through
the same objects, so the two show the same features (D12 §1 has the checklist
against D4): D13 AI through `WebworkDesktopAi` (`tom_webwork_ai`), the trail
files and the device settings — the theme override, the trail panel, the AI
sessions, the Workspace roots, the pane layout — through
`WebworkDesktopDeviceBinding` (`tom_webwork_desktop`), the D32 script host and
the D36 Workspace browser. The host passes the process-level choices, as a
standalone root makes them: `aiTransports` (the production pair is
`webworkDesktopAiTransports`; none configures no AI, since probing a transport
is a port scan), `scriptEditor` (the D33 analyzer-backed editor, whose summary
bundles are the host's assets), `auditLog` and `formulaBackend`. The module
forwards each and decides none.

## Webwork's editors and views in any Forge application

A section opens as a Forge tab of its own — `ForgeWebworkSectionEditor`, URI
`<locator>#<sectionId>` — in whichever panel application is shown, beside its
document's tab: through `WebworkForgeModule.openSection`, the
`webwork.openSectionTab` action ("Open section in its own tab", on an Explorer
row's or a section's context menu and in the View menu), or a
`<locator>#<sectionId>` URI handed to `openUri`, which is how Forge brings a
section tab back. The sections of one document share its one history: Forge's
undo and redo, the dirty indicator and an explicit save act on the document,
nothing is pushed into Forge's manager, and the history is not handed out
(`getUndoHistoryMetadata` is null). Dirty is measured against the saved state,
so undoing back to the last save clears it. The tab's view state is its view
mode and the selected block. Closing a section tab leaves the document open;
the document closing closes it, and a Save as moves it to the copy. Forge's
undo conformance harness runs over a section editor
(`test/wonecmpc31_section_editor_conformance_test.dart`).

The module's views — Explorer, Search, Outline, Categories, Boards, AI Trail,
Collaboration — render the session state. The status line's background
indicators are status-bar items: the workspace's sync state (select to sync
now), undelivered annotations (select to retry) and why AI is unavailable
(select to retry), each shown while it has something to say. The formatting
group is Forge actions in the Edit menu, one per `webworkFormattingActions`
entry, sent to the focused rich-text body.

## Registering it with a Forge shell

`WebworkForgeModule` is the D12 §4 module. Register and activate it, and Forge
opens the three container forms — a `.webwork` folder, a `.webwork.zip`, a
`.webwork.kdbx` — through the module's `openUri`, which Forge asks before it
reads a file as text (see "Which files it claims" below). Every document
opens into the module's one session `WebworkAppState` (`webworkForgeDefaultApp`:
every storage tier, both codecs, the content views), built on `activate` and
disposed on `deactivate`, and gets a Forge tab of its own: a
`ForgeWebworkEditor` that renders that document's section tabs and the one last
in front. Closing the tab closes the document in the session. The module
contributes the `webwork.*` actions with shortcuts and context menus, five
side-panel views (Explorer, Search, Outline, Boards, Collaboration), a status
item and a settings panel. The views render the session state, so the
Explorer, Search and Boards list every open document, as the standalone
shell's areas do; the actions and the status item follow the active Webwork
editor. The two fronts follow each other: activating a Forge tab puts its
document's latest section in front of the session, and opening a section of
another document — an Explorer row, a search hit, a board card — brings that
document's tab forward. The Collaboration view and the two collaboration settings
sections render over the session's annotation controller (see "Collaboration
when hosted").

**The actions are generated, not written here.** `sharedActions` is one
`ForgeAction` per entry of `tom_webwork_ui`'s `webworkActions` table — the
Structure group, *New section*, *Annotations*, *Fold*, the sheet's row and
column commands, *Move card*, *Add appointment* — with the table's id, label,
icon and shortcut, enabled exactly when the editor is on screen and the table
offers the action at the active editor's focus (the Explorer row, the grid
cell or the board card its state reports), and run through the same `invoke`
the standalone surfaces call. Every one is also a context-menu contribution,
applicable where the table says the action applies, so the tree-node, cell
and card menus are the table's. `hostActions` are the module's own — open,
open folder bundle, show conflicts, print, copy with formatting, iCalendar
export — each named in `webworkHostActions` as a Forge one; saving, undo and
redo are Forge's standard actions. A test drives both hosts to the same focus
(a text section, a sheet cell, a board card, a calendar, a tree row) and
compares what each enables (`test/woneqr50_action_vocabulary_test.dart`).

**The hosted context menus are Forge's, drawn from the table.** Forge draws
module context-menu contributions keyed by a target kind; this module
contributes every shared action at every kind of place the table offers it —
`webwork.treeNode`, `webwork.cell`, `webwork.card`, `webwork.section` — plus
print, copy with formatting and iCalendar export at the editor-reported kinds,
each applicable where the table says, labelled as the table labels it there
(*Delete row 3*) and disabled with the table's reason as its tooltip. Every
hosted `WebworkAppState` is bound to the module as its
`contextMenuHost` (`showContextMenu`), so the Explorer row, the grid cell and
the board card hand their menus to Forge instead of drawing their own (and
draw their own when no Forge shell is on screen to draw it): the
request's focus becomes a `ForgeContextTarget` (`WebworkForgeContextTarget`
as its data, `webworkForgeTargetKind`), the surface's own commands become the
target's items, and a chosen table entry runs `invoke` at that focus — one
undo entry on the document's stack, the body performing what only it can. The
editor also answers `contextTargetAt` with a `webwork.section` target when the
active tab's body reports no finer unit (a text body, a calendar), so a
right-click there is the section's menu rather than Forge's generic one; cells
and cards it leaves to the bodies, which report them themselves. In the
standalone app `contextMenuHost` is null and the same surfaces draw the same
entries themselves. Test: `test/woneqrb13_hosted_context_menus_test.dart`.

`deactivate()` cancels the module's subscriptions to the shell and releases
every document it opened, its editor and its state; it saves nothing. Embedded,
`buildMain` is the editor pane alone — no D4 shell, icon bar, status line or
activity bar, which are Forge's to provide.

**The application that hosts this module is Webforge,
[`tom_webwork_webforge`](../tom_webwork_webforge/)**: Tom Forge whole, from
`tom_forge_app`'s suite library, with this module added as an extension —
documents named on the command line opened through `openUri`, and Webwork's
settings container in the application's own app-support directory. It is a
separate project from the standalone `tom_webwork_app`; both depend on Forge,
never the reverse.

The two hosts share `WebworkAppState` and `WebworkEditorPane`, not a fork:
whether a capability exists is the composition root's decision. The formula
backend choice is the standing example — the standalone root hands its state a
choice and the Settings area shows the section; a hosted state carries none,
and the same section in the same panel is absent.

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

D12 §2.1's three container forms, **by what the file is, not only by what it
is called.** The module's `openUri` — the path every Forge open takes first —
claims a file only when its name selects a form and what is on disk confirms it
(`webworkForgeClaim`): a `.webwork` name over a directory, a `.webwork.zip`
that is a ZIP holding the bundle manifest, a `.webwork.kdbx` that starts with
the KDBX signature (`WebworkDocumentFormat.probe`). A mis-named archive, a ZIP
or a text file named `.webwork.kdbx`, a path that does not exist and a plain
`*.kdbx` are declined there, and Forge keeps them. The editor's own
`canHandle` / `canHandleContent` answer by the same probe.

What bytes cannot decide is whether a KDBX file is Webwork's: the `webwork.*`
meta data is encrypted. A KeePass database named `*.webwork.kdbx` is therefore
claimed, and once its key opens it the store refuses it
(`WebworkForeignContainerException` — no `webwork.rootEntry` or no
`webwork.formatVersion`). The module turns that into a **decline that says
so**: no tab, no failed open in the Problems panel, a warning naming the file
and pointing at TomPass, and any key entered for it at the prompt is
forgotten. It is not handed back to Forge, whose next step would read a
KeePass database as text.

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
import 'package:tom_core_storage/settings.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Builds the editor a Forge shell hosts for one open Webwork document.
///
/// The `app` is the ordinary [WebworkAppState] a standalone build assembles —
/// the adapter picks no implementations of its own, so which storage backends
/// and which content views exist stays a composition-root decision.
ForgeWebworkEditor hostWebworkInForge(String locator) {
  final keys = WebworkKeyController(
    provider: TomMemoryKeyRegistry(),
    store: TomInMemoryKeyStore(),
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

Status: 0.1.0 — the Forge-integration surface is built and guarded: the editor, the module,
hosted keys and settings in Webwork's own container, the session's
collaboration controller and sync loop, early remembered keys, and the print,
copy and export commands.
