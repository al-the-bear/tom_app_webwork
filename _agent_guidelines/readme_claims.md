# README claims are checked names

Every `tom_webwork_*` README is held to two contracts in `tom_webwork_core`'s
suite. `test/wonecodeprpb4_package_readme_test.dart` checks **presence**: a
README, the mandatory headings, a compiled example, a version-bearing status
line, the licence text. `test/woneqrc10_readme_claims_test.dart` checks what
the prose **names**, and the repository README's packages table.

## The name rule

Every API-shaped name a package README writes in backticks outside a fenced
block must be code that package can reach:

- **API-shaped** is the rule `_bin/check_spec_api_references.py` uses for the
  specifications: a `Webwork…` / `webwork…` CamelCase identifier, a
  `Webwork….member` (both halves), a `name()` call. File names, YAML keys and
  setting names (`webwork_id`, `clipboardClearSeconds`) are not API-shaped.
- **Reach** is the package's own `lib/` and the `lib/` of every package it
  reaches through `path:` entries under `dependencies:` — comments stripped,
  and by usage rather than declaration: a name the code uses exists.
- **A neighbour's name says whose it is.** A name that lives in a package this
  one does not depend on is accepted when the same paragraph names that
  package — "`tom_webwork_desktop`'s `WebworkAppSettings`" — and is then
  checked against that package. Without the package name the finding is
  ELSEWHERE, with the package it was found in.
- **A private name is not a claim a reader can use.** A name the code has only
  as `_name` is reported PRIVATE. Describe what the private code does instead
  of naming it.

Fences are not read: the `## Example` fence is the compiled
`example/readme_example.dart`, which the analyzer already holds to the API.
Behaviour claims are outside any name check.

When the test goes red, **fix the README** — the code is the source of truth.
Change product code to match prose only when a specification says the code is
what is wrong.

## The repository README

`app_webwork/README.md`'s `## Packages` table lists exactly the package
directories of the repository, each linked as `name/`, and its "Still to be
built" paragraph names only packages that do not exist yet. A package added or
built is a README edit in the same commit.

## The overview's half

The quest overview's per-package bullets follow the same rule, but they live in
the AI-state layer, which nothing in this repository may read. They are checked
by the container's `buildkit :check` rule `docs.api-names` (tom_webwork_core's
`scopes:` entry of its `buildkit_master.yaml` names the overview as a document).

```bash
dart test test/woneqrc10_readme_claims_test.dart   # from tom_webwork_core
```
