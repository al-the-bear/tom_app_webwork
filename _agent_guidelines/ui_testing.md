# UI testing: goldens and UI flows

Two kinds of test look at what a user sees rather than at a model:

- **Goldens** compare a picture of a surface with a baseline PNG.
- **UI flows** drive the real app through a user path and write a screenshot at
  every step.

Both live in `tom_webwork_app/test/`, because that is the one package that can
name the real composition root and every content view. They carry the test tags
`golden` and `ui-flow`. The manual CI runs them in its own stage:
`buildkit -p WWBUILD :tool ci -- :ui`, which runs on macOS only and leaves them out of
`:test`. See [the build README](../tom_webwork_build/README.md).

## Rules for both

1. **The assertion is the verdict and the picture is the evidence.** Every
   golden case checks a piece of its content before it compares pixels, and
   every flow step asserts on the widget tree before it takes its screenshot.
   A golden alone only says "the same as last time", so an empty body that was
   baselined would pass forever.
2. **Look at every picture you produce.** After regenerating goldens or running
   a flow, open each changed PNG and say what it shows against what the
   fixture holds. Record the result in the todo you are working on.
3. **Baselines are macOS rasterisation.** Font rendering differs per platform,
   so the goldens skip themselves elsewhere, and `:ui` is a named skip
   elsewhere too.
4. **Artifacts go to `testlog/`, which is gitignored.** Failure diffs go to
   `tom_webwork_app/testlog/goldens/` and screenshots to
   `tom_webwork_app/testlog/ui_flows/<flow>/`. Nothing a test writes is
   committed except the baselines in `test/goldens/macos/`.

## Goldens

There are two suites, both in `test/goldens/`:

| Suite | What it shoots |
| --- | --- |
| `wonetesta1_section_goldens_test.dart` | every section type in a tab (light and dark), embedded in a text host, and on a phone, over a composed shell |
| `wonetesta7_shell_goldens_test.dart` | the shell surfaces through the real `WebworkApp`: activity areas, settings, status-line states, icon bar, dialogs, merge view, script result panel, phone surfaces, dark theme, text scale 2.0 |

[`tom_webwork_app/test/goldens/README.md`](../tom_webwork_app/test/goldens/README.md)
lists the shots one by one.

**The harness.** The checks, fonts, comparator and known-red skipping are
`tom_ui_testing`'s golden harness (`package:tom_ui_testing/tom_ui_testing.dart`);
`test/goldens/support/golden_harness.dart` adds Webwork's shell state, clock
and known-red list.

**Fonts.** The test engine draws an unloaded font as boxes.
`loadTomGoldenFonts` loads Roboto and the Material icon font from the running
Flutter SDK and registers Roboto under every family name the bodies ask for,
including the Cupertino names Material uses under iOS. It also registers the
macOS symbol face and the harness's Noto Emoji under the names the themes fall
back to, so `⧉`, `⚠`, a list bullet and an emoji are drawn from a face.

**Platform.** The binding's default target platform is Android, which draws
touch selection handles and Android density. Shell cases therefore pass
`TargetPlatformVariant.only(...)`: macOS for the desktop and iOS for the phone.

**Determinism.** A picture must not depend on today:

- The shell state runs on a stopped clock (`goldenClock`), so the calendar opens on a fixed day.
- A section that shows a date is built with fixed `created`/`modified` values.
- The real root's data directory is a fixed path under `testlog/`, cleared on
  every boot.

After a new case, compare twice without `--update-goldens`. Both runs must be
green.

**A defect is never a baseline.** A case whose picture shows a defect goes into
`knownRedCases` with the todo that fixes it, and is skipped with that sentence.
The fixing todo removes the entry, regenerates the shot and reviews it.

**Adding a case.**

1. Write it with `goldenTestWidgets` (section suite) or `_case` (shell suite).
2. Assert its content first.
3. Call `expectShot` / `_shot` with a new name.

**Regenerating.**

```bash
cd tom_webwork_app
flutter test --tags golden --update-goldens test/goldens   # rewrite
flutter test --tags golden test/goldens                    # compare
```

Under `--update-goldens` a case writes its picture before it checks its marker,
so a failing case still leaves evidence. That picture is never committed.

## UI flows

`test/ui_flows/wonetesta6_ui_flows_test.dart` holds seven flows over documents,
`test/ui_flows/wonetesta14_workspace_flows_test.dart` four over the
Workspace browser and its file editors, and
`test/ui_flows/wonetesta22_trail_quest_flows_test.dart` three over the AI
trail, the quest view and todo transfer. A browser flow writes its fixture
folder into the flow's own data directory and registers it through the
browser, since a headless run cannot drive the native folder picker; work that
reads files one after another (the add dialog's id scan, a relocation, the
aggregate) is waited for with `waitFor`, not a fixed number of frames.
`test/ui_flows/support/ui_flow.dart` is the harness. The flows are widget tests
that pump the real `WebworkApp`, not `integration_test`s: a desktop
integration test draws only while its window is in front. A run started from a
terminal stalled with no frames and no error the moment another window had
focus.

**The harness.**

| Name | What it does |
| --- | --- |
| `UiFlow(name)` | one flow: a temporary data directory, a `docs` folder, a fake AI transport whose `answers` you queue |
| `flow.boot(tester, size:, transport:, trailDirectory:)` | boots the real root and returns its `WebworkAppState`; boot again after `flow.quit` for a relaunch. `transport` replaces the scripted one, `trailDirectory` is where the root writes its AI trail files |
| `flow.shot(tester, step)` | settles, then writes `<nn>_<step>.png` into `testlog/ui_flows/<name>/` |
| `flow.real(tester, () async => …)` | runs real IO or isolate work (`runAsync`) and rethrows its error, so an expected refusal can be caught |
| `settle`, `waitFor`, `tapOn` | settle with a bound; wait for a condition while real time passes; scroll into view and tap |
| `newSection`, `treeAction` | start a shell command through the action table, then drive its dialog by taps |

**Adding a step.** A step is an action, an assertion and a shot, in that
order:

```dart
await tapOn(tester, find.byTooltip('Add todo'));
await tester.enterText(find.byType(TextField).last, 'Book the venue');
await tester.testTextInput.receiveAction(TextInputAction.done);
await settle(tester);
expect(items().map((t) => t.title), contains('Book the venue'));
await flow.shot(tester, 'todo_added');
```

**Watching an AI run.** A flow that looks at the trail between two events
gives the root a transport that releases events when the test says so
(`_ReplayTransport` in the wonetesta22 flows). Replay a recorded run rather
than invent one: `tom_core_agentic/tool/write_trail_replay.dart` turns an Agent
SDK recording into the trail events the transports make of it. Whatever the
recording cannot supply on demand — a failing tool, a retry — is composed
beside it and named as composed. The trail list builds only the rows on
screen, so count entries through `app.aiTrail.entries`, and scroll back to the
bottom after scrolling up, since the view stops following while it is scrolled
up.

**When a synthetic gesture does not arrive.** Some gestures never reach their
target in a test: a second context-menu long-press, an Alt shortcut. Start the
command through `webworkAction(id).run(...)` and drive the dialog it opens. The
command still goes through the real flow. Text goes into the D6 editor
through its `EditorState` transaction, which is the path a keystroke takes.

**A defect a flow finds** is fixed in the same todo or filed as a new todo.
Leave the flow asserting what the app does today, with a comment that names
that todo, so the change shows when the todo lands. Never loosen an assertion
to make a flow pass.

## Adding a new UI suite elsewhere

Tag the test file `@Tags(['golden'])` or `@Tags(['ui-flow'])`, and declare the
tag in that package's `dart_test.yaml`. `:ui` finds suites by the tags their
test files carry, so a package joins the stage just by being tagged. A tag
declared in `dart_test.yaml` but used by no test does not count, so an empty
selection cannot pass as green.
