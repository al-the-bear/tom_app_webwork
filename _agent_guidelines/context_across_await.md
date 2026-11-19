# A `State`'s context is not read across an `await`

`use_build_context_synchronously` is on in every Flutter package here, and it
catches a `context` named directly after an `await` with no `mounted` check
between. It does not catch a read **through a member**: a getter such as
`WebworkAppState get _app => WebworkAppState.of(context);` used after an
`await` passes the analyzer. Measured: a probe with both shapes was flagged on
the direct one and on nothing else.

The D11 §8.1 annotation panel had exactly that shape, and it threw out of an
async gap the first time a write took seconds rather than a microtask, taking
the flush after it with it. No widget test saw it, because every widget test
runs over an in-memory store and the gap there is a microtask wide.

`setState` after an `await` is the same hazard with no lint at all: a dialog
is modal, but the widget under it can still be gone by the time it closes.

## The rule

After an `await`, a `State` does not read `context` — directly, through
`Theme.of`, `Navigator.of`, `ScaffoldMessenger.of`, `WebworkAppState.of`, or
through any member that does — and does not call `setState`, unless one of
these holds:

- **Resolved before.** What the code needs after the gap is read into a local
  before the `await`, and the local is what is used after.
- **Guarded.** `if (!mounted) return;` (or `context.mounted` in a flow that
  was handed one) stands between the `await` and the read.

Decide per site whether the work is still owed when the widget is gone. The
panel's answer: the *write* is owed and goes through; the history entry and
the report are not.

## What holds it

`auditContextAcrossAwait` in `tom_webwork_core/tool/package_seams.dart`
(CONTEXT-GAP) walks every `State` class in every package's `lib/`, finds the
members that read `context` or call `setState` without being handed a
`BuildContext` — transitively, so a method two calls away counts — and fails
a use of one after an `await` with no `mounted` check between. The statement
holding the `await` is skipped whole: `context` handed to the awaited call is
read before the gap.

It is line-based and answers to the shape of the text. What it cannot see:
a reader reached through a field that holds another object, and a `mounted`
check that is not on its own line. Both are rare here and the lint's own
shape has the same limits.
