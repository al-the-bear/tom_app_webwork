/// The wait a widget suite makes for a **network-backed** action: real time
/// passes, a frame is pumped, and the two alternate until a condition holds
/// or a deadline passes — and the failure says what was on screen (woneqrc8).
///
/// **Why `pumpAndSettle` cannot do this.** `testWidgets` runs on a fake clock:
/// a settle pumps frames until none is scheduled, advancing that clock, and
/// gives up on its own timeout. A load against a real server — a `loadSection`
/// over real GitHub, a completion from a real model — finishes in **real** time,
/// which the fake clock does not advance, while the widget shows an
/// indeterminate progress indicator that schedules a frame for as long as the
/// load takes. So the settle never sees a quiet frame and times out, on a
/// panel that is doing exactly what D11 §8.1 asks of it. Measured: the live
/// panel suite failed four of four on `pumpAndSettle timed out` in its opening
/// wait (ledger run 2026-09-30T13:46Z). The offline suites never meet this,
/// because an in-memory load completes inside a single pump.
///
/// **What the wait does instead.** Let real time pass — in Flutter, inside
/// `runAsync` — then pump one frame **outside** it, and ask the condition;
/// repeat. The two halves must stay apart: a frame pumped inside `runAsync`
/// trips the binding's own zone assertion, and real time waited outside it
/// never reaches a future the fake zone owns.
///
/// **Why the policy is here and the `WidgetTester` binding is not.** This
/// package is pure Dart. `tom_webwork_core`, `tom_webwork_ai` and
/// `tom_webwork_scripts` resolve it with `dart pub get`, and a `flutter_test`
/// dependency here stops core from resolving — measured 2026-10-07:
/// `flutter_test` pins `analyzer` below core's own dev constraint. So what
/// both test frameworks can share is here and framework-free: the order of
/// the loop, the deadline, the step, the shape of the report. The binding to
/// a `WidgetTester` — `tester.pumpUntil(finder)` — is twenty lines in
/// `tom_webwork_app/test/support/pump_until.dart`, the one package that has
/// network-backed widget suites. If a second Flutter package grows one, that
/// binding moves to a Flutter test-support package rather than being copied.
// intentionally-not-discovered: a helper the widget suites bind; it declares
// no tests of its own.
library;

/// How long a wait may take before it reports. Two minutes: above the longest
/// live load measured (a thread arriving from real Issues, ~25 s; a model's
/// completion, ~60 s under a slow transport) and below every live test's own
/// five-minute bound, so the report is this one and not the harness's.
const defaultPumpUntilTimeout = Duration(minutes: 2);

/// Real time let pass between two frames. A quarter second: fine enough that
/// a fast round trip is not charged a slow one's budget, coarse enough that
/// a two-minute wait is 480 frames and not 120 000.
const defaultPumpUntilStep = Duration(milliseconds: 250);

/// The deadline passed before the condition held.
///
/// Carries what was waited for, how long, and what the screen held at the
/// end — the datum that separates "the load never came" from "the load came
/// and the widget shows it under another key".
class PumpUntilTimeout implements Exception {
  /// What the wait was for, as the caller named it.
  final String what;

  /// Real time that passed before giving up.
  final Duration waited;

  /// The deadline that passed.
  final Duration timeout;

  /// The screen at the end, as the caller's `onScreen` rendered it.
  final String onScreen;

  /// Where to look first, when the caller knows.
  final String? hint;

  PumpUntilTimeout({
    required this.what,
    required this.waited,
    required this.timeout,
    required this.onScreen,
    this.hint,
  });

  /// The report, in one paragraph.
  String get message {
    final buffer = StringBuffer()
      ..write(
        'Waited ${_seconds(waited)} for $what and it never arrived '
        '(deadline ${_seconds(timeout)}). On screen at the end: $onScreen',
      );
    if (hint != null) buffer.write('\n$hint');
    return buffer.toString();
  }

  @override
  String toString() => 'PumpUntilTimeout: $message';

  static String _seconds(Duration d) =>
      '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';
}

/// Alternates [passTime] and [pumpFrame] until [matches] holds, and throws
/// [PumpUntilTimeout] — naming [what], the time waited and [onScreen]'s
/// rendering — once [timeout] of real time has passed without it.
///
/// [matches] is asked **first**, before any time passes: a condition that
/// already holds costs nothing. It must therefore state a *result* ("the
/// comment is in the store", "the loading key is gone") and never the absence
/// of one ("nothing is pending"), which is true the instant an interaction
/// returns and before its handler has reached its first await — measured,
/// the first version of the panel suite's wait reported a count of zero on a
/// store that went on to write one.
///
/// [passTime] receives [step] and lets that much real time pass; [pumpFrame]
/// renders one frame afterwards. The Flutter binding supplies
/// `runAsync(() => Future.delayed(step))` and `pump()` respectively.
Future<void> pumpUntil({
  required String what,
  required bool Function() matches,
  required Future<void> Function() pumpFrame,
  required Future<void> Function(Duration step) passTime,
  required String Function() onScreen,
  Duration timeout = defaultPumpUntilTimeout,
  Duration step = defaultPumpUntilStep,
  String? hint,
}) async {
  final clock = Stopwatch()..start();
  while (!matches()) {
    if (clock.elapsed >= timeout) {
      throw PumpUntilTimeout(
        what: what,
        waited: clock.elapsed,
        timeout: timeout,
        onScreen: onScreen(),
        hint: hint,
      );
    }
    await passTime(step);
    await pumpFrame();
  }
}
