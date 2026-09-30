# Webwork — development guidelines

Guidelines that apply to the `tom_webwork_*` packages in this repository. The
workspace-wide guidelines in the container's `_copilot_guidelines/` apply as
well; what is here is specific to Webwork.

| Document | Purpose |
| -------- | ------- |
| [context_across_await.md](context_across_await.md) | Why the lint does not see a `context` read through a getter after an `await`, the rule, and the audit that holds it |
| [widget_tests.md](widget_tests.md) | When a `findsNothing` is evidence, and how to audit the ones a suite already has; why an overflow check has to walk a scrollable surface to its end; why a body is asserted where nothing bounds its height, in the package that owns it |
