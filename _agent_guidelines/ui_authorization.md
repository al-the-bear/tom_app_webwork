# UI authorization in Webwork

The rules are the workspace guideline **`ui_authorization.md`** (read it with
`tomAi_readGlobalGuideline`): an element's authorization path is its text id
under its scope; one language-independent `lib/resources/<package>_auth.json`
per package declares the protectable elements; four grades, `none`,
`disabled`, `read`, `full`; actions checked where shown and again when run;
the application's `auth_policy.yaml`; the coverage check. Forge's page
(`tom_ai/modules_forge/_agent_guidelines/ui_authorization.md`) applies to the
kit types Webwork uses (actions, views, editors, configuration descriptions).
Texts and scopes are [i18n.md](i18n.md).

This page holds only what is Webwork's own.

## Element ids

An element's id is its text id without the key, in its own package
(`<package>.<id>` once mounted, [i18n.md](i18n.md) § Scopes). Where the
component is on the kit, the kit's helpers form the id, so Webwork and Forge
grade the same path:

| Element | Id | Kit helper |
| --- | --- | --- |
| Action (a command, a menu entry, a tool-bar button) | `actions.<name>Action`, from its title `ForgeText.id('actions.<name>Action.label')`; `authId:` where the title is shared | the action's `authPath` |
| Area (Explorer, Search, Boards, Collaboration, Workspace, …) and view | `views.<name>View` | `forgeViewAuthId` |
| Section editor (one per body type) and file editor | `editors.<name>Editor` (`editors.richtextEditor`, `editors.spreadsheetEditor`, `editors.todoFileEditor`) | `forgeEditorAuthId` |
| Configuration description, section, group, setting | `configuration.<id>Panel` and below | `forgeConfigurationAuthId`, `forgeSectionAuthId`, `forgeGroupAuthId`, `forgeSettingAuthId` |
| A part of a view or editor shown or disabled on its own (a row's button, a toggle, the *Agent* section of the todo details) | its own id, its suffix by its control (`agent.agentSection`, `checklist.addIconButton`) | — |

Interactive widgets with a `tomId` grade themselves; a part drawn without one
asks `textScope.auth('<id>')` (or `TomAuthorization.resolveAuth` of the
resolved path) during build.

## The grades of a Webwork editor

- **`full`** — the editor edits.
- **`read`** — the section is shown and takes no edit, exactly as its
  `readOnly` form (the D5 §5 merge pane): no input, no structural command, no
  write through the D2 §2.3 API; selecting and copying stay. The switch is
  Webwork's, once, per document: `WebworkAppState.setReadOnly` (one hold per
  host editor) and `isReadOnly`, which the section frame reads to build the
  content view `readOnly`, lock its source view, drop target and category
  chips, and which makes every `WebworkAction` that changes the document
  (`changesDocument`) unavailable. Hosted in Forge, the kit sets
  `ForgeEditor.authorizationReadOnly` and `ForgeWebworkEditor` passes it
  through. Webwork's own shell grades each open section tab by its editor
  (`tom_webwork_ui.editors.<type>Editor`, `webworkSectionEditorGrade`): a
  tab whose editor is below `full` holds its document read-only, one hold
  per tab (`WebworkAppState.syncTabGrade`), checked again when the open set
  or the grades change and dropped when the tab closes.
- **`disabled`** — the editor is listed inactive where an editor is chosen,
  and a section only it takes opens read-only (in the shell: the tab holds
  the document read-only, as at `read`).
- **`none`** — not offered; a section only it takes shows the not-permitted
  text instead of its body (in the shell: `editors.notPermittedText`, the
  tab still holding the document read-only).

An action that changes a document is checked **where it is shown** (the
presenting element hides it at `none` and greys it out under the
not-permitted tooltip at `disabled` and `read`) **and again when it runs**
(the kit's `forgeActionMayRun`, or the action's own check of its grade), so
a shortcut cannot reach what a menu hides. A Webwork action that writes is
tagged `edit`; one that sends content out (copy with formatting, export,
print, an AI request) `export`.

## Tests and policy

- A component with grades has a `withAuthGrades` test per grade that changes
  what it does, its paths `<package>.<id>`.
- `test/auth_coverage_test.dart` calls `expectWebworkAuthCoverage` with the
  shared carriers of `tom_webwork_testkit` ([i18n.md](i18n.md) § Tests).
- The roots assemble the authorization file with `buildkit :tom-resources`
  and install it before the first widget with `webworkInstallAuthorization`
  (`tom_webwork_ui`); `WebworkResourcesScope`, once above the shell, holds
  the `TomAuthorizationScope` that rebuilds it on `TomAuthorization.refresh()`.
- **No policy** (webwork decision `05d_woneb2`): Webwork is single-user and
  has no principal of Tom Core's, so every element has its package default.
  A policy is one `auth_policy.yaml` beside a root's `buildkit.yaml` when
  teams bring roles (wave 1b2) or the web version runs on a server; the
  adapter is installed already, with a principal callback for then.
- Each root's `test/woneb2_texts_and_grades_test.dart` grades one element
  `none` through the installed adapter and sees it gone.

<!-- markdownlint-disable-file MD013 -->
