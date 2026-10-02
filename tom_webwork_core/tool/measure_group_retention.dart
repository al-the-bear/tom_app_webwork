/// Measures what one D2 §7 group retains in the undo history (woneprpd123).
///
/// `webworkUndoHistoryDepth` bounds the history in entries, and a group is one
/// entry however many inverses it holds. The largest group a shipped flow can
/// produce is a D32 script run, which the host stops at its §6.2 mutation
/// budget (`WebworkD4rtScriptHost.mutationBudget`, 100 000). This drives the
/// real mutation API inside one group at that budget, in the two shapes a loop
/// writes, and reports how many steps the one entry holds and the
/// resident-set growth over the run.
///
///     dart run tool/measure_group_retention.dart [writes] [bodyBytes]
///
/// Resident set, not a heap walk: it is what a user's machine pays. It is a
/// coarse number (the collector runs when it likes), which is why `steps held`
/// is reported beside it: that is the exact count of inverses retained.
library;

import 'dart:io';

import 'package:tom_webwork_core/tom_webwork_core.dart';

const _root = '00000000-0000-4000-8000-000000000001';
const _body = '00000000-0000-4000-8000-000000000002';

WebworkDocument _document() => WebworkDocument.of(rootId: _root, sections: [
      WebworkSection(
          id: _root, headline: 'Root', type: WebworkSectionType.container),
      WebworkSection(
          id: _body,
          headline: 'Body',
          type: WebworkSectionType.text,
          content: const {'text': ''}),
    ]);

int _mb(int bytes) => (bytes / (1024 * 1024)).round();

/// One group of [writes] content writes; [text] gives the body for write i.
void _measure(String shape, int writes, String Function(int i) text) {
  final doc = _document();
  final stack = WebworkUndoStack(doc);
  final before = ProcessInfo.currentRss;
  final watch = Stopwatch()..start();
  final group = doc.beginGroup('Run script');
  for (var i = 0; i < writes; i++) {
    doc.updateContent(_body, {'text': text(i)});
  }
  doc.endGroup();
  watch.stop();
  final held = ProcessInfo.currentRss;
  stdout.writeln(
      '${shape.padRight(24)} writes=$writes  entries=${stack.undoCount}  '
      'steps held=${group.steps.length}  time=${watch.elapsedMilliseconds}ms  '
      'rss +${_mb(held - before)} MB');
  stack.dispose();
}

void main(List<String> args) {
  final writes = args.isNotEmpty ? int.parse(args[0]) : 100000;
  final size = args.length > 1 ? int.parse(args[1]) : 4096;
  final fixed = 'x' * size;
  stdout.writeln('one group, $writes writes (script budget = 100000), '
      'body $size bytes');
  // A loop that rewrites a body of constant size: N × size retained.
  _measure('rewrite, constant body', writes, (i) => '$fixed$i');
  // A loop that appends: each inverse holds the body as it was, so the total
  // grows with the square of the loop — the realistic worst case for a script.
  _measure('append 40 B per write', writes ~/ 10, (i) => 'x' * (40 * i));
}
