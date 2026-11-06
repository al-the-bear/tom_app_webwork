# tom_reusable_ui

Reusable Flutter UI and host capabilities for Tom applications. Each
component lives in its own folder under `lib/src/<component>/`; the package
depends on no application package, so it can move to a repository of its own
unchanged.

License: BSD-3-Clause (see [LICENSE](LICENSE)).

## Components

| Component | Folder | What it does |
| --- | --- | --- |
| Clipboard | `lib/src/clipboard/` | Copy with formatting — HTML and plain text placed together, in one act (`TomRichClipboard`, `tomPlaceOnBrowserClipboard`); protected-value bindings for `tom_basics`' `TomProtectedClipboard` (`TomFlutterClipboardPort`, `TomDesktopClipboardPort`). |
| Secret store | `lib/src/secret_store/` | The platform keychain (Keychain, libsecret, Credential Manager) as `tom_core_storage`'s `TomSecretStore`, under a key prefix the application names (`TomPlatformSecretStore`); on macOS the login keychain, which needs no entitlement. |
| Print | `lib/src/print/` | Printing one self-contained HTML document through the platform's own print dialog, which also saves a PDF (`tomPrintHtmlWithPlatform`, `tomPrintHtmlInBrowser`). |
| Credentials | `lib/src/credentials/` | Asking for a container key and an access token with the same dialogs everywhere. The key fields (`TomKeyFields`: passphrase with show/hide, a key file through the host's `TomKeyFilePicker`, "remember for this file") over a `TomKeyStepController`; the key step of creating or converting (`TomKeyStep`: the default key or one for this file); the key prompt when no configured key opens a container (`showTomKeyDialog`, answering a `TomKeyRequest` of `tom_core_storage`'s `TomKeyMaterial`). The token keeper port (`TomTokenKeeper`, `TomSessionTokenKeeper`), the token dialog (`showTomTokenDialog`) and the flow that asks when a backend needs a token and tries again (`withTomTokenFlow`); the status-line sign-in (`TomSignIn`, `TomSignInIndicator`). No operation returns a secret. |
| Merge view | `lib/src/merge_view/` | A three-way merge view over any conflicts (`TomMergeView`): a conflict list (a dropdown on a narrow screen), the sides — base, ours, theirs, or two when there is no base — the decision bar and the result. The application supplies the rows (`TomMergeRow`, `TomMergeSide`), draws each row kind's versions through a `TomMergeRendererRegistry`, and writes a confirmed `TomMergeResolution`; a side whose content is unreachable is explained and cannot be taken; `TomMergeFieldTable` is the label/value table for scalar items and masked values. |
| AI trail | `lib/src/trail/` | The live trails of AI sessions over `tom_llm`'s `LlmTrails` (`TomAiTrailView`): an **All** tab and one tab per session, the run header with its instruction, thinking collapsed and dimmed, answers as Markdown (`TomTrailMarkdown`), each tool call a card with its arguments, status and result, retries and notices as lines, and a per-run summary of model, duration, tokens and cost; a filter, Copy, the header saying where a session's trail is written. Sessions are created, renamed and removed from the tab menu, and an application's runs are docked in their session's tab (`TomDockedAiRun`). As a panel below an editing area with a splitter (`TomAiTrailPanel`, `TomAiTrailSplitter`), a status-line chip (`TomAiTrailChip`) and a phone bottom sheet (`showTomAiTrailSheet`), over one `TomAiTrailController`; the host binds its device state, its trail files and its notice surface (`showNotice`). `TomAiSessionPicker` chooses the session a gesture runs in. |
| Notices | `lib/src/notices/` | The one way a surface shows a notice (`tomShowNotice`): it times out even with an action, after a duration that fits its text (`tomNoticeDuration`), and it has a **kind** — a notice replaces an earlier one of its kind whether on screen or waiting, while notices of other kinds still follow one another. |
| Golden harness | `lib/src/golden/` | Test support behind `testing.dart`, described below. |
| Network wait | `lib/src/testing/` | Test support behind `testing.dart`: `tester.pumpUntil(finder)`, `pumpUntilGone` and `pumpUntilTrue` (`TomPumpUntil`) let real time pass between frames until a load that finishes in real time has arrived — which `pumpAndSettle` cannot wait for while a progress indicator keeps scheduling frames — and fail naming what was waited for and what the screen held (`describeTomScreen`). The policy is `tom_test_support`'s `tomPumpUntil`. |
| Frame | `lib/src/after_build.dart` | Running a change after the frame being built, when a notifier fires mid-build (`tomRunAfterBuild`). |
| Calendar fields | `lib/src/calendar/` | Date and time entry over `tom_calendar_model`'s UTC storage, shown and read in the `CalendarTimeFrame` the host gives — the device's for a screen, UTC for an all-day date, whose day must not move (`TomDateField`, `TomTimeField`); the repeat control, which builds a rule of the interpreted recurrence subset, writes it back with `CalendarRecurrenceRule.format`, and shows a rule outside the subset read-only and kept exactly as written (`TomRecurrenceField`). |
| Todo widgets | `lib/src/todo/` | One todo over `tom_todo_model`'s shared model: the row (`TomTodoRow` — checkbox, title, badges, row menu; **controlled**, it owns no state and reports every change, so one host writes a document body and another a store), the facet badges a row and a board card both wear (`TomTodoBadges`), and the details editor that edits a copy and returns it (`showTomTodoDetails`, with `TomTodoCandidate` for the dependency picker and `tomCopyTodoDetails`). |
| Todo-file editor | `lib/src/todo_file/` | A `*.todo.yaml` file as a list of todo rows (`TomTodoFileEditor`) over a host (`TomTodoFileEditorHost`, a `TomYamlEditorHost` adding the validator, the relocator, a clock, the author, a todo to select and save): the file read into `tom_todo_model`'s model and written back as splices of the changed keys (`TomTodoFileController`), the header's file-level keys, filters, drag to reorder, add with a date-code id and the stem-reuse warning, the details editor, validation against the schema the file names with each problem at its todo (`TomTodoFileValidator`), archive and delete as one undoable move to the `-archived` / `-deleted` sibling with the decisions journal (`TomTodoRelocator`), and the YAML source. Three views are the host's to offer: a board (`board`), every todo file under a root (`aggregate`, a `TomTodoAggregateSource` drawn by `TomTodoAggregateView`, found by `tomScanTodoFiles`), and moving and copying todos to other places (`transfer`, a `TomTodoFileTransfer`); a host that supplies none gets the list and the source. |
| Readable colours | `lib/src/colour/` | A hue kept and its lightness moved until it meets WCAG AA on its background (`tomReadableOn`), a tinted chip's three colours from one hue (`tomTintedChip`), and the ratio both use (`tomContrastRatio`). |
| File editor host | `lib/src/file_editor/` | What a file editor asks of the application: the file's `tom_file_session` session, its name and path, undo and redo routed through the application, a notice, the protected clipboard (`TomFileEditorHost`); for YAML the schema cache (`TomYamlEditorHost`, `TomSchemaCache` — the schema a file names in its `# yaml-language-server: $schema=` comment, resolved against the file and compiled once); for Markdown the view mode, an anchor to open at, links and optional rich editing (`TomMarkdownEditorHost`, `TomMarkdownRichEditing`). The source editor every file editor edits in (`TomTextSource`: monospaced, line numbers, highlighting, find, undo and redo reaching the host), and the session as a `Listenable` (`TomFileSessionListenable`). |
| Text editor | `lib/src/text_editor/` | Any text file (`TomTextFileEditor`): the header names the encoding and line endings the session writes back (`tomEncodingLabel`, `tomLineEndingsOf`); a file over the session's size limit is read-only with the reason. |
| `.env` editor | `lib/src/env_editor/` | A `.env` file as a table of entries (`TomEnvFileEditor`) over `tom_file_session`' codec: section headings, commented-out entries by their checkbox, every edit one line. **Show values** is off on every open; a hidden value is a link offering *Copy* through the host's protected clipboard, *Show* for that one value and *Edit…* in a masked field; the raw view is masked and read-only while the switch is off. No value reaches a label, a history entry, a notice or an error. |
| YAML editor | `lib/src/yaml_editor/` | A YAML file as a collapsible tree beside its source (`TomYamlFileEditor`): a node selects its text, a parse error stands at its line over the greyed last good tree, and the schema the file names is applied with each finding listed at its line. |
| Markdown editor | `lib/src/markdown_editor/` | A Markdown file rendered, as source, or split with the rendered side following (`TomMarkdownFileEditor`), with an outline of its headings in all three (`tomMarkdownOutline`). The reader (`TomMarkdownRendered`) draws the GitHub-flavoured AST and keeps front matter and HTML comments visible; an image on the web is fetched and any other read through the file's own file system. An anchor link scrolls; every other link is the host's. Rich editing in the rendered view is offered only when the host has it and its check says the file comes back byte for byte; otherwise the reader names what would change and offers the source. |
| Editing surface | `lib/src/editing/` | Marking the text field a host's clipboard and text commands act on (`TomEditingSurface`, of a `TomEditingSurfaceKind` — rich text, a cell editor, a secret — with the `TomEditingCommand`s it performs), and finding the one that has the keyboard focus (`tomFocusedEditingSurface`, `tomPerformFocusedTextCommand`), so a host offers cut, copy and paste only where they apply. |
| Sync status | `lib/src/sync_status/` | How a `tom_core_sync` status reads to a person (`TomSyncPresentation.of` over a `TomSyncSummary`: one line, a tooltip, a tone, the action it asks for — the key prompt or the merge view — and an upload ring), and the status-line widget that shows it (`TomSyncIndicator`). |

## Entry points

| Import | Holds | Platforms |
| --- | --- | --- |
| `package:tom_reusable_ui/tom_reusable_ui.dart` | `TomClipboardPlacement`, `TomPlaceOnClipboard`, `TomPrintHtml`, `TomFlutterClipboardPort`, the credential prompts, the merge view, the sync status, the AI trail, the calendar fields, the todo widgets, the todo-file editor, the appointment editor, the editing surface, the readable colours, the file editors | all (no `dart:io`, no `package:web`) |
| `package:tom_reusable_ui/desktop.dart` | the above, plus `TomRichClipboard`, `TomDesktopClipboardPort`, `tomPrintHtmlWithPlatform`, `TomPlatformSecretStore`, and the pure builders `tomCfHtml`, `tomWindowsText`, `tomAppleScriptClipboardProgram` | macOS, Linux, Windows |
| `package:tom_reusable_ui/testing.dart` | the golden harness: `loadTomGoldenFonts`, `tomGoldenEmojiFontFile`, `useTomTestlogComparator`, `tomGoldenTestWidgets`, `tomGoldenSkipFor`, `expectTomGolden`, `expectTomShot`, `expectTomReadable`, `findTomLowContrast`, `tomContrastScan`, `expectTomNoMachinePaths`, `tomMachinePathIn`, `tomGoldenHome`, `expectTomTextWhole`; the network wait: `TomPumpUntil`, `describeTomScreen`, `tomDefaultPumpUntilTimeout`, `tomDefaultPumpUntilStep` | a test (imports `flutter_test` and `dart:io`) |
| `package:tom_reusable_ui/web.dart` | the above portable part, plus `tomPlaceOnBrowserClipboard`, `tomPrintHtmlInBrowser` | browser (a VM test gets stubs answering "could not") |

## Usage

```dart
import 'package:flutter/services.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_reusable_ui/desktop.dart';

const channel = MethodChannel('my_app/clipboard');

// Copy with formatting: both flavours, and an honest answer.
final placed = await const TomRichClipboard(channel: channel)
    .place(html: '<p><b>Hello</b></p>', text: 'Hello');
if (placed == TomClipboardPlacement.plainTextOnly) {
  // Say so: the paste will have no formatting.
}

// A password copy that clears itself after 30 s.
final protected = TomProtectedClipboard(
  port: const TomDesktopClipboardPort(channel: channel),
);
await protected.copy('hunter2');

// Print (or save as PDF) through the platform's dialog.
await tomPrintHtmlWithPlatform('Report', '<html>…</html>');
```

A merge view over an application's own conflicts:

```dart
import 'package:flutter/material.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

class NoteRow extends TomMergeRow {
  const NoteRow(this.id, this.ours, this.theirs);
  final String id;
  final String? ours;
  final String? theirs;
  @override
  String get kind => 'note';
  @override
  String get locator => 'notes.json';
  @override
  String get key => TomMergeRow.joinKey([locator, id]);
  @override
  String get headline => id;
  @override
  String get subtitle => 'note';
  @override
  List<TomMergeSide> get sides =>
      [TomMergeSide('ours', ours), TomMergeSide('theirs', theirs)];
  @override
  TomMergeResolution get seed => TomMergeResolution(value: ours, source: 'ours');
}

Widget review(List<NoteRow> rows) => TomMergeView(
      rows: rows,
      renderers: TomMergeRendererRegistry()
        ..register('note', (context, request) => Text('${request.value}')),
      onConfirm: (row, resolution) async {
        // Write resolution.value into the note, then retire the conflict.
      },
    );
```

The AI trail over an application's sessions:

```dart
import 'package:flutter/material.dart';
import 'package:tom_llm/tom_llm.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

final trails = LlmTrails(); // the session manager's, in an application
final trail = TomAiTrailController(trails: trails)
  ..showNotice = (context, {required kind, required message}) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

Widget panel() => TomAiTrailView(controller: trail);
```

A file editor over an application's own file:

```dart
import 'package:flutter/material.dart';
import 'package:tom_file_system/io.dart';
import 'package:tom_file_session/tom_file_session.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

class NotesHost implements TomFileEditorHost {
  NotesHost(this.session, this.clipboard);
  @override
  final ForgeFileSession session;
  final Future<void> Function(String) clipboard;
  @override
  String get name => session.path.split('/').last;
  @override
  String get filePath =>
      session.fileSystem.root.resolve(session.path).toFilePath();
  @override
  Future<void> undo(BuildContext context) => session.undo();
  @override
  Future<void> redo(BuildContext context) => session.redo();
  @override
  void notice(BuildContext context, String message, {required String kind}) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
  @override
  Future<void> copyProtected(String value) => clipboard(value);
}

Future<Widget> openEnv(String folder) async {
  final session = ForgeFileSession(
      fileSystem: TomLocalFileSystem(folder), path: '.env');
  await session.load();
  return TomEnvFileEditor(host: NotesHost(session, (v) async {}));
}
```

## The golden harness

`package:tom_reusable_ui/testing.dart` is for an application's golden suite.
A golden is only worth having if a person can look at it and say whether it
is right, so the harness makes a shot readable and every case assert more
than "the same as last time":

- **Real fonts.** `loadTomGoldenFonts` loads Roboto and the Material icons
  from the Flutter SDK the test runs on and registers Roboto under the system
  and monospace family names (the test engine otherwise draws every glyph as a
  box); it registers the macOS `Apple Symbols` face and a bundled monochrome
  Noto Emoji (`fonts/`, SIL OFL 1.1, outside `lib/` and declared as no asset)
  under the names `Apple Symbols` and `Apple Color Emoji`, so a theme that
  falls back to those draws symbols and emoji from a face. Goldens are compared
  on macOS only (`tomGoldenSkipReason`): rasterisation differs per platform.
- **Failures in `testlog/goldens/`.** `useTomTestlogComparator` installs a
  comparator that writes failure images there (gitignored), never beside the
  test; `expectTomGolden` refuses to compare without it.
- **A defect is never a baseline.** `tomGoldenTestWidgets` skips a case listed
  as known red with the sentence naming the work that fixes it, in the report.
- **Content before pixels.** `expectTomShot` checks that a marker is drawn in
  the area that should hold it before comparing, so an empty body fails with
  its reason.
- **Readable.** `expectTomGolden` runs the contrast check first: every visible
  text run and icon reaches WCAG 2.2 AA against the surface painted behind it
  (4.5:1, or 3:1 for large text and icons), disabled and invisible text
  exempt; a finding names the colours and the nearest keyed widgets. A
  disabled control is a Material control switched off, an `InkWell` /
  `InkResponse` nothing can press, or anything whose semantics say it is not
  enabled. `tomContrastScan` returns the findings and the runs an exemption
  skipped, each with its reason (`tomContrastDisabled`, `tomContrastHidden`),
  so a case can assert why a faint control was not held to the rule.
- **No machine paths.** It also refuses a shot that draws the home directory
  of the account running it or the package's absolute root, in a paragraph or
  a text field (`expectTomNoMachinePaths`); give anything that shortens a path
  against the home `tomGoldenHome` so it reads `~/testlog/…` everywhere.
- **Labels drawn whole.** `expectTomTextWhole` asserts a label is neither cut
  nor on more lines than it may take — measured here because the real fonts
  are loaded.

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_reusable_ui/testing.dart';

void main() {
  setUpAll(() async {
    await loadTomGoldenFonts();
    useTomTestlogComparator('test/goldens/home_test.dart');
  });

  tomGoldenTestWidgets('the home page', 'home', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Text('Hello')));
    await expectTomShot(
      tester,
      shot: find.byType(MaterialApp),
      content: find.byType(MaterialApp),
      marker: 'Hello',
      reason: 'the greeting is drawn',
      path: 'macos/home.png',
    );
  }, knownRed: const {});
}
```

## What a host application provides

The Dart halves run everywhere; three things need native code in the host
application's runner, answering one `MethodChannel` the host names and passes
in:

| Platform | Method | Arguments → answer | Used by |
| --- | --- | --- | --- |
| Linux (GTK) | `place` | `html` (UTF-8 bytes), `text` → `bool` | `TomRichClipboard` |
| Windows (Win32) | `place` | `html` (a CF_HTML payload from `tomCfHtml`), `text` (CRLF) → `bool` | `TomRichClipboard` |
| macOS | `placeConcealed` | `text` → the pasteboard's new `changeCount` | `TomDesktopClipboardPort` |
| macOS | `clearIfUnchanged` | `changeCount` → `bool` | `TomDesktopClipboardPort` |

macOS copy-with-formatting needs no runner code: one `osascript` statement
sets both flavours. A runner that does not answer the channel is not an error:
copy-with-formatting reports `plainTextOnly`, and the protected-value binding
falls back to Flutter's clipboard with a text comparison.

The Webwork application's runners are a complete example: `tom_webwork_app`'s
`linux/runner/webwork_clipboard_gtk.cc`, `windows/runner/webwork_clipboard_win32.cpp`
and `macos/Runner/MainFlutterWindow.swift`, on the channel
`tom_webwork_app/clipboard`; `tom_webwork_app/tool/clipboard_check/run.sh`
exercises the Linux and Windows halves in containers.

## Tests

`flutter test` runs the pure builders (CF_HTML byte offsets, AppleScript
escaping and hex, CRLF), the channel flows against a mocked runner, the
protected-value bindings against a mocked platform clipboard, the secret
store against the keychain plugin's mocked channel, the key fields, key step
and key prompt, the token dialog, flow and session keeper, and the sign-in
item through sign-in and sign-out, the sync presentation's
branch order and the indicator's actions, and the merge view over a test row
kind — seeding, taking a side, deletion, an unreachable side, the narrow
layout and the renderer registry, and the AI trail view — every entry kind,
two concurrent sessions, closing a tab, the filter and Copy, collapsing and
following, the header, sessions created, renamed and removed from the view,
a notice reaching the host's surface, and the calendar fields — a time
and a date read and written in the frame given, an all-day date that keeps
its day, and the repeat control over Apple's yearly rule and a rule it does
not edit, the todo row reporting a toggle and a commit while changing nothing
itself, the badges, the details editor returning a copy, the readable
colours, the notice queue's replacing and timing out, the golden harness's
checks each with a case that must fail (a drawn machine path, light grey on
white, a cut label, a golden without the comparator, a known-red skip) and
the emoji face drawing emoji rather than boxes, the network wait against loads that finish in real time (a settle timing out where `pumpUntil` ends with the load, a deadline that names the screen), and the file editors over a test host and an in-memory file system —
the text editor's format line and splice, the `.env` table with no value on
screen until asked, the copy through the host and the masked raw view, the
YAML tree, selection, parse error and schema findings, and the Markdown
reader, outline, find, links through the host, images read through the file
system, and rich editing offered only where its check passes; and the
todo-file editor over a host with no board and no transfer — the rows and
the validity, neither absent view offered, a checkbox as one undoable edit of
the session, *All files* opening a row through the host, archive moving a
todo to the `-archived` sibling, and a schema's problems at their todos.

`web.dart`'s browser halves are executed on Chrome: `test/browser/` holds
`@TestOn('browser')` files, and `test/browser_suite_test.dart` runs them with
`flutter test --platform chrome` from the ordinary `flutter test`
(`tom_test_support`'s `TomBrowserSuite`; `TOM_SKIP_BROWSER_TESTS=1` turns it
off on a machine without Chrome). `print_test.dart` checks that
`tomPrintHtmlInBrowser` appends one hidden frame whose `srcdoc` is the given
HTML, asks that frame's window to print once, with `print()` replaced by a
recorder so no dialog opens, and removes the frame afterwards.
`clipboard_test.dart` checks that `tomPlaceOnBrowserClipboard` hands
`navigator.clipboard.write` one `ClipboardItem` carrying exactly `text/html`
and `text/plain` with the given contents, with `write` replaced by a recorder
so no permission prompt opens and nobody's clipboard is touched, and that a
rejected write answers `failed`.
