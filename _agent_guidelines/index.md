# Webwork — development guidelines

Guidelines that apply to the `tom_webwork_*` packages in this repository. The
workspace-wide guidelines in the container's `_agent_guidelines/` apply as
well; what is here is specific to Webwork.

| Document | Purpose |
| -------- | ------- |
| [context_across_await.md](context_across_await.md) | Why the lint does not see a `context` read through a getter after an `await`, the rule, and the audit that holds it |
| [frozen_locks.md](frozen_locks.md) | Why a gitignored `pubspec.lock` freezes per machine, the repo-wide guard that holds every package's resolution to the pub cache, the sweep when it goes red, and the owner-named exception list |
| [readme_claims.md](readme_claims.md) | The README name rule — every backticked API name a package README uses must be code that package can reach, a neighbour's name says whose it is, a private name is not a claim — and the root README's packages table, held to the package directories |
| [futures_in_tests.md](futures_in_tests.md) | The two Future lints every package turns on, the rule they enforce (`await` or `unawaited(...)`), and the check for the `expect` shape neither sees |
| [test_ids.md](test_ids.md) | How a test id is formed (the todo code and a number, run on across files), group ids, live tests declared once; unique in the package |
| [widget_tests.md](widget_tests.md) | When a `findsNothing` is evidence, and how to audit the ones a suite already has; why an overflow check has to walk a scrollable surface to its end; why a body is asserted where nothing bounds its height, in the package that owns it |
| [i18n.md](i18n.md) | Texts: the text reference of code without a scope (the kit's `ForgeText`, `WebworkUserException`), the scopes every package is mounted and constructed in with the table of who constructs whose component, the shared coverage carriers in `tom_webwork_testkit`, the TEXTS-COVERED audit, what is not translated |
| [ui_authorization.md](ui_authorization.md) | Authorization: how a Webwork action, area, view, editor and configuration section gets its id (the kit's `forge*AuthId` helpers), the four grades of a Webwork editor, where an action is checked, the tests |
| [ui_testing.md](ui_testing.md) | Goldens and UI flows: the verdict-before-picture rule, fonts and platform, determinism, known-red cases, regenerating and reviewing; the flow harness and how to add a step; the manual CI's `:ui` stage and how a suite joins it |
