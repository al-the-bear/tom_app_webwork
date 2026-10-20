/// Writes a recorded Agent SDK run as the D13 §12.2 trail events the
/// transports make of it — the replay a UI flow feeds a stand-in transport.
///
/// The input is one of `test/fixtures/sdk_messages/<transport>_agent_run.json`
/// (recorded by `wonetesta16_full_event_stream_live_test.dart`); the output is
/// a JSON list of `LlmEvent.toMap()` maps, liveness dropped. The
/// translation is the one a live run goes through (`SdkTrailTranslator`), so
/// the replay is what the trail would have shown, not a paraphrase of it.
///
/// ```
/// dart run tool/write_trail_replay.dart \
///   test/fixtures/sdk_messages/hosted_agent_run.json \
///   ../tom_webwork_app/test/fixtures/trail_runs/hosted_agent_run.json
/// ```
library;

import 'dart:convert';
import 'dart:io';

import 'package:tom_vscode_scripting_api/tom_vscode_scripting_api.dart';
import 'package:tom_webwork_ai/src/transport/sdk_trail_translator.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';

void main(List<String> args) {
  if (args.length != 2) {
    stderr.writeln('usage: write_trail_replay.dart <recording.json> <out.json>');
    exitCode = 64;
    return;
  }
  final recording = jsonDecode(File(args[0]).readAsStringSync()) as List;
  final translator = SdkTrailTranslator(providerId: 'hosted');
  final events = [
    for (final raw in recording)
      for (final event in translator.translate(
        SdkMessage.fromJson((raw as Map).cast<String, dynamic>()),
      ))
        if (event case WebworkAiTrailed(:final event)) event.toMap(),
  ];
  File(args[1])
    ..createSync(recursive: true)
    ..writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(events)}\n');
  stdout.writeln('${events.length} events -> ${args[1]}');
}
