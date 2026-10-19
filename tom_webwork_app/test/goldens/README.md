# Golden shots of the section bodies and the shell

`wonetesta1_section_goldens_test.dart` draws every section type through the
real content-view registration in the real shell and compares the picture with
a baseline in `macos/`. Four contexts per type where they apply:

| Shot | What it is |
| --- | --- |
| `<type>_tab.png` | the section open in a tab (depth 0), light theme, 1280×800 |
| `<type>_tab_dark.png` | the same in the dark theme |
| `<type>_embedded.png` | the section embedded in a text host's section frame (depth 1) |
| `text_phone.png` | the text section in the phone shell, 390×844 |
| `todo_phone.png` | the todo section in the phone shell — each row's badges on a line under its title |
| `text_ai_written_tab.png` | a text section the AI generate action writes into while its tab is open |

The fixture (`support/golden_fixture.dart`) holds one non-empty section of
every type, so a body that shows nothing is visibly wrong.

`wonetesta7_shell_goldens_test.dart` draws the D4 shell around them, through
the **real desktop root** (`WebworkApp`) so every settings section, controller
and indicator is bound as a user sees it. Its shots are `shell_*.png`:

| Shots | What they are |
| --- | --- |
| `shell_explorer`, `_search`, `_categories`, `_boards`, `_collaboration` | the activity areas, a text section open |
| `shell_settings_device`, `_user` | the settings page's two tabs in a 1280×4400 window, two columns, the contents in the side panel |
| `shell_settings_phone_scale2` | the settings page full screen on a phone at text scale 2.0 |
| `shell_status_*` | the status line: no document, modified, conflicts, offline with a pending commit, key required, AI unavailable |
| `shell_iconbar_*` | the icon bar with a text body focused (formatting live) and with a sheet open (formatting off) |
| `shell_dialog_*` | W10–W14 and W17, new section, the location picker, the token prompt, unsaved changes, pending on quit, document properties |
| `shell_merge_three_panes`, `_two_panes` | the D5 §5 merge view with and without a base |
| `shell_script_*` | the D33 §5.4 result panel: running, succeeded, failed, narrowed, timed out |
| `shell_phone_*` | W6–W9: the phone shell, details sheet, cluster after a long hold, switcher, drawer, formatting sheet |
| `*_dark`, `*_scale2` | the dark theme and text scale 2.0 |

The root's data directory is `testlog/shell_goldens_data/`, given relative
to the package and cleared on every boot, so paths in a shot are the same on
every run, on every machine. Desktop
cases are drawn as macOS and phone cases as iOS (`TargetPlatformVariant`),
because the test binding's default is Android. Offline, pending and key-needed
states need a remote the real root does not have, so they are drawn over a
composed shell whose backend refuses.

`wonetesta10_workspace_goldens_test.dart` draws the D36 Workspace area in the
same real root, over a fixture folder written to
`testlog/workspace_goldens_root/notes/` on every boot. Its shots are
`workspace_*.png`:

| Shot | Shows |
| --- | --- |
| `workspace_all_files`, `_text_files`, `_quest_folder` | the tree under each built-in preset, two folders open, with the hidden counts |
| `workspace_hidden_list` | the list of hidden entries, each with the rule that hid it |
| `workspace_file_tab` | a plain text file (a shell script) opened from the tree, in the D36 §9.1 text editor with its encoding and line endings named |

`wonetesta11_todo_file_goldens_test.dart` draws the D36 §7 todo-file editor in
the same root, over a fixture folder written to
`testlog/todo_file_goldens_root/notes/` and removed after each case. Its shots
are `todo_file_*.png`:

| Shot | Shows |
| --- | --- |
| `todo_file_list`, `_list_dark` | a todo file as the D8 rows, with its header keys and its validity, in both themes |
| `todo_file_details` | the details editor over one of the file's todos |
| `todo_file_board` | the board over the file, a column per status |
| `todo_file_aggregate` | every todo file under the root, with the filters |

`wonetesta12_markdown_goldens_test.dart` draws the D36 §8 Markdown editor in
the same root, over a fixture written to `testlog/markdown_goldens_root/notes/`
and removed after each case. Its shots are `markdown_*.png`:

| Shot | Shows |
| --- | --- |
| `markdown_rendered`, `_rendered_dark` | a quest document in its editable rendered view — front matter and the docspec comment as "kept as written" blocks, a table, code — in both themes |
| `markdown_rendered_readonly` | the same document with CRLF line endings, the one thing the round trip refuses: the read-only reader, with its reason and *Edit source* |
| `markdown_source` | the same document in source: line numbers and highlighting |
| `markdown_split` | source and rendered side by side |
| `markdown_wysiwyg` | a plain note that round-trips, edited in its rendered view |

`wonetesta13_editors_goldens_test.dart` draws the D36 §9 editors in the same
root, over a fixture written to `testlog/editors_goldens_root/notes/` and
removed after each case. Its shots are `editors_*.png`. The `.env` shots are
taken with **Show values** off, as every open starts, and each case asserts
that no value of the fixture is on screen before it compares pixels; no shot
is ever taken with the switch on.

| Shot | Shows |
| --- | --- |
| `editors_text` | a shell script in the text editor: line numbers, its encoding and line endings named |
| `editors_env_table` | a `.env` file as its table — sections as headings, a commented-out entry told apart, an inline comment in its column, every value a three-dot link |
| `editors_env_raw_masked` | the same file raw: values as `•••`, read-only while the switch is off |
| `editors_yaml` | a YAML file as its tree beside its source, with the one schema finding at its line |

`wonetesta18_trail_goldens_test.dart` draws the D13 §12.5 AI trail view in the
same root. The trail is recorded straight into the session manager's trails on
a fixed local clock, so every entry kind is on screen and the times read the
same on any machine. Its shots are `trail_*.png`, each in both themes.

| Shot | Shows |
| --- | --- |
| `trail_all`, `_all_dark` | the panel docked below the editing area: the All tab, two sessions (one running), a tool call that failed, a retry, the answer |
| `trail_session`, `_session_dark` | one session's tab: the memory header, its instruction and context summary, thinking open, a tool card with its result, the Markdown answer and the run summary |
| `trail_phone`, `_phone_dark` | the phone: the trail as a bottom sheet opened from the status chip |

`wonetesta20_quest_view_goldens_test.dart` draws the D36 §11 quest view in the
same root, over a synthetic quest folder and trail bucket written to
`testlog/quest_goldens_root/ws/` and removed after each case. Its shots are
`quest_*.png`. A trail's heading emoji (🚀 🧠 🔧 …) are drawn from the
harness's emoji face (see *Fonts*): as outlines, where the app on a Mac draws
them in colour.

| Shot | Shows |
| --- | --- |
| `quest_md_trail`, `_md_trail_dark` | MD Trail: the default session's live trail rendered, a tool result under its summary label |
| `quest_trail`, `quest_prompts`, `quest_answers` | the chat session's trail source, prompts and answers |
| `quest_progress`, `_overview`, `_notes`, `_refresh`, `_docUpdate`, `_deferred`, `_decisions` | each quest document in its sub-tab, as highlighted source |
| `quest_currentPrompt` | Current Prompt: the chat literal prompt from the trail bucket |
| `quest_questions_missing` | a missing file said, its sub-tab kept |
| `quest_todos`, `_todos_dark` | Todos: the aggregate over the quest folder's todo files |
| `quest_sessions` | the session selector open |

## The rules

- **The marker is the verdict, the picture is the evidence.** Every case first
  checks that a known piece of its content is in the editor area — scoped to
  `WebworkSectionEditor`, because the Explorer and the TOC name every section
  and an unscoped search passes on the tree while the body is empty. A golden
  alone only says "the same as last time".
- **A shot that shows a defect is never a baseline.** Such a case is listed in
  `knownRedCases` (`support/golden_harness.dart`) with the todo that fixes it,
  and is reported as skipped with that sentence. The todo removes its entry,
  regenerates the shot and reviews it.
- **Every shot is readable.** `expectGolden` (`support/golden_harness.dart`)
  runs the contrast check (`support/contrast_check.dart`) on the shot's
  widget before comparing it: every visible text run must reach WCAG 2.2 AA
  against the surface painted behind it — 4.5:1, or 3:1 for large text
  (24 px, or 18.67 px bold) and for icons. Disabled controls and text that is
  offstage, transparent or outside the window are exempt, as WCAG exempts
  them. The background is the nearest `ColoredBox`, coloured `DecoratedBox`
  or non-transparent `Material` above the run, composited with any
  translucent layers between, so a finding names the colour pair and the
  nearest Webwork widget to change. A golden alone does not notice light grey
  on white; this does. Under `--update-goldens` the shot is written first and
  the check runs after, so a failing case still leaves its picture.
- **A label that must fit is measured here.** `expectTextWhole`
  (`support/text_fit_check.dart`) asserts that every paragraph under a widget
  is drawn whole — not ellipsized, not clipped, on no more lines than it may
  take. It runs in the golden cases rather than in a package's unit tests
  because those draw with the box test font, whose glyphs are squares one
  font size wide; here the real fonts are loaded. The Boards filters and the
  annotation panel's title and anchor line are held this way.
- **No shot names the machine taking it.** `expectGolden` also runs the
  path check (`support/path_check.dart`): no paragraph and no text field
  under the shot may contain the home directory of the account running the
  test or the package's absolute root. A committed picture of
  `/Users/<account>/…` records a user's path and fails for every other
  account and checkout, so the real-root cases pass their data and trail
  directories relative to the package (`testlog/shell_goldens_data`,
  `testlog/trail_goldens_data`, `testlog/trail_goldens_trails`), and the
  settings shots show those relative paths. The Workspace footer shortens a
  root's absolute path against a home directory (`~/…`); the harness gives the
  browser the package root as its home (`goldenHome`), so the footer reads
  `~/testlog/…` everywhere, and the check refuses any other `~/` path.
  `wonetestb20_path_check_test.dart`
  tests the check itself and is not tagged `golden`, so it runs everywhere.
- **Baselines are macOS only.** Font rasterisation differs per platform.
- **Time is fixed, not the machine's.** The shell state is built with
  `goldenClock` (`WebworkAppState.clock`): stopped at 09:00Z on the fixture day
  (2026-03-18), reading days at UTC+01:00. The calendar opens on that clock's
  today and writes every "local" time in its frame, so a calendar shot is the
  same on any day and in any zone. Every golden goes through the bare
  `registerWebworkContentViews` — the harness overrides no registration.
- **Failures go to `testlog/goldens/`** (gitignored), never beside the test.

## Fonts

The test engine draws glyphs from fonts the test loads, and as boxes
otherwise, and it has no platform fallback. `loadGoldenFonts` loads Roboto and
the Material icon font from the Flutter SDK running the test, registers Roboto
under the system and monospace family names the bodies use, and registers
macOS's `Apple Symbols` face, which both themes name first in their symbol
fallback (`fontFamilyFallback`). So the Explorer's `⧉` `↗` `↻` badges and the
editor's `●` `◯` `□` bullets are drawn from the face a Mac draws them with.
The themes then name the platform emoji faces; the harness registers Google's
monochrome Noto Emoji (SIL Open Font License 1.1), bundled in
`tom_webwork_testkit/lib/fonts/`, under the macOS name `Apple Color Emoji`, so
every machine draws an emoji the same way. `wonetestb21_emoji_font_test.dart`
draws each emoji the AI trail writes and fails when one comes out as the
missing-glyph box. Two consequences to know when reading a shot:

- Code and formulas are drawn in Roboto, not a monospaced face.
- An emoji is an outline glyph, not the colour picture a Mac shows.

## Running and regenerating

From `tom_webwork_app`, on macOS:

```bash
flutter test --tags golden test/goldens                    # compare
flutter test --tags golden --update-goldens test/goldens   # rewrite baselines
```

After `--update-goldens`, **open every changed PNG and look at it** before
committing — state per shot what it shows against what the fixture holds. A
regenerated baseline nobody looked at is how a defect becomes the expected
output. Under `--update-goldens` a case writes its shot before it checks its
marker, so a failing case still leaves its picture for review; that picture is
not to be committed.
