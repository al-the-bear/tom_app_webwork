# tom_webwork_app

The **standalone Webwork application** — the `tom_webwork_ui` shell (D4) hosted
over the local-filesystem storage backend (D3 §2). This package is a
composition root and almost nothing else: a handful of files that pick the
concrete implementations the shell's seams ask for. What it shares with the
other desktop host — the settings container, the secret store and the
clipboard bound to its runners' channel — comes from
[`tom_webwork_desktop`](../../tom_ai/modules_forge/tom_webwork_desktop/); the print path and the
clipboard's Dart half are [`tom_host_ui`](../../tom_ai/modules/tom_host_ui/)'s.
This root binds them.

- **`main.dart`** — assembles `WebworkAppState` from a
  `WebworkWorkspaceController`, a `WebworkLifecycleController`, a
  `WebworkKeyController`, a `WebworkSyncController` driven by a
  `TomSyncScheduler`, and a `TomAnnotationController` (D11). It
  registers **both** wave-1 storage
  backends — the local filesystem and GitHub (D3 §2.3), built by
  `tom_webwork_desktop`'s `webworkDesktopStorageTiers`, the builder the Forge
  module calls too — because which backends exist is a composition-root
  decision, not a shell one, and one builder with two callers is what keeps
  the two desktop hosts on one tier set. GitHub is registered
  even when no token is configured yet: the backend authenticates lazily and
  raises `TomTokenRequiredException`, which is the accurate answer, whereas
  leaving it out would make a `github:` locator look like an unrecognised
  address. **Every tier is reachable from the same two commands**:
  `WebworkFileActions` opens and creates through the shell's location
  picker and its tier steps (`tom_storage_ui`'s `TomLocationSteps`), which list registered
  places of every tier as one list and then offer "A folder on this
  computer…" (the platform's file dialogs, behind `WebworkNativeFilePickers`
  so a test can stand in for them), "A GitHub repository…" (the shell's
  locator dialog), "A git repository on a server…" and "A git repository on
  this computer…" (the shell's git dialog, the latter after the directory
  dialog; D3 §2.5). The picker is shown even with nothing registered, because
  here it also asks which tier. Git commits are by the D3 §1.2 identity. A missing or
  refused token is asked for by the shell's storage step; `WebworkAppTokenSource`
  keeps the answer for the session ahead of the container — a token just
  typed is the one meant, and it must work when the container is locked — and
  records it in the D3 §1.2 `tokens` group.
- **Settings, two tabs (D4 §5).** The root binds the "This device" tab to
  `device.webwork.yaml`: `main` reads the file once and hands the one object to
  the formula backend choice and to `WebworkAppSettings.local`, so every writer
  — layout, cache, log, formula backend, device theme — goes through its one
  writer queue. The device theme (`appearanceThemeMode`) overrides the roaming
  theme on the `MaterialApp`; the layout reset clears the four layout keys;
  `WebworkAppTokenSource` is the token keeper the Tokens section lists, replaces
  and revokes through; `WebworkFileActions.forgetLocation` is the forget
  behind the picker and both Locations sections.
- **The D32 script host** — `WebworkD4rtScriptHost`, built by name here for
  the reason the AI provider is: `tom_webwork_ui` consumes `WebworkScriptHost`
  from core and may name neither this implementation nor the interpreter behind
  it (S26, arc section 5 rule 4). This root **owns its teardown**: the host holds a
  resident worker isolate, so a root that built one and never released it would
  leak it for the life of the process, silently — an isolate leak is invisible
  to a test framework, which is why the host carries `isDisposed` and why the
  host is an injectable parameter of `WebworkApp` alongside the AI transports
  and the secret store. A build that passed no host would show every D33 §5.1
  affordance as **absent** rather than disabled (D32 §1.2, seam S25).
- **The D3 §7.1 diagnostics log** — a `TomFileDiagnostics` under
  `<dataDirectory>/logs/webwork.log`, bound at **one field** and handed to every
  producer. That single binding is the whole reason each of them takes the port
  rather than reaching for a logger. D3 §7.1 puts the *location* in device
  settings, which are read after the first frame, so the root starts at its own
  default and then reconciles in both directions: a device file that states a
  path wins (that is the only way a user has to move the log), and one that
  states none is told where the log is (so the file names the location rather
  than it being folklore about where this build happens to put things). The
  shell gets `WebworkDesktopDiagnosticsLog`, which reads the path and any
  failure off the sink live and reveals the file in the platform's file
  manager. The **level** is read from the same device file at the same moment,
  in one direction only: a device that states none gets `info` and nothing is
  written for it. Setting it from the Diagnostics section applies it to the
  sink and records it beside the path (`info` is recorded as nothing), so it
  survives a restart.
- **`webworkAnnotationStores`** — the D11 store factory, and the one function
  that has to know all three backends, which this root binds from
  `tom_webwork_desktop` with the converter and the sync-unit factory beside it:
  the Forge module binds the same three, so the builder lives in the package
  both desktop hosts share rather than once in each root. It is out of the
  shell for the reason seam S26 exists: the backends take three unrelated
  transports (a `TomBundleMedium`; a `TomStorage` plus a
  `TomKdbxKeyProvider`; a `GitHubApiClient`), and two of them sit behind
  non-default `tom_webwork_core` entry points — a shell that built them would
  drag the KDBX layer and an HTTP stack into every build, including the browser
  one, which registers neither. It never *chooses* a backend
  (`tomResolveAnnotationBackend` already did, inside the controller, from the
  settings), and it reads no settings of its own: the D11 §4.2 form the settings
  ask for is handed to it with the backend. It builds what was chosen and
  **refuses** when it cannot, raising
  `TomAnnotationBackendUnavailable` rather than falling back to a sidecar —
  which would write a user's review comments to a file beside the document while
  they believed they were filing issues. The same holds for the form: the
  plaintext sidecar reads through a synchronous `TomBundleMedium`, which
  cannot reach a remote folder, so a `github:` folder defaults to the encrypted
  form and a plaintext form — configured, or a `collaboration.webwork.yaml`
  already in the repository — is refused (D11 §2.1, §4.2). What this root still
  decides is what the factory is built *over*: the key registry, the token
  source, the journal medium under its data directory, the local copies of
  unsaved documents in `<dataDirectory>/local-copies/` (D4 §4.3) and the
  storage-backend set the documents resolve through. This root names `tom_github_api` for the
  direct GitHub storage tier (D3 §2.3); the issue store's own client is built
  in the desktop package.
- **`webworkDesktopFileActions`** — `tom_webwork_desktop`'s
  `WebworkFileActions` (the shell's `WebworkShellActions`, shared with the
  mobile root) over the platform's file dialogs (`WebworkNativeFilePickers`),
  its dialog titles in this application's texts (D3 §2). A locator is a path whose extension picks the
  format: `…/doc.webwork/` (bundle directory), `…/doc.webwork.zip`,
  `…/doc.webwork.kdbx`. It performs no IO itself — it picks locators, runs the
  dialogs, and hands the work to the lifecycle controller, so a save is one
  compare-and-swap commit here exactly as on any other backend — which is why
  registering the direct GitHub backend (D3 §2.3) changed `main.dart`'s backend
  list and not a line of this class. Save as (D4 §4.4) is the shell's
  `runWebworkSaveAs` with the same location picker a new document uses, in
  any tier, and registers the converted copy's folder; all three formats
  are offered, since this root registers the KDBX codec. Its two D9 §6.2 contributions are a file
  picker and a save panel: the `.ics` review, the export's scope choice and the
  encode are all the shell's.
- **`registerWebworkContentViews`** — wires the production content editors into
  the shell's `WebworkContentViewRegistry`. It comes from
  **`tom_webwork_views`**, the one registration this root and the browser root
  both call, not from `tom_webwork_ui` — which is why the shell names no
  content-type package and imports no `appflowy_editor` / `pluto_grid` /
  `table_calendar`: its formatting group is the rich-text editor module's tool
  bar, imported through `tom_rich_text_editor`'s `toolbar.dart`, which reaches
  no editor. Registered: `text` → `WebworkDocumentEditor` at depth 0 and
  `WebworkTextSectionBody` inside a host (the D6 editor cannot rebase heading
  levels, and a §3.7 embed needs it to), `todo` →
  `WebworkTodoSectionView`, `spreadsheet` → `WebworkSheetSectionView`, `calendar` →
  `WebworkCalendarSectionView`, `kanban` → `WebworkBoardView`, `script` →
  `WebworkScriptSectionBody` (the D33 §3.7 degraded editor, which comes from
  `tom_webwork_ui` rather than a content package because C9 has no Flutter
  package and cannot have one); `container` and `password` keep the read-only
  fallback until their editors land.
- **The desktop host capabilities** — `WebworkAppSettings` (the D3 §1.1/§1.2
  settings container and its §1.4 bootstrap, in the platform app-support
  directory), `WebworkAppTokenSource`, `webworkPlatformSecretStore` and the
  clipboard binding (`webworkRichClipboard`, `webworkDesktopClipboardPort`)
  are `tom_webwork_desktop`'s, shared with the Forge adapter, and documented
  there; the implementations behind them and the print path are
  `tom_host_ui`'s and `tom_credentials_ui`'s. This root decides only **where**:
  it resolves the data directory before the first frame, opens the container
  over it after the first frame, and hands each D3 §1.2 group to the object
  that runs on it. Its runners are the native half of the clipboard
  (`linux/runner/webwork_clipboard_gtk.cc`,
  `windows/runner/webwork_clipboard_win32.cpp`, and on macOS
  `macos/Runner/MainFlutterWindow.swift` for the D3 §6 protected copy —
  `placeConcealed` / `clearIfUnchanged`, the value marked
  `org.nspasteboard.ConcealedType`), answering on
  `tom_webwork_app/clipboard`. The root binds `webworkDesktopClipboardPort`, so
  a copied password, token or key is cleared after the `preferences` group's
  `clipboardClearSeconds`.

**The macOS build is ad-hoc signed** (`CODE_SIGN_IDENTITY = "-"`) **and not
sandboxed** (see "Packaging a release"). Its entitlements carry no
`keychain-access-groups` — Xcode refuses that entitlement without a
development certificate — and the D3 §1.4 secret store uses the login
keychain instead of the data-protection keychain (see `tom_webwork_desktop`).
The hardened runtime is off for the same reason the access group is: a
hardened ad-hoc app enforces library validation, which refuses the ad-hoc
signed Flutter frameworks beside it ("mapped file has no Team ID and is not a
platform binary"); both come with a team signing identity, which is a release
decision outside wave 1 (D3 §5). `test/woneqr36_macos_entitlements_test.dart`
keeps the entitlement files to that shape, and reads the
packaged app's own signature (`codesign -d --entitlements`, `codesign -dv`).
A release build launched twice mints the settings key into the login keychain
on the first launch and reads it back on the second, with no keychain error in
`<data>/logs/webwork.log`. A stale `ai/node_modules` left inside a previous
build's `.app` fails the build's final `codesign` ("code object is not signed
at all"); deleting the `.app` before building clears it.

## Start-up ordering

Start-up is deliberately two-stage. Everything the first frame needs is built
synchronously in `initState`; everything that needs IO is hydrated afterwards
and *applied* to the already-running objects. A `FutureBuilder` gate over the
whole shell would trade a brief period of default settings for a splash screen
on every launch, including the many launches with nothing to read.

The `sync` group read from the container reaches the sync controller — and
the scheduler under it — by the adopting path, so reading it does not write it
back; with `sync.enabled: false` the loop still tracks every open document but
arms no timer, and a local-filesystem document opens and saves byte for byte as
it would with no loop at all (arc invariant 8). Both are asserted through this
root (`woneqr54_sync_boot_test.dart`).

Within the hydration, the order is dictated by the D3 key hierarchy rather than
by preference: **container → key store → key hydrate → groups**. The container's
own key is not a P8 key — D3 §1.4 mints it into the platform secret store precisely
so the `keys` group can live *inside* the container — so hydrating the key
controller first would find nothing and then unlock nothing. The key store is
**adopted**, not assigned (`WebworkKeyController.adoptStore`): a key the prompt
was told to remember while the container was still opening is carried into
the `keys` group, so "remember" ticked in the first seconds after launch is
not lost at the next one. Three edges of this
root reach outside the process and are therefore constructor parameters rather
than literals (`aiTransports`, `secrets`, `dataDirectory`): probing a
transport is a port scan, the real secret store is the platform keychain, and
the app-support directory comes from a platform channel — a test that let any of
them through would be asserting a property of the machine rather than of the
composition.

`aiTransports` is a **function of the `ai` settings group**
(`WebworkAiTransportsFor`), not a list, because one transport is configured by
a setting: the hosted transport is pinned to the workspace `ai.hostedWorkspace`
names (D13 §2.3, §9), and it takes that workspace at construction. The root
builds the selector unpinned for the first frame, and rebuilds it — disposing
the old one first, then probing the new one, in the order asked — whenever the
pin it holds differs from the controller's: when the container is read with a
stored pin, and when the user picks another workspace or unpins. A settings
change that is not the pin leaves the selector alone. The shell's controller
subscribes once to the root's notice stream, into which whichever selector is
current is forwarded. Tests pass `(_) => const []` to boot with AI absent.

The D35 §6 audit trail follows the same rule. `main()` opens it under
`<data>/audit/` (`openWebworkAuditLog`, `tom_webwork_desktop`'s, which Webforge calls too) before the first frame and passes it in as
the **required** `auditLog`, because the only default the widget could write is
the in-memory log, which is not a record. It has a folder of its own because
opening the stream lists its medium, and the data directory also holds the cache.

`dataDirectory` is **required, and resolved by `main()` before the first frame**
rather than defaulted inside the widget. It covers everything device-local: the
D3 §1.1 settings pair *and* the D3 §4 commit journal. The journal is the reason
it cannot join the post-frame hydration — it has to exist before the first sync
tick can fail a push, and a journal that arrived a few frames late would be a
journal that missed the one save it was there for.

## The script editor's summary scope (D33 §3.2)

`main()` opens D33 §3's script editor before the first frame
(`openWebworkDartScriptEditor` from `tom_webwork_views`, over this root's
generated `SummaryScopes.initialize`) and passes the result in as
`scriptEditor`. When the scope fails to load or fails the start-up probe,
there is no editor: script sections keep the D33 §3.7 plain editor, and the reason
is logged as `script.editor.unavailable`.

The scope is `buildkit.yaml`'s `dart-editor-bundler:` block, built from the
analysis stub in `tom_webwork_scripts/script_api`. The bundles under
`assets/summaries/` and `lib/generated/summary_scopes.g.dart` are committed
build artefacts. Regenerate them after a bridge change, and delete
`sdk_summary.sum` first after a Flutter upgrade, because the bundler reuses
one it finds. `test/woneprpd143_script_editor_scope_test.dart` rebuilds them
and fails while they lag. `analyzer` is pinned to an exact version, because the
editor reaches its internal APIs (D33 §3.6).

Two more tests hold D33 §3 here. `test/woneqr49_shared_summary_store_test.dart`
opens two script sections side by side and checks that both analyse over the
one parsed model start-up registered (D33 §3.3).
`test/woneqr49_editor_licence_path_test.dart` reads the `LICENSE` of every
package on the editor's transitive path — resolved from this app's package
configuration, from `tom_dart_analysis`, so `tom_dart_editor`, `tom_editors_shared`, `tom_forge_core`,
the webview fork and everything pub.dev supplies below them — and fails on a
missing or non-permissive one (D33 §3.6). A package of the Flutter SDK is judged
by the SDK's licence. The audit is `tom_test_support`'s
(`licence_audit.dart`); Webforge runs it over the packages it resolves. Run
`flutter pub get` first: the configuration is what it reads.

## The on-disk cache (D3 §3)

What has been read from GitHub is kept in `<dataDirectory>/cache/` — `blobs/`
and `meta/`, and nothing else — so the next launch does not fetch it again and
a launch with no network still opens it. `WebworkDeviceCache` owns it — from
`tom_webwork_desktop`, where `webworkDesktopStorageTiers` builds it with the
GitHub tier for both desktop hosts, so the Forge module keeps the same cache
under its own data directory. The commit journal is beside that directory and
not inside it, so emptying the cache, from the Settings panel or by deleting
the directory, removes nothing that cannot be fetched again.

The cache is built with the backends, before device settings have been read,
and does nothing until this root's `adopt(device)` has told it what the device
chose:

| Device setting | Default | Meaning |
| --- | --- | --- |
| `cacheQuotaBytes` | 1 GiB | how much `blobs/` may hold |
| `cacheEncryption` | off | seal cached files with AES-256-GCM |

Encryption is off by default because a desktop has disk encryption to rely on
(FileVault, BitLocker, LUKS). Switched on, the key is minted into the platform
keychain under `webwork.cache.key`; when the keychain will not hold one, the
build keeps **no** cache rather than a plaintext one and logs
`cache.key.unavailable`. Encrypted documents are cached as the encrypted
containers they are in either case.

## Running it

```bash
cd tom_webwork_app
flutter run -d macos     # or: -d linux, -d windows
```

A launch can name documents and carry a session credential
(`lib/src/launch_arguments.dart`):

- **`--open <locator>`**, repeatable, opens each document once the start has
  restored the remembered workspace — through the lifecycle on the terms a
  restore uses: with the keys and tokens this device holds, never through a
  dialog. One that would need a key or a token typed is reported
  (`launch.open.failed` in the D3 §7 log, and a notice) and skipped; one the
  restore already reopened is left as it is. A document opened this way lands
  in the remembered layout (`launch.open`), so the next start restores it
  without the argument. On macOS a packaged app takes it through
  `open <app> --args --open /path/to/doc.webwork`; `flutter run` takes it
  after `--dart-entrypoint-args`.
- **`WEBWORK_GITHUB_TOKEN`** holds a GitHub token for **this session only**:
  consulted ahead of the settings container, listed under Settings › Tokens,
  never written to the container, and scrubbed from the standalone AI server's
  environment (`webworkAiScrubbedVariables` in `tom_webwork_ai`) — the
  same terms as the `ANTHROPIC_API_KEY` that transport inherits. On macOS:
  `open <app> --env WEBWORK_GITHUB_TOKEN=… --args --open
  github:owner/repo@branch/doc.webwork`. The log records `token.session`
  with the host, never the value.
- **`--trail-dir <path>`** names the directory the AI sessions' trail files
  (`live-trail.<session>.md`, D13 §12.6) are written to, unless this device's
  setting names one. Without either, the files go to the directory the app was
  opened from when it is not `/` and is writable, else to `<app data>/trails/`.
  The root builds the trail writer over the session manager's trails and binds
  the panel's header and the Settings row to it.

**This app is the desktop composition root**, and only that. `macos/`, `linux/`
and `windows/` are configured and build; there is deliberately **no `web/`
scaffold**.

## Packaging a release

```bash
cd tom_webwork_app
dart run tool/package_app.dart          # this host's platform
dart run tool/package_app.dart --verify # check a build, change nothing
```

The procedure is `tom_webwork_ai`'s `packaging.dart`, which Webforge's
`tool/package_app.dart` runs too, so the two desktop applications are released
and gated by one step. It runs the Flutter build and then stages the D13 §2.3 AI server's
**source** — `agent_sdk_server.js`, `package.json` and `package-lock.json`,
from `tom_core_agentic/node` — into `<app-executable-dir>/ai/`. Pass `--no-flutter-build` to refresh only that
folder. A previous run's staged folder is removed **before** the build: on
macOS it sits in `Contents/MacOS`, which codesign treats as code, and a
`flutter build` over a bundle that still carries it fails at CodeSign.

**The macOS app is not sandboxed** (`macos/Runner/*.entitlements`). The standalone AI transport runs a Node.js the user supplies —
under `~/.nvm`, in `/usr/local`, wherever `ai.nodePath` points — installs the
Agent SDK with npm into the app's data folder and reaches `api.anthropic.com`.
Under App Sandbox `HOME` is redirected into the app's container (so `~/.nvm`
is never found), a Node outside the container cannot be run (measured:
`/usr/local/bin/node` reported *could not be run* from the sandboxed app and
*v16.17.0, below 20* from a shell), and without a network entitlement neither
npm nor Anthropic is reachable. The app is not distributed through the App
Store, so the sandbox bought nothing the app needs. The data folder is
therefore `~/Library/Application Support/com.althebear.tomWebworkApp/`, not
the container path.

**The build ships no `node_modules` and nothing of the Agent SDK.** Anthropic's
Claude Agent SDK is proprietary; the user installs it under Anthropic's terms
by pressing Install in the D13 §8 notice, which runs `npm ci` from the shipped
lockfile into the app's data folder (`<app-data>/ai/`). See `tom_core_agentic`'s `agent_sdk.dart`
README, "Installing the server" — the page the notice links to.

**Nothing forces a release to use this step**, so the step checks its own
output and `--verify` runs the same check against an existing build without
touching it, exiting non-zero when the build is not shippable — in both
directions: the source is missing (a plain `flutter build`, whose Install
button would have nothing to install from), or the build carries
`node_modules` or any part of the Agent SDK. That exit code is what a release
pipeline gates on.

**Node is not shipped either.** It is a prerequisite the user supplies (D13
§2.3); without it the AI gate stays shut with a sentence saying to install
Node.js 20 or newer, and Install is not offered. **It is found, not assumed
on `PATH`**: an app started from Finder gets
`/usr/bin:/bin:/usr/sbin:/sbin`, so this root hands the standalone transport
`webworkDesktopNodeResolver` — the `tom_webwork_core` search over `PATH`,
`~/.nvm/versions/node` (newest first), `/opt/homebrew/bin` and
`/usr/local/bin`, honouring **Settings › AI › Node.js for the AI server**
(`ai.nodePath`) when set — and logs what it found as `ai.node.resolved` in the
D3 §7 log (`<app-data>/logs/webwork.log`). That log line is how to check which
Node a packaged app chose: launch it from Finder (or `open <app>` from a
shell, which gives it the same minimal `PATH`) and read the event's
`executable`, `path` and `looked` fields. The settings section's **Discover**
button shows the same search's result in the app.

The staged source is platform-neutral — the platform's Claude Code CLI is
chosen by the user's own install — so the only cross-build limit is
`flutter build`'s own.

That is a design statement, not a gap. D3 §5 gives web the *remote tiers
only* — GitHub and git on a server, no local-filesystem backend — whereas everything distinctive about this app is the
local filesystem: `WebworkFileActions` picks filesystem locators, and
`WebworkAppSettings.local` sits in the platform app-support directory. A web
build is therefore a **different composition root** over the same
`tom_webwork_ui` shell, not a build flag on this one, and it is tracked
separately.

`tom_webwork_core` itself *is* web-safe: its default entry point compiles under
dart2js on every test run, and the `dart:io` half lives behind
`package:tom_webwork_core/tom_webwork_io.dart`, which this app imports and a web
root would not. Mobile targets are not scaffolded; the phone layout itself is
exercised by `tom_webwork_ui`'s widget tests.

## Golden shots of the section types and the shell

`test/goldens/` draws every section type through the real registration in the
real shell — in a tab, light and dark; embedded in a text host; the text
section on a phone; and a text section the AI generate action writes into —
and compares the picture with a baseline in `test/goldens/macos/`. Each case
first checks that its content is in the editor area, so an empty body fails
with a sentence and not only with a diff image, and a shot that shows a
defect is skipped with the todo that fixes it rather than baselined. Both
roots draw with `webworkLightTheme` / `webworkDarkTheme` from
`tom_webwork_ui`, and so do the goldens. Beside them, the shell's own
surfaces — the activity areas, both settings tabs, the status line's states,
the icon bar, the dialogs, the merge view, the script result panel, the phone,
dark and text scale 2.0 — are shot through the real `WebworkApp`. How to run,
regenerate and review them is in `test/goldens/README.md`.

## UI flows with a screenshot per step

`test/ui_flows/` drives the real `WebworkApp` through fourteen user flows. Seven
are about documents — a bundle document with every authorable type edited,
saved and reopened after a relaunch; an encrypted document with a key and a
password section; the rendered, source and split view of every type; the AI
action writing into a text section and a todo; inserting a reference and
extracting a selection; undo and redo; panes and the phone layout. Four are
about the Workspace browser, over a quest-shaped fixture folder written into
the flow's own data directory — a root and its three presets; a todo file
worked from the tree (a second file as a fresh tab, add, tick, answer a
decision, delete, archive, the aggregate); Markdown, `.env` and YAML edited and
saved, with `.env` values hidden throughout; and files changed outside the app
while open, a save, a relaunch and the reopened tabs. Three are about the AI
trail, the quest view and todo transfer, over a stand-in transport that replays
a recorded Agent SDK run (`test/fixtures/trail_runs/`, written from the
recording by `tom_core_agentic/tool/write_trail_replay.dart`) one event at a
time — a summarize run filling the trail, an agent run and a second summarize
run at once in two session tabs, one cancelled by closing its dialog, the panel
resized, closed and reopened; the quest view opened from the Workspace tree
over a quest folder the app writes its own trail files into, its sub-tabs and
sessions switched; and todos copied, dragged and cut between a todo section and
a todo file side by side, the file saved valid. Every step asserts, and every step
writes a picture to `testlog/ui_flows/<flow>/<nn>_<step>.png` (gitignored),
which is what a reviewer looks at.

```text
testkit :test --profile ui-flows                                       # all fourteen
testkit :test --profile ui-flows --test-args="--plain-name WONETESTA6-2"  # one flow, by its id
```

They are widget tests, tagged `ui-flow`, and run headless as part of the
package's ordinary `flutter test`. Real file IO, the KDBX codec and the script
isolate run inside `tester.runAsync`. They are not `integration_test`s on
purpose: a desktop integration test draws only while its window is in front,
and a run started from a terminal stalls with no frames and no error the
moment another window has focus.

The manual CI runs both, and only on macOS: `buildkit -p WWBUILD :tool ci -- :ui`
selects every test tagged `golden` or `ui-flow` and names the folders that
hold the failure diffs and the screenshots; `:test` leaves those tests out.
How to add a golden case or a flow step is in the repository's development
guidelines, `_agent_guidelines/ui_testing.md`.

## What only this package can test

Registering the content views is what makes this root the only place a
shell-plus-real-editor chain can be driven: `tom_webwork_ui` may not name a
content-type package (S26), so its own widget tests open panes that render a
fallback. Two joins live only here.

The **board** one is the sharper of them. The D8 §9 Boards panel lists boards
across the open set and selecting one opens a section in a document that is
routinely not the active tab — so the content-view registry has to hand the
board *that* document, and the undo group the board opens on it has to reach
this shell's per-document `WebworkUndoStack`. A condition-directed drop writes
two bodies, the item's section and the board's, and arrives as one entry; the
test presses the icon bar's undo rather than calling the stack, because the
claim is that a user can get to it.

The **annotation panel over the Issues store** is driven here with no
network (`test/woneprpd74_annotation_panel_issues_test.dart`), over
`FakeGitHubServer` from `package:tom_github_api/testing.dart`. The shell may not
name the GitHub entry point, so this root is where the panel and that store
meet in a test that runs by default; `woneprpc66` is the same walk against a
real repository, behind a credential.

The **collaboration** one is its neighbour: a folder's store is created by the
factory this root supplies, so only here can a sidecar appointment be seen
reaching a calendar section the shell opened.

The **script** one is split across two harnesses, because `testWidgets` runs a
test in a fake-async zone where a future cannot complete while a worker isolate
is working. `test/woneprpc108_script_end_to_end_test.dart` proves the press
reaches the controller (against a host that never answers) and, separately,
that a real run started from the controller leaves one undo entry.
`integration_test/woneprpd146_press_run_test.dart` joins the two on the
integration binding, where the clock is real: it presses Run in the section
frame, waits for the real D4rt host's verdict and undoes the run in one step.
It needs a device and is run by hand, not by `testkit :test`:

```bash
flutter test integration_test -d macos
```

## Printing and the clipboard (D5 §7/§8)

Both are host capabilities the shell borrows, and both are implemented in
`tom_host_ui` (`package:tom_host_ui/desktop.dart`), which documents the
mechanisms: the print path writes the D5 §8 HTML to a scratch file and hands it to
the OS opener, and the clipboard places both D5 §7 flavors in one act.
`tom_webwork_desktop` binds the clipboard to this application's channel. What is this package's own is the native
half of the clipboard on Linux and Windows — the runners answer the
`tom_webwork_app/clipboard` channel — and the test profiles `clipboard-linux`
and `clipboard-windows` (`testkit :test --profile clipboard-linux`; the
container and its check in `tool/clipboard_check/`), which exercise those
runners inside containers so they never touch the clipboard of the machine
they run on:

- *Linux* — against a real X server. Both flavors are read back by another
  program byte-identical, under `text/html` and `UTF8_STRING`; the runner lets
  go without a warning when another program copies; and the runner's own
  sources compile and link against Flutter's embedder.
- *Windows* — cross-compiled and run under **Wine**. Both formats are read back
  through the Win32 API byte-identical, and Wine's own CF_HTML reader, applying
  the descriptor's offsets, yields exactly the fragment. `flutter_window.cpp`
  compiles against Flutter's C++ wrapper headers.

Wine is Wine's implementation of the clipboard, not Windows'. A paste into a
program on a Windows machine has not been observed.

## Entry point

`package:tom_webwork_app/main.dart` — an application, not a library: nothing
here is meant to be imported by another package. Reusable behaviour belongs one
level down, in `tom_webwork_ui` or `tom_webwork_core`.

## Example

The worked example *is* the composition root, so what follows is the smallest
one that stands the shell up — the five decisions this package exists to make.
A different root (web, Forge) changes these lines and nothing below them.

```dart
import 'package:material_ui/material_ui.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
// The KDBX binding: this root opens encrypted documents, so it links the
// document codec and stores from behind this entry point and the key provider
// from `tom_kdbx_store` (S26). The shell itself names none of them.
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
// The settings container, the token source over it, the D3 §5 storage tiers
// and the D11 store factory: desktop host capabilities this root shares with
// the Forge module.
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

// In-package, because an application exports nothing. A file under `lib/`
// writes this as a relative import; a file outside it, like this one, says
// `package:tom_webwork_app/src/…` — the same library, addressed from where
// the reader is standing.
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_app/src/file_actions.dart';

WebworkAppState buildDesktopRoot() {
  // 0. Where D3 §7.1 findings go. Bounded and in-memory, which is what core
  //    ships without a platform; §7.1's device-local rolling file is a
  //    `dart:io` backend that swaps in at this one binding. Every producer
  //    takes the port rather than reaching for a logger, which is what makes
  //    that a one-line change.
  final diagnostics = TomInMemoryDiagnostics();
  // 1. Which key store (P8). It starts in-session and is replaced with the D3
  //    §1.2 `keys` group once the settings container is open — that group lives
  //    *inside* `settings.webwork.kdbx`, so there is nothing to bind until the
  //    D3 §1.4 bootstrap has minted the key that opens it. Two providers, because
  //    documents and collaboration sidecars have independent defaults — and
  //    held by name, because the controller is typed on the KDBX-free port
  //    while the codec and the stores below need the binding itself.
  final documentKeys = TomKdbxKeyProvider();
  final collaborationKeys = TomKdbxKeyProvider();
  final keys = WebworkKeyController(
    provider: documentKeys,
    collaborationProvider: collaborationKeys,
    store: TomInMemoryKeyStore(),
  );

  // 2. Which storage backends exist. This is a desktop root, so every tier —
  //    the local filesystem, GitHub over the D3 §3 device cache, and git on a
  //    server or in a folder (D3 §2.5) — built by the desktop builder the
  //    Forge module calls too, so the two desktop hosts cannot drift into two
  //    tier sets. A web root registers GitHub and git on a server, and never
  //    imports `tom_webwork_io.dart` (D3 §5).
  final tokens = WebworkAppTokenSource(() => settings);
  // Named once and shared: the annotation sidecar has to be built over the
  // backend that can actually reach the folder, so the same set the documents
  // resolve through is what the store factory is given (woneprpc76).
  final storageBackends = webworkDesktopStorageTiers(
    tokens: tokens,
    secrets: webworkPlatformSecretStore,
    dataDirectory: dataDirectory,
  ).backends;
  final lifecycle = WebworkLifecycleController(
    keys: keys,
    backends: storageBackends,
    // Which codecs exist is a root decision like the backends. The shell
    // registers none; without this entry an encrypted locator is refused.
    codecs: [
      const WebworkBundleDocumentCodec(),
      WebworkKdbxDocumentCodec(keys: documentKeys),
    ],
  );

  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: lifecycle,
    keys: keys,
    sync: WebworkSyncController(
      scheduler: TomSyncScheduler()..start(),
      // 2b. Where a refused commit is kept. Durable, because that is the only
      //     version of the D3 §4 journal that does anything; which medium backs
      //     it is a root decision like the backends above — a folder here,
      //     browser storage on a web root.
      journal: TomMediumCommitJournal(
        medium: TomDirectoryBundleMedium(Directory(dataDirectory)),
      ),
      // The same store save uses — two stores would reconcile different files.
      documentStore: lifecycle.store,
    ),
    // 3. Which D11 collaboration backends exist. The controller does the folder
    //    scoping and the refcounting; only the factory knows the transports —
    //    and only the factory runs D11 §4.1 discovery, so it also returns whatever
    //    that discovery found worth reporting.
    //    It never *chooses* a backend (the controller already resolved that
    //    from the D11 §5 pin) and it never substitutes one: a missing GitHub token
    //    raises, which the shell shows, rather than quietly writing review
    //    comments into a file beside the document.
    annotations: TomAnnotationController(
      scopeFor: webworkAnnotationScopeFor,
      settings: TomCollaborationSettings(),
      diagnostics: diagnostics,
      createStore: webworkAnnotationStores(
        // The collaboration scope, not the document one: a shared folder's
        // sidecar is routinely opened by people who cannot open every
        // document in it.
        keys: collaborationKeys,
        tokens: tokens,
        // Device-local, and durable: D11 §7.3 promises that an annotation
        // written while GitHub is unreachable survives a restart, and §7.1.1
        // that one written while the sync loop owns a folder's container
        // does too; only a real medium delivers either.
        journalMedium: TomDirectoryBundleMedium(Directory(dataDirectory)),
        // Passed rather than defaulted: a single backend resolves nothing for
        // a remote folder, so the factory takes the whole set.
        storageBackends: storageBackends,
      ),
      // The D11 §4.2 container-form conversion, bound on the same terms: it
      // runs over the KDBX layer (`tom_kdbx_store`), behind an entry point the shell may not name.
      // A build without KDBX binds none, and the action is absent there rather
      // than present and failing.
      convertContainer: webworkCollaborationConverter(
        keys: collaborationKeys,
      ),
    ),
  );

  // 4. Which lifecycle commands the chrome runs (open/save locators).
  app.actions = webworkDesktopFileActions(app);
  // 5. Which content-type editors exist. Registering them *here* is what keeps
  //    `tom_webwork_ui`'s imports off `appflowy_editor` / `pluto_grid` /
  //    `table_calendar`.
  registerWebworkContentViews(app);
  return app;
}

Widget host(WebworkAppState app) => WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    );
```

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

License: BSD-3-Clause (see `LICENSE`).

Status: 0.1.0 — green under `flutter test`, with no network, credential or
device needed.
