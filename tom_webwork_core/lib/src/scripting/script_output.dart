/// What a run printed (D33 §5.4).
///
/// §5.4 asks for `stdout` and `stderr` **interleaved in arrival order**, and
/// that is why a transcript is a list of tagged lines rather than two buffers:
/// interleaving reconstructed from two sequences is a guess about which write
/// came first, and the one thing a person reading a debug transcript needs is
/// the order the program produced it in.
library;

import 'package:meta/meta.dart';

/// Which stream a line came from.
enum WebworkScriptStream {
  /// `print`, the `stdout` sink a script sees, and `dart:io`'s `stdout`,
  /// which the host redirects here.
  stdout,

  /// Writes to the `stderr` sink a script sees.
  ///
  /// The `stderr` sink the host supplies (D32 §4.1), and `dart:io`'s
  /// `stderr`, which the host redirects here: both producers call one emitter,
  /// which is how the two streams are captured in one order.
  stderr,
}

/// One line of a run's output.
class WebworkScriptOutput {
  final WebworkScriptStream stream;

  /// The line, without its terminator.
  final String text;

  /// When the worker produced it, in UTC — so a transcript carried across an
  /// isolate boundary keeps the order it was made in rather than the order it
  /// was received in.
  final DateTime at;

  WebworkScriptOutput({
    required this.stream,
    required this.text,
    DateTime? at,
  }) : at = (at ?? DateTime.now()).toUtc();

  Map<String, Object?> toMap() => {
        'stream': stream.name,
        'text': text,
        'at': at.toIso8601String(),
      };

  static WebworkScriptOutput fromMap(Map<Object?, Object?> map) =>
      WebworkScriptOutput(
        stream: WebworkScriptStream.values
            .firstWhere((s) => s.name == map['stream']),
        text: map['text']! as String,
        at: DateTime.parse(map['at']! as String),
      );

  @override
  String toString() => '[${stream.name}] $text';
}

/// A run's output, bounded (D33 §5.4).
///
/// **Bounded is the point.** A runaway loop that prints is exactly the case a
/// transcript must not turn into an out-of-memory, and it is also the commonest
/// reason somebody is reading one. So the cap is a *fact the reader is told*
/// rather than a silent truncation: [droppedLines] says how many lines went
/// unretained, and a panel that shows the transcript has to say so.
class WebworkScriptTranscript {
  /// The retained lines, oldest first.
  final List<WebworkScriptOutput> lines;

  /// How many lines were produced beyond [maxLines] and never retained.
  ///
  /// The **oldest** are kept rather than the newest, because a transcript is
  /// read forwards: the first thing a runaway prints is what explains it, and
  /// the ten-thousandth is the same line again.
  final int droppedLines;

  const WebworkScriptTranscript({
    this.lines = const [],
    this.droppedLines = 0,
  });

  static const empty = WebworkScriptTranscript();

  /// The default ceiling. Large enough that an ordinary debugging session never
  /// meets it, small enough that a runaway is bounded in the low megabytes.
  static const maxLines = 2000;

  /// The per-line ceiling. A single line can be arbitrarily long — a script
  /// that prints a whole document body makes one — and a transcript that kept
  /// it would defeat [maxLines] with one write.
  @visibleForTesting
  static const maxLineLength = 4000;

  bool get isEmpty => lines.isEmpty && droppedLines == 0;
  bool get isNotEmpty => !isEmpty;
  bool get truncated => droppedLines > 0;

  /// [text], clipped to [maxLineLength] with the clipping stated in the line
  /// itself — so a reader who sees a suspiciously round line knows why.
  static String clip(String text) => text.length <= maxLineLength
      ? text
      : '${text.substring(0, maxLineLength)}… '
          '(${text.length - maxLineLength} more characters)';
}
