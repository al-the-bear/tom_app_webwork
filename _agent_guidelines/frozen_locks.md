# Frozen locks — what a package resolves must be what its suite tested

`pubspec.lock` is gitignored across the workspace, and `dart pub get` is
**lock-preserving**: a lower-bound constraint such as `^1.29.0` admits every
newer release but never *selects* one once a lock exists. So a lock freezes at
whatever was current when the package was first resolved on a machine, the
freeze is per machine, and no diff ever shows it. A suite green against a frozen
lock certifies a version nobody installs.

This repository found it the expensive way: `tom_webwork_scripts`, the one
package that names the interpreter, ran its scripts on `tom_d4rt` 1.29.0 for
months while 1.210.0 sat in the same machine's pub cache.

## The guard

`tom_webwork_core/test/frozenlocks_resolution_guard_test.dart` runs with core's
suite and walks every package under the repository root, nested ones included:

| Case | What it holds |
| --- | --- |
| `FROZENLOCKS-1` | No direct `tom_*` dependency resolves from `path` without the pubspec (or a `pubspec_overrides.yaml`) declaring it. |
| `FROZENLOCKS-2` | No hosted `tom_*` resolution is older than a version already in this machine's pub cache. |
| `FROZENLOCKS-3` | Every entry in the exception list still describes a frozen lock. |

**The pub cache is the discriminator**, not the sibling working tree: a newer
version in the cache proves pub had it available and did not take it, while a
sibling's pubspec cannot tell a frozen lock from an unpublished sibling. The
inference is one-directional on purpose — a cold cache under-reports rather
than accusing an innocent package — so `FROZENLOCKS-2` skips below five cached
`tom_*` packages instead of passing vacuously, and prints the cache size on
every run.

`buildkit :locks --check --all --path app_webwork` from the workspace folder
asks the question read-only from outside, judged against pub.dev instead of the
cache.

## The sweep, when it goes red

A red guard is a repair, not a todo (root guideline `checks_and_scripts.md`
§ 3); its failure ends with the line to run:
`repair: buildkit :locks --upgrade --path <repository>; do not file a todo`.

1. Run that command. It moves only the stale `tom_*` resolutions
   (`pub upgrade --unlock-transitive`), in the named package **and in every
   nested package under it** — `tom_webwork_scripts/script_api` carries its own
   lock — and prints `LOCK` lines for the tracked locks it changed, which are
   committed with the turn after `dart analyze`.
2. Run that package's suite. An upgrade is a behaviour change; the first green
   run is the evidence, not the upgrade.
3. Raise the floor in `pubspec.yaml` to the version the suite ran against, so a
   fresh clone resolves what was tested rather than what was once current.
4. If the upgrade did **not** move a version, it is HELD, a decision: a
   constraint somewhere in the graph holds it (raise it, or add a held-back
   entry naming the todo that lifts it), or the sibling working tree has
   unpublished work (publish it) — never re-resolve around it.

## Exceptions

The guard's `_frozenLockExceptions` map is keyed `<package>/<dependency>` — one
resolution, never a whole package, so a second freeze in the same package is
still reported. Every entry names the reason **and who unfreezes it**; an
exception with no owner is a leak. `FROZENLOCKS-3` deletes an entry the moment
it stops describing a frozen lock, which is what keeps the list from outliving
its reasons.

The list is empty.
