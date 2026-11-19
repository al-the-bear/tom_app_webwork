# A Future is awaited, or it says why not

Every `tom_webwork_*` package turns on two lints beyond its base set:

- **`unawaited_futures`** — a Future that is a whole statement in an `async`
  body. A dropped `await` on `store.flush()` in an edit is this.
- **`discarded_futures`** — a Future-returning call in a **synchronous** body
  that nothing receives. A `dispose()` that starts a store's close, or a
  synchronous test that calls `stack.undo()` and asserts on the next line, is
  this.

Measured when they were turned on: 63 findings across the thirteen packages,
none of them noise. In `lib/` all 28 were deliberate — a subscription's
`cancel()`, a `close()` in a synchronous `dispose`, a dialog started from a tap
— and are now `unawaited(...)`. In the suites, 21 of the 35 were missing
`await`s that passed only because every fake completes in a microtask: a
`writeString` on the asynchronous medium, an `undo()` whose result the next
line asserts on.

## The rule

A call that returns a Future is either awaited or wrapped in `unawaited(...)`.
The wrapper is the statement that dropping it is intended; when that is not
obvious from the call, a comment says why. A subscription's `cancel()` is
always `unawaited(...)` and never awaited — it takes effect when called, and
its future does not complete on a widget test's clock.

A suite drives a flow that waits on a dialog with `unawaited(...)` and then
pumps; it does not await the flow, which would wait for an answer the test has
not given yet.

## The hole neither lint covers

`expect` takes `dynamic`. `expect(medium.readBytes(p), payload)` hands it a
Future, which is an argument and therefore not a discarded Future — both lints
stay silent, in an `async` body and in a synchronous one. It fails at run time
with a message about the wrong type that names neither the `await` nor the
line. `expect(store.pending(), isEmpty)` fails as `Class 'Future<…>' has no
instance getter 'isEmpty'`.

`tom_webwork_core/tool/future_expectations.dart` reads every package's suites
with their types resolved and reports an `expect` whose actual value is a
`Future` and whose matcher is not built for one (`completion`, `completes`,
`throwsA`, …) or does not ask about the Future itself (`isA`, `isNotNull`, …).
A `FutureOr` is not reported. The core suite runs it
(`woneprpd160_future_expectations_test`); to run it alone:

```bash
dart run tool/check_future_expectations.dart   # from tom_webwork_core
```

A package whose dependencies were never fetched resolves nothing and would read
as clean; the check reports it as NOT MEASURED instead.
