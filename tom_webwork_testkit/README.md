# tom_webwork_testkit

Webwork's own test fixtures that more than one Webwork package's suite needs.

License: GPL-3.0-or-later.
Quest context: `_ai/quests/webwork/` (D33 §3.2; testing).

A Dart package's `test/` directory cannot be imported from another package.
Two packages' suites that need the same helper therefore either keep a copy
each, or reach across by a relative path that breaks when either tree moves.
This package is the third way for a fixture that is **Webwork's**: the helper
is in a `lib/`, and every package whose suite uses it names this package as a
**dev dependency**.

Nothing a product links depends on it. `tool/package_seams.dart` in
`tom_webwork_core` fails a `dependencies:` entry naming it, a `lib/` file
importing it, and a test reaching into another package's `test/` tree
(TEST-SHARE).

## What is here

| Library | What it is |
| --- | --- |
| `script_editor_summaries.dart` | `staleWebworkScriptSummaries`: rebuilds a composition root's D33 §3.2 script-editor bundles with the bundler and answers the committed files that differ — the regeneration obligation both roots' suites hold, since this project runs no CI. `webworkScriptSummaryFiles` names the two bundle files. |

## What is deliberately not here

Test support that is not Webwork's lives beside what it supports, so any
package's suite can use it:

- **The roots, the Dart CLI, the network wait and the live-GitHub contract**
  are `tom_test_support` (`tom_ai/devops/tom_test_support`): `roots.dart`,
  `dart_cli.dart`, `pump_until.dart` and `github_live.dart`.
- **The in-memory remote** is `package:tom_core_storage/testing.dart`
  (`TomMemoryRemote`, `TomMemoryStorage`), beside the storage port.
- **A fake provider run** is `package:tom_core_llm/testing.dart`
  (`llmFakeRun`), beside the provider contract.
- **The in-memory GitHub** is `package:tom_github_api/testing.dart`, beside the
  client it stands in for.
- **The golden harness and the `WidgetTester` wait** are
  `package:tom_reusable_ui/testing.dart`.
- **Anything one package uses.** A helper with one user stays in that
  package's `test/support/`.
- **Anything that names `package:test`.** A Flutter package tests with
  `flutter_test`, which pins its own version of the test API.

## Adding a fixture

Move a Webwork fixture here when a second package's suite needs it, as a
library of its own under `lib/`, and export it from
`tom_webwork_testkit.dart`. Add the package to the `dev_dependencies:` of the
package that now uses it. A helper that is not Webwork's goes to
`tom_test_support` or to the `testing.dart` of the package it stands in for.

## Entry points

- `package:tom_webwork_testkit/script_editor_summaries.dart` — `dart:io`,
  `path`, and a Dart CLI it spawns.
- `package:tom_webwork_testkit/tom_webwork_testkit.dart` — all of them.

## Example

```dart
import 'package:tom_webwork_testkit/script_editor_summaries.dart';

void main() {
  // The bundle files every composition root commits under
  // assets/summaries/, and which the staleness check rebuilds.
  webworkScriptSummaryFiles.forEach(print);
}
```

The compiled form is `example/readme_example.dart`.

Status: 0.1.0 — green under `dart test`, with no network and no credential.
