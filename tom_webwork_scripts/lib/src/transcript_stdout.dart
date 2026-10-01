/// `dart:io`'s `stdout` and `stderr`, as a script run sees them: the run's
/// transcript (D33 §5.4), not the application's console.
///
/// The host grants the interpreter `dart:io` (D-D32-5: scripts are
/// unrestricted by policy), and a granted script reaches `dart:io`'s own
/// `stdout`/`stderr` as readily as `package:webwork`'s sinks. Without this, a
/// line written through the first would go to a console the user of a desktop
/// app never sees, and the transcript would silently hold half of what the
/// script said. The worker installs one of these per stream through
/// `IOOverrides`, which is what `dart:io`'s `stdout`/`stderr` getters consult.
///
/// It follows the transcript's rule rather than a byte stream's: a transcript
/// is a list of **lines** (§5.4 interleaves lines), so `write` and `writeln`
/// are one line each, as they are on `package:webwork`'s sinks. Bytes handed to
/// [add] are decoded and split into lines.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:tom_webwork_core/tom_webwork_core.dart';

class WebworkTranscriptStdout implements Stdout {
  WebworkTranscriptStdout(this.stream, this._emit);

  final WebworkScriptStream stream;
  final void Function(WebworkScriptStream stream, String line) _emit;

  @override
  Encoding encoding = utf8;

  @override
  String lineTerminator = '\n';

  void _line(String text) => _emit(stream, text);

  @override
  void write(Object? object) => _line('$object');

  @override
  void writeln([Object? object = '']) => _line('$object');

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      _line(objects.map((o) => '$o').join(separator));

  @override
  void writeCharCode(int charCode) => _line(String.fromCharCode(charCode));

  @override
  void add(List<int> data) {
    final text = encoding.decode(data);
    final lines = const LineSplitter().convert(text);
    lines.forEach(_line);
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) => _line('$error');

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.forEach(add);

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {}

  @override
  Future<void> get done => Future.value();

  /// Not a terminal: the transcript is a panel in the app.
  @override
  bool get hasTerminal => false;

  @override
  bool get supportsAnsiEscapes => false;

  @override
  int get terminalColumns =>
      throw const StdoutException('the run transcript is not a terminal');

  @override
  int get terminalLines =>
      throw const StdoutException('the run transcript is not a terminal');

  @override
  IOSink get nonBlocking => this;
}
