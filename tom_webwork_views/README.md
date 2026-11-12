# tom_webwork_views

The **one registration** of Webwork's content-type editors into the shell.

Every composition root has to tell the shell which editor draws which section
type. The desktop root and the browser root need the *same* answer — that is
the point of a second root existing, since an editor that does not build for
the browser is exactly the finding a browser build is there to produce. They
used to hold a copy each, about 170 identical lines, because the desktop root
imports `dart:io` and the browser root cannot depend on it. This package is the
place both can depend on.

## What is here

- **`registerWebworkContentViews(host)`** — registers the editors for the
  seven section types that have one into a `WebworkSectionEditorHost`'s
  registry (Webwork's `WebworkAppState` is one), and fills the annotation
  panel's two editor slots. What a body needs from the application at build
  time — the board's todo index, the calendar's clock, the password body's
  protected clipboard — it reads from its render scope's `host`, so the bodies
  render under any host:

  | Section type | Editor | From |
  | --- | --- | --- |
  | `text` | `WebworkDocumentEditor` at depth 0; `WebworkTextSectionBody` inside a host | `tom_webwork_documents` |
  | `spreadsheet` | `WebworkSheetGrid` | `tom_webwork_spreadsheets` |
  | `calendar` | `WebworkCalendarView` over a `WebworkEventIndex` | `tom_webwork_calendars` |
  | `todo` | `WebworkTodoChecklist` | `tom_webwork_todos` |
  | `kanban` | `WebworkBoardView` | `tom_webwork_todos` |
  | `script` | `WebworkScriptSectionBody` | `tom_webwork_ui` — C9 has no Flutter package of its own |
  | `password` | `WebworkPasswordSectionBody`, read-only in wave 1, over the shell's protected clipboard | `tom_webwork_passwords` |
  | `container` | `WebworkContainerBody` — each child through the §3.7 frame, embedded children first, then sub-sections; registered with `placesEmbeds: true` | `tom_webwork_ui` — the container belongs to no content package |

  Only `dataset` (wave 2) still reaches the shell's read-only fallback.

  The `password` body is drawn in the section's own tab and in a merge pane;
  a password section inside a host is the frame's D10 §1 projection (headline
  and a line saying where the fields are), whatever the registry holds. Both
  roots register it — the body links no KDBX code — and the browser root, which
  opens no encrypted document (D3 §5), never reaches it.

  The `text` split by depth is D6 §3.3: a section embedded in a host is a
  view, drawn read-only with its headings rebased, and is edited in its own
  tab. `test/woneprpd67_embed_is_a_view_test.dart` holds it.

  Two properties every body owes are asserted here **over the whole enum**,
  because only here do the real bodies meet the real frame:

  - **Block anchors (D2 §4.1).** Four registrations hand the body
    `data.onBlockSelected` — the D6 editor (caret block), the grid (cell), the
    checklist (row), the calendar (its own appointment). The rest report
    nothing, each for a stated reason: the board has no unit of its own (a
    card is another section's todo, anchored there by D8 §5.4), the script
    body is one block scalar, the text body at depth ≥ 1 is an embed, the
    password body has no unit (D10 §1: annotations are section-level), the
    container body has none (its children are other sections, each anchored
    in its own), and the fallback that draws `dataset` has no selection (the
    dataset's record *is* a unit; its wave-2 editor will offer it).
    `webworkSectionHasBlock` in core is exhaustive over the enum and is where
    each answer is decided.
  - **Unbounded height (D6 §1).** The §3.7 frame hands a body an unbounded
    height. `test/woneprpd81_every_body_renders_embedded_test.dart` embeds
    every type in a text host and asserts it renders; the grid, the checklist
    and the board all asserted there once, unseen by their own suites' stub
    bodies.

## The script editor (D33 §3)

`WebworkDartScriptEditor` is D33 §3's analyzer-backed editor
(`SummaryBackedDartCodeEditor` from `tom_forge/tom_dart_editor`), the
implementation both roots supply to the shell's `WebworkScriptSourceEditor`
seam. It is here, rather than in each root, for the reason the registration is:
two roots, one editor. `openWebworkDartScriptEditor` registers a root's summary
scope and proves it analyses before the editor is offered. It runs two probes,
because an analyzer that is not ready answers "no findings" exactly like a
clean program: an undefined name must be flagged, and `document.require('x')`
must be clean. The scope itself — bundles and the generated `SummaryScopes`
helper — belongs to each root, because Flutter asset keys are package-relative.
`webworkScriptEditorScope` and `webworkScriptEditorImplicitImports` are what
each root's scope test holds its generated helper to.

## What is deliberately not here

- **Nothing a root decides.** No storage backend, no key binding, no document
  codec, no annotation store. A root still states what its build contains; this
  package only removes the one statement that was the same in every root.
- **Nothing of the shell.** `tom_webwork_ui` names none of the editors and does
  not depend on this package. The arrow runs root → views → shell.

## Entry point

`package:tom_webwork_views/tom_webwork_views.dart` — the only one. It pulls in
Flutter, the shell and the five content-type packages, and through them
`appflowy_editor`, `pluto_grid`, `table_calendar` and `url_launcher`.

## Example

```dart
import 'package:flutter/material.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

void main() {
  final keys = WebworkKeyController(
    provider: TomMemoryKeyRegistry(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    // No storage backends here: which exist is a root's decision (D3 §5).
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
  );

  // The one call every composition root makes. After it, `text`, `todo`,
  // `kanban`, `spreadsheet`, `calendar`, `script` and `password` sections
  // render through their real bodies, and the annotation panel can add a todo
  // or an appointment.
  registerWebworkContentViews(app);

  runApp(MaterialApp(
    home: WebworkAppScope(state: app, child: const WebworkShell()),
  ));
}
```

The compiled form is `example/readme_example.dart`.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D4 §1.2, the content-view registry seam).

Status: 0.1.0 — green under `flutter test`, with no network, credential or
device needed.
