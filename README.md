# Webwork

Universal document format and UI for hierarchical, multi-type content with AI
integration — a "second brain" whose documents hold rich text, spreadsheets,
todos, kanban boards, calendars, scripts and passwords in one tree, and are
serialized two ways over **one** in-memory model: a plaintext YAML bundle
(directory or ZIP) and an encrypted KDBX container.

## Packages

Webwork's packages live in two repositories. **This one holds the
applications and the tooling that tests them**; Webwork's **libraries** live in
[`tom_forge_modules`](../tom_ai/modules_forge/) (`tom_ai/modules_forge`), beside
Forge's, because Tom Forge and Webwork are two sides of one construction kit
(the placement rule: `tom_ai/modules_forge/_agent_guidelines/index.md`). A
library never depends on an application; an application depends on libraries
only.

The applications and their tooling, here:

| Package | What it is | Governing spec |
| --- | --- | --- |
| [`tom_webwork_app`](tom_webwork_app/) | The standalone **desktop** composition root — the shell over the local filesystem and GitHub | D3, D4 |
| [`tom_webwork_web`](tom_webwork_web/) | The **browser** composition root — the same shell over GitHub and git on a server; a separate root rather than a flag, because every decision a root makes differs | D3 §5 |
| [`tom_webwork_mobile`](tom_webwork_mobile/) | The **phone and tablet** composition root (iOS, Android) — the same shell over local storage in the app's documents folder, GitHub and git, with the settings key in the Keychain / Keystore; no AI, no Workspace browser, no script editor | D3 §5, D4 §1.1 |
| [`tom_webwork_build`](tom_webwork_build/) | The **manually driven CI** — the stages that analyze, test, audit and build every package, strictly serially and keeping every log, started by a person with `ci.sh` (macOS, Linux) or `ci.ps1` / `ci.cmd` (Windows). Tooling: nothing shipped depends on it | conformance (how the gates are run) |
| [`tom_webwork_webforge`](tom_webwork_webforge/) | **Webforge**, the desktop composition root — Tom Forge with all of its functionality and the Webwork full-screen application, switched by Forge's application switcher; desktop only, a project separate from `tom_webwork_app` | D37 §1.2 |

The libraries, in `tom_forge_modules`:

| Package | What it is | Governing spec |
| --- | --- | --- |
| [`tom_webwork_core`](../tom_ai/modules_forge/tom_webwork_core/) | W1, the document model — dual serialization, merge/history, categories, annotations, iCalendar, sync, the script host contract | D1, D2, D3, D28 |
| [`tom_webwork_structure`](../tom_ai/modules_forge/tom_webwork_structure/) | W3, the structural operations — extraction and inlining, section references, integration on save, templates, relocation, ingestion, sections in cells; plain Dart over W1 | D5 §1–§4, D7 §5–§6, D27 |
| [`tom_webwork_export`](../tom_ai/modules_forge/tom_webwork_export/) | W2, reading and export — the search index, the table of contents, the serialize visitor with its print, clipboard, text and HTML emitters, the slide list, the AI context; plain Dart over W1 | D2 §5, §6, D5 §7, §8, D13 §3 |
| [`tom_webwork_documents`](../tom_ai/modules_forge/tom_webwork_documents/) | Rich-text content type — `appflowy_editor` over Webwork's own persistence, plus the `webwork-embed` block | D6 |
| [`tom_webwork_spreadsheets`](../tom_ai/modules_forge/tom_webwork_spreadsheets/) | Spreadsheet content type — PlutoGrid plus Webwork's own Excel-style formula engine | D7, D34 |
| [`tom_webwork_calendars`](../tom_ai/modules_forge/tom_webwork_calendars/) | Calendar content type — `table_calendar` over Webwork's own appointment model | D9 |
| [`tom_webwork_todos`](../tom_ai/modules_forge/tom_webwork_todos/) | Todo and kanban content types — the checklist editor and the board; the model, codec and index live in core | D8 |
| [`tom_webwork_passwords`](../tom_ai/modules_forge/tom_webwork_passwords/) | Password content type — the D10 body, **read-only in wave 1**: the field set with the password masked, a thirty-second reveal, copies through the protected clipboard, foreign KDBX fields by name; the protected value, the typed fields and the KDBX mapping live in core | D10 |
| [`tom_webwork_scripts`](../tom_ai/modules_forge/tom_webwork_scripts/) | W4, the script DOM and the D35 agent document tools (interpreter-free default entry point), and behind `d4rt.dart` the D32 script host over the D4rt interpreter, the one package that may name an interpreter | D32, D33, D35 |
| [`tom_webwork_ai`](../tom_ai/modules_forge/tom_webwork_ai/) | The AI wiring — `tom_core_agentic`'s `agent_sdk.dart` provider and standalone transport configured for Webwork | D13 |
| [`tom_webwork_ui`](../tom_ai/modules_forge/tom_webwork_ui/) | The application shell — desktop/tablet and phone layouts, panes and tabs, sync status, merge view, print/export | D4, D5, D28 §8 |
| [`tom_webwork_views`](../tom_ai/modules_forge/tom_webwork_views/) | The one content-view registration — the call every composition root makes to put the editors into the shell's registry | D4, D6 §1 |
| [`tom_webwork_script_editor`](../tom_ai/modules_forge/tom_webwork_script_editor/) | D33 §3's analyzer-backed **script editor** over `tom_dart_editor`, which the desktop, web and Webforge roots supply to the shell; a package of its own so the content views carry no analyzer | D33 §3 |
| [`tom_webwork_workspace`](../tom_ai/modules_forge/tom_webwork_workspace/) | The **Workspace browser** — registered local folders shown as a tree, filtered by ordered rules and presets, every file opened as a tab; the file-tree port with atomic, revision-checked writes; the file editors — todo files edited as the D8 list, board and an aggregate over the root, writing only the bytes a change touches; Markdown rendered, in source or split; any other text; `.env` files as a table whose values hide behind one switch; YAML as a tree beside its source, validated against the schema it names. Linked by the desktop root only | D36 |
| [`tom_webwork_desktop`](../tom_ai/modules_forge/tom_webwork_desktop/) | The **desktop host capabilities** both desktop roots bind — the D3 §1 settings container and its bootstrap, the platform secret store, the D5 §8 print path and the D5 §7 two-flavor clipboard. Not a composition root: it supplies capabilities and decides no implementations | D3 §1, D5 §7/§8, D12 §5 |
| [`tom_webwork_file_drop`](../tom_ai/modules_forge/tom_webwork_file_drop/) | The **drop target** for files dragged in from the operating system, over `super_drag_and_drop`: the standalone and browser roots set it as the shell's `fileDrop`, and a file dropped on a tab becomes a section of its MIME type | D2 §2.5 |
| [`tom_webwork_forge`](../tom_ai/modules_forge/tom_webwork_forge/) | The **Tom Forge** adapter — `ForgeWebworkEditor` and `WebworkForgeModule`, on the Webwork side of the licence boundary because it depends on both shells. Hosted documents keep their settings and remembered keys in Webwork's own container, and print, copy with formatting and export iCalendar through the desktop capabilities; it adds the Webwork full-screen application to a Forge shell | D12, D37 §2 |
| [`tom_webwork_testkit`](../tom_ai/modules_forge/tom_webwork_testkit/) | Webwork's own **test fixtures** more than one package's suite needs — the script-editor summary check, the shared text and authorization coverage carriers, a root's resource mounts against its graph, the packages' texts installed in a test. A dev dependency only; nothing a product links names it | D33 §3.2; testing |

The Flutter UI and host capabilities Webwork extracted for any Tom application
are the nine Tom UI modules in `tom_ai/modules` (the public `tom_modules`
repository, BSD-3, published on pub.dev), one package per purpose:
`tom_ui_support` (readable colours, the editing-surface marker, the notice
queue), `tom_ui_testing` (the golden harness), `tom_host_ui` (the clipboard and
print path), `tom_credentials_ui` (the key, token and sign-in prompts, the
platform keychain), `tom_sync_ui` (the sync indicator, the merge view),
`tom_calendar_ui` (the date, time and repeat fields), `tom_file_editors` (the
file editors and the Markdown renderer), `tom_todo_ui` (the todo row and the
todo-file editor) and `tom_ai_trail_ui` (the AI trail view). The Webwork
packages take them by path.

Still to be built: `tom_kdbx_inspect` (D14), and
`tom_webwork_fileformats` (D23) in wave 2. The password type's editing half —
field editing, the generator, creation — is a separate todo (`wtwoprp32`).

Each package's README covers its entry points, its public surface and a
runnable example; the specifications live in the quest folder.

## Verifying

Nothing verifies this repository automatically — no workflow, no scheduled
job, by decision. The whole verification is one command, run by hand from the
repository:

```bash
cd tom_webwork_build && ./ci.sh :all      # Windows: ci.cmd :all
```

It analyzes and tests every Webwork package — the applications here and the
libraries in `tom_forge_modules`, found from the applications' path
dependencies — runs the package-seam and licence audits, builds the web and desktop roots, verifies the packaged AI server and
runs Forge core's suite — one step at a time, under the workspace flutter
lock — and ends with one summary line naming any red step and its log.
[`tom_webwork_build/README.md`](tom_webwork_build/README.md) documents every
stage, where the logs land, and how to report a red.

## Architecture in one paragraph

`tom_webwork_core` owns the format and every model that must work without
Flutter — which is why a content type's normative model, codec and
cross-cutting index live there and only its editor lives in the type package.
The KDBX serializer sits behind its own library entry point, so a plaintext
build links no KDBX code. Content editors reach the shell through a registry, so
`tom_webwork_ui` depends on `tom_webwork_core` and nothing else. The
composition happens in the roots, `tom_webwork_app`, `tom_webwork_web` and
`tom_webwork_mobile`, which register the same editors through
`tom_webwork_views`.

## License

**BSD-3-Clause** for every package in this repository and for Webwork's
libraries in `tom_forge_modules`, like the rest of the Tom workspace. One third-party dependency is file-level copyleft:
`appflowy_editor`, offered as AGPL-3.0 or MPL-2.0, is used under MPL-2.0 from
a fork whose modified files stay MPL-2.0 with their source available
(`tom_forge_modules`' `THIRD_PARTY.md`). No GPL, AGPL or LGPL package may enter a lock here, and a
test fails when one does.

The dependency arrow runs **Webwork → Tom Forge and never the reverse** — an
architecture rule, not a licence one: Forge is the platform and Webwork an
application composed into it. The Forge integration lives in a Webwork-side
package (`tom_webwork_forge`), not inside `tom_forge_ui`. The Tom UI modules
depend on no `tom_webwork_*` package (the seam audit's REUSABLE rule).

The full text is in [`LICENSE`](LICENSE), and every package carries the same
text beside its own README, so a package taken out of this repository still
carries its grant. The licence covers this repository only; Tom Forge and the
other repositories of the workspace state their own terms.

The work of others that Webwork is built on is listed with its terms in two
files, each for its own repository's packages: what the applications add, the
AI server payload among it, in [`THIRD_PARTY.md`](THIRD_PARTY.md), and what the
libraries are built on, the forks they modify among it, in
[`tom_forge_modules`' `THIRD_PARTY.md`](../tom_ai/modules_forge/THIRD_PARTY.md).

Quest context: `_ai/quests/webwork/` — start with `overview.webwork.md` and
`specification.webwork.docspecs.md`.
