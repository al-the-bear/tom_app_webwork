# Golden shots of the section bodies

`wonetesta1_section_goldens_test.dart` draws every section type through the
real content-view registration in the real shell and compares the picture with
a baseline in `macos/`. Four contexts per type where they apply:

| Shot | What it is |
| --- | --- |
| `<type>_tab.png` | the section open in a tab (depth 0), light theme, 1280×800 |
| `<type>_tab_dark.png` | the same in the dark theme |
| `<type>_embedded.png` | the section embedded in a text host's section frame (depth 1) |
| `text_phone.png` | the text section in the phone shell, 390×844 |
| `text_ai_written_tab.png` | a text section the AI generate action writes into while its tab is open |

The fixture (`support/golden_fixture.dart`) holds one non-empty section of
every type, so a body that shows nothing is visibly wrong.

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
- **Baselines are macOS only.** Font rasterisation differs per platform. The
  calendar shots also show device-local times and are only compared where the
  fixture day (2026-03-18) is at UTC+01:00, as in Europe/Berlin.
- **Failures go to `testlog/goldens/`** (gitignored), never beside the test.

## Fonts

The test engine draws glyphs from fonts the test loads, and as boxes
otherwise. `loadGoldenFonts` loads Roboto and the Material icon font from the
Flutter SDK running the test, and registers Roboto under the system and
monospace family names the bodies use. Two consequences to know when reading
a shot:

- Code and formulas are drawn in Roboto, not a monospaced face.
- A symbol Roboto lacks is drawn as a box — the Explorer's `⧉` badge for an
  embedded child, for one. That is the harness, not the app: on a Mac the
  system fonts supply it.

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
