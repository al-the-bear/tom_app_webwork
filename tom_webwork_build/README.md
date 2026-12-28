# tom_webwork_build

Webwork's continuous integration — complete, and driven by hand.

License: BSD-3-Clause.
Status: 0.4.1 — every stage runs on macOS; the Linux and Windows entry
scripts exist and parse, and have not yet been run on a Linux or Windows host.

## Why it is shaped like this

The decision (2026-10-06): **no CI automation runs anywhere** — not on any
fleet machine at the OS level (no launchd agent, crontab entry, systemd timer,
scheduled task or git hook) and not in the cloud (no GitHub Actions workflow).
**The CI is nonetheless complete**, and every part of it is started by a
person, from the cloned repository, with one script. This directory is that
script, its stages and their logs. Nothing schedules it, and nothing may be
added that does.

What it replaces: three GitHub workflows in the container and one in the `_ai`
repository, none of which ran (they needed a credential the repositories never
held), and the ad-hoc verification scripts kept under `ztmp/` on one machine.
Their lessons are built in — see *The serial rule* and *Logs* below.

## Which packages

Webwork's packages live in two repositories: its applications and their
tooling here, in `app_webwork`, and its libraries in `tom_forge_modules`
(`tom_ai/modules_forge`) beside Forge's. The CI runs over both. It finds the
libraries' repository from the path dependency `tom_webwork_app` declares on
`tom_webwork_core`, never from a list. From each repository it takes the
`tom_webwork_*` packages; Forge's packages beside the libraries are Forge's,
and `:seams` resolves them only for the dependency-direction audit. A path
written in this README as a package's (`tom_webwork_core/…`) is in whichever
repository holds that package.

## Entry scripts

| Script | Platform | What it does |
| --- | --- | --- |
| `ci.sh` | macOS, Linux | Finds the Flutter SDK's Dart (`FLUTTER_ROOT`, else `flutter` on `PATH`, else `dart` on `PATH`), runs `dart pub get` here when the lockfile is missing or older than the pubspec, then runs `bin/tom_webwork_build.dart` with the arguments it was given. Exits with the tool's exit code. |
| `ci.ps1` | Windows (PowerShell) | The same as `ci.sh`, in PowerShell (`dart.bat` of the Flutter SDK). |
| `ci.cmd` | Windows (cmd.exe) | Starts `ci.ps1` with the same arguments — under `pwsh` when installed, else Windows PowerShell — with `-ExecutionPolicy Bypass` for that one process. |
| `bin/tom_webwork_build.dart` | any | The tool itself, on `tom_build_base`: parses the stage commands, `--help` and `--version`, runs the stages, prints the summary line. The scripts only locate Dart and start it. |

```bash
cd app_webwork/tom_webwork_build
./ci.sh :all              # everything, in order, continuing past a red
./ci.sh :test             # one stage
./ci.sh :seams :shared    # several, in the order given, one summary
./ci.sh --help            # the stages
```

On Windows, `ci.cmd :all` or `.\ci.ps1 :all`. A stage name may be shortened
to any unambiguous prefix (`:te` is `:test`).

### On Windows: start from a short path

`:desktop` builds both desktop roots with MSBuild, whose file tracker does not
use long paths even with `LongPathsEnabled` set. From a clone at
`C:\Code\al_the_bear\…\tom_agent_container` a plugin header's path is longer
than 260 characters (measured on legiondary01: 267, `C1083` on
`flutter_secure_storage_windows_plugin.h`), and both builds fail. Map the
workspace folder to a drive letter and start the run from there, so the
repository's relative path dependencies still resolve:

```bash
# Git Bash
cmd //c "subst T: C:\Code\al_the_bear\inhouse\second_wind\enterprise_flutter\tom_agent_container"
cd /t/app_webwork/tom_webwork_build
MSBUILDDISABLENODEREUSE=1 pwsh -NoProfile -ExecutionPolicy Bypass -File ci.ps1 :all
cmd //c "subst T: /D"
```

`subst` holds for the logon session that made it. A run over SSH dies with
the session, so on a host where nobody is logged on start the script from a
one-shot scheduled task with the S4U logon type (`New-ScheduledTaskPrincipal
-LogonType S4U`: it runs as the user, logged on or not, and needs no stored
password; an `schtasks /create` task is "interactive only" and never starts
there) and follow its log.

## Stages

`:all` runs them in this order. Every stage runs every step even when one is
red: a verification run that stops at the first red hides the second.

| Stage | Runs | Log(s) in the run folder |
| --- | --- | --- |
| `:analyze` | in every package: `pub get`, then `flutter analyze` (Flutter packages) or `dart analyze --fatal-infos` (Dart packages) — infos are fatal in both | `analyze.<package>.log` |
| `:test` | in every package: `flutter test` or `dart test`, the package's default suite **less its UI tests** (`--exclude-tags "golden \|\| ui-flow"` where the package has them) | `<package>.log` |
| `:seams` | `flutter pub get` in every Tom Forge package (the dependency-direction audit follows their resolved graphs, and reports an unresolved one as unverifiable), then `tom_webwork_core`'s `tool/check_package_seams.dart` — the package boundaries, including the D12 Webwork → Forge dependency direction — and `buildkit -p . :unreferenced` in `tom_webwork_core` (the unreferenced-export audit `tom_build_kit` runs over the `unreferenced:` section of core's `buildkit.yaml`) | `seams.forge-pub-get.log`, `seams.log`, `unreferenced_exports.log` |
| `:licences` | the licence tests by name: core's `wonecodeprpd10_third_party_test.dart` (the libraries' `THIRD_PARTY.md` in `tom_forge_modules` against their pubspecs), this package's `third_party_test.dart` (this repository's `THIRD_PARTY.md` against the applications' pubspecs and the AI server payload), `wonecodeprpb4_package_readme_test.dart` (the BSD-3 line and text in every package and the root) and `kpass3_copyleft_locks_test.dart` (no GPL, AGPL or LGPL package in any lock; every linked package's licence admitted, every MPL-2.0 one named in `THIRD_PARTY.md`), and each desktop root's `woneqr49_editor_licence_path_test.dart` (the script editor's path, as that root resolves it, is permissively licensed — the audit is `tom_test_support`'s). A listed file that no longer exists turns the stage red | `licences.<package>.log` |
| `:ui` | **macOS only.** In every package whose tests declare `@Tags(['golden'])` or `@Tags(['ui-flow'])`: `flutter test --tags "golden \|\| ui-flow"` — the pixel comparisons and the UI flows. After each package it names where a failed golden's diff images are (`<package>/testlog/goldens/`, cleared before the run) and where the flows' screenshots are (`<package>/testlog/ui_flows/`). On another host it is a named skip | `ui.<package>.log` |
| `:web` | `flutter build web --release` in `tom_webwork_web`, and a check that `build/web/main.dart.js` was written | `web.log` |
| `:mobile` | the release builds of the phone and tablet root, `tom_webwork_mobile`: `flutter build ios --release --no-codesign` on a macOS host (a check that `build/ios/iphoneos/Runner.app` was written), and `flutter build apk --release` on every host (`build/app/outputs/flutter-apk/app-release.apk`), signed with the key named in `~/.tom/android/tom_webwork_mobile.properties` when it is there, else the debug key | `mobile.ios.log`, `mobile.android.log` |
| `:desktop` | `dart run tool/package_app.dart <host>` in each desktop root (`webworkCiDesktopRoots`: `tom_webwork_app` and Webforge, `tom_webwork_webforge`) — both run `tom_webwork_ai`'s `packaging.dart`: the host's own `flutter build macos`, `linux` or `windows --release`, with the AI server's source staged beside the executable and verified | `desktop.<package>.log` |
| `:package` | `package_app.dart --verify` in each desktop root against its existing release build (the source is there, and no `node_modules` or Agent SDK is); then the AI server's install-then-run: `tom_core_agentic`'s `install_agent_sdk_server` into a fresh app-data folder under `ztmp/`, and the two packaging suites with the payload required | `package.verify.<package>.log`, `package.ai-payload.log` |
| `:shared` | the suite of every package **outside Webwork's own** (the `tom_webwork_*` packages of both repositories) that a Webwork package reaches by `path:` dependency — `tom_forge_core`, the modules, `tom_d4rt_host`, and the rest; Tom Core and the packages its releases pull in are taken from pub.dev, so `:shared` does not run them. Found, never listed: the `dependencies` and `dev_dependencies` of every package `:test` runs, then transitively the `dependencies` of each package reached (a shared package's own dev dependencies are its suite's business). Each is resolved (`pub get`) and run with `dart test` or `flutter test`, except where `webworkCiSharedRunners` names a command (none today). A package with no suite — no `test/` directory, or only test files that declare no `main` (the `flutter_inappwebview` fork ships empty placeholders) — is a named skip, and so is each package in `webworkCiSharedSkips` with its reason: `tom_build_kit`, whose integration tests rewrite the workspace itself and run only in a clean container (Webwork's one `buildkit` command runs in `:seams`) | `shared.<path>.log`, e.g. `shared.tom_ai.modules.tom_formula.log` |
| `:all` | all of the above — `:ui` only on macOS | all of the above |

**`:ui` owns the UI tests; `:test` does not repeat them.** A golden is a
macOS-baselined picture and a flow is a slow walk through the real app, so
they run once, in `:ui`, where a red is reported beside the folders that hold
the evidence. The packages are found by the tags their test files declare, so
a new golden or flow suite joins the stage by being tagged. How to read, add
and regenerate them is in the repository's development guidelines,
`_agent_guidelines/ui_testing.md`.

**`:web` owns the web build; `:test` does not repeat it.** The web package's
suite carries `web_build_test.dart`, which runs the same release build when
nothing tells it not to. `:test` sets `TOM_SKIP_WEB_BUILD=1` for every suite,
so that test skips and says why in the log, and the build runs once, in
`:web`, where a red names the build rather than a test. The browser tests on
Chrome stay in `:test`.

**`:package` needs `:desktop` first** — it checks a release build — and it
needs the network and Node.js 20 or later (found the way the app finds it:
`PATH`, nvm, Homebrew, `/usr/local`). The installer downloads Anthropic's
Agent SDK into `tom_webwork_build/ztmp/ai-app-data`, which is gitignored and
never shipped.

**Prerequisites:** a Flutter SDK; Chrome (the web suite's browser tests); the
host's desktop toolchain (Xcode on macOS, the GTK and clang packages on Linux,
Visual Studio's C++ workload on Windows); on macOS also CocoaPods on `PATH`,
because Webforge's terminal plugin `flutter_pty` has no Swift Package Manager
support (without `pod` the Webforge build in `:desktop` stops with "CocoaPods
not installed", and `:package` then has no build to verify); Node.js and the
network for `:package`.

### The packages a stage runs over

Found, never listed: every `tom_webwork_*` directory that holds a
`pubspec.yaml`, plus a package nested one level inside one of them when it has
its own `test/` directory, because the parent's suite does not reach it. A
nested package without a suite (`tom_webwork_scripts/script_api`) is analysed
as part of its parent. The Tom UI modules Webwork takes by path from
`tom_ai/modules` run in `:shared`. This
package is one of the packages: its own analysis and suite run in `:analyze`
and `:test` like any other.

## The serial rule

**Never two `flutter` processes at once in this workspace.** Concurrent
invocations corrupt each other — the shared build cache, the tester's ports,
the tool's own state — and the result reads as a flaky test rather than as a
collision (measured). So:

- The stages run strictly one step at a time; nothing in a run is parallel.
- Every child process is started under the **workspace flutter lock**, the
  same lock agent sessions here take by hand:
  `<workspace>/ztmp/flutter.lock`, a directory created with `mkdir` (atomic;
  whoever creates it holds it). A run that finds it taken waits, says so on the
  console once a minute, and starts when it is free. A person running `:all`
  while an agent runs `flutter test` therefore takes turns with it.
- The lock is held per child process, not for the whole run, so neither side
  waits for the other's entire run; it is released when the child ends, when
  it fails, and on Ctrl-C.
- `TOM_FLUTTER_LOCK` overrides the path. A repository checked out outside the
  workspace uses `app_webwork/ztmp/flutter.lock`.
- A lock left by a killed process is an empty directory: `rmdir` it.

## Logs

Every run writes into **`tom_webwork_build/testlog/<yyyyMMdd-HHmmss>/`**
(gitignored — `testlog/` is ignored repository-wide):

- one log per step, named as in the stage table, holding the step's
  **complete** output: each command, its directory and start time, every line
  of stdout and stderr as it arrived, and its exit code;
- `summary.txt`: one line per step (green/RED, duration, test counts, log)
  and the summary line.

Output is written line by line as the child produces it — never piped through
`tail`, never held until exit — so a long suite can be followed with
`tail -f` while it runs, and a killed run keeps everything up to the kill. The
console shows one progress line per step.

**The last line of output is the one summary line**, and the exit code is
non-zero when any step is red:

```text
CI GREEN: analyze test seams licences web mobile desktop package shared — <n> steps, 0 red, in <time> — logs tom_webwork_build/testlog/<timestamp>
CI RED: 1 of <n> steps red — test tom_webwork_ai (tom_webwork_build/testlog/<timestamp>/tom_webwork_ai.log) — in <time>
```

Old run folders are not pruned; delete them by hand when they are no longer
wanted.

## Runs on the fleet hosts

Each run's full record (its `summary.txt` and one log per step) is its run
folder.

| Date | Host | Command | Run folder | Result |
| --- | --- | --- | --- | --- |
| 2026-12-12 | bigbeast (x64 Linux) | `./ci.sh :all` | `testlog/20261212-011526` | 21 of 153 red: the AI server's lockfile missing from every clone, fresh-clone and Linux defects, `:shared` |
| 2026-12-12 | legiondary01 (x64 Windows) | `ci.ps1 :all` (S4U task, `C:`) | `testlog/20261212-012045` | 53 of 153 red: the same, plus Windows path, process and MAX_PATH defects |
| 2026-12-12 | bigbeast | `./ci.sh :all` after the fixes | `testlog/20261212-105215` | 12 of 153 red: `:desktop`, `:package` (`linux-x64`), `:web`, `:seams`, `:licences` green; `:shared` in other quests' packages |
| 2026-12-12 | legiondary01 | `ci.ps1 :all` from `T:` | `testlog/20261212-105251` | 43 of 153 red: `:seams`, `:licences`, `:web` and the AI install (`win32-x64`) green; release builds still failing (stale build folders, no NuGet) |
| 2026-12-12 | bigbeast | `./ci.sh :test` | `testlog/20261212-125437` | 1 of 18 red: FROZENLOCKS-2, tom_build_base 2.60.0 published that day |
| 2026-12-12 | legiondary01 | `ci.ps1 :test :desktop :package` from `T:`, NuGet on PATH | `testlog/20261212-125450` | 3 of 23 red: both release builds, `--verify` and the AI install green; FROZENLOCKS-2, the Chrome browser suite (it stops after loading its first file under the non-interactive task; to be checked from an interactive logon), a status-bar overflow in a Webforge golden test |

## Reporting a red, especially a one-off

**The log is the finding.** A red that a rerun does not reproduce was lost
three times before this existed, because nothing had kept the run that failed
— and the rerun's green is exactly the thing that cannot tell a flake
from a defect. So:

1. Do not rerun first. Open the log the summary line names, and copy the
   failing test's name, its assertion and its stack trace.
2. Record it — in the todo or issue the work belongs to — with the run
   folder's path, the commit (`git rev-parse --short HEAD`), the host, and the
   excerpt. Keep the run folder until the finding is resolved.
3. Then rerun the one package (`./ci.sh :test` runs them all; for one,
   `flutter test` or `dart test` in that package, under the lock). A green
   rerun makes it an intermittent, which is still a finding; it does not make
   it nothing.

## What is not a stage

- **The live suites.** They spend real quota against GitHub and Anthropic, so
  they skip unless `TOM_LIVE` is set, and the only thing that sets it is
  their own ledgered runner, started on purpose:
  `cd tom_webwork_core && dart run tool/run_live_tests.dart` (see that file's
  header for the credential and the `--history` view).
- **The todo-schema guard** of the `_ai` repository. It is the pre-commit hook
  on each machine, plus, by hand, `python3 schemas/validate_todo_corpus.py -v
  --root .` and `python3 schemas/test_todo_schema_guard.py` in `_ai`.

## Where the retired cloud workflows' checks run now

| Workflow (deleted) | What it checked | Where it runs now |
| --- | --- | --- |
| container `.github/workflows/ai-payload.yaml` | the AI server installs from its lockfile and the installed server runs | `:package` (the install-then-run step) |
| container `.github/workflows/forge-core-suite.yaml` | `tom_forge_core`'s suite | `:shared` |
| container `.github/workflows/package-seams.yaml` | `check_package_seams`, including the Webwork → Forge dependency direction over every resolved Forge package | `:seams` |
| `_ai` `.github/workflows/todo-schema.yml` | the todo corpus, the guard suite, schema edits against the corpus | the pre-commit hook, and `validate_todo_corpus.py` / the guard suite run by hand |

## Entry point

The scripts above are the entry. The library behind them, for a tool or test
that wants the stage list or the package discovery:

- `package:tom_webwork_build/tom_webwork_build.dart` — `WebworkCiWorkspace`
  (the two repositories, their packages, Forge's core, the lock path),
  `webworkCiStages` with `webworkCiInAll`, `WebworkCiStages` (what each stage
  does), `webworkCiRun` and `webworkCiRunner` (the runner the binary starts).

The run itself is `package:tom_build_base/ci.dart`'s — `CiRun` (stages in
order past any red, one log per step, `summary.txt`), `CiLock` (the flutter
lock), `CiProcessRunner` (a child's output streamed whole into its log),
`ciSummaryLine` and `ciToolRunner` — so another repository's hand-run CI is
the same machinery with its own stage list.

## Example

What a run would cover, without running anything — the packages, the shared
packages `:shared` runs and the lock:

```dart
import 'package:tom_build_base/ci.dart';
import 'package:tom_webwork_build/tom_webwork_build.dart';

void main() {
  final workspace = WebworkCiWorkspace.find();
  for (final package in workspace.discoverPackages()) {
    print('${package.name} (${package.isFlutter ? 'flutter' : 'dart'})');
  }
  for (final package in workspace.sharedPackages()) {
    print('shared: ${package.name}');
  }
  print('lock: ${workspace.flutterLockPath()}');
  final stages = resolveCiStages(
    ['all'],
    stages: webworkCiStages,
    inAll: webworkCiInAll(),
  );
  print('stages: ${stages.join(' ')}');
}
```

The compiled form is `example/readme_example.dart`; keep the two in step.
