/// The script editor keeps no history of its own (wonecmpc27, D6 §4): the
/// Dart editor runs over the document's D2 §7 history, so every edit is one
/// write into the document, its undo and redo are the document's, and what
/// an undo writes comes back with the caret at the change.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_dart_analysis/tom_dart_analysis.dart'
    show SummaryBackedDartCodeEditor;
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

/// A document's history over one script source: each write is an entry.
class _Document implements WebworkHistoryCommandSink {
  final sources = <String>['int main() => 1;'];
  final undone = <String>[];
  WebworkScriptEditorSession? session;
  var writes = 0;

  void write(String source) {
    writes++;
    sources.add(source);
    undone.clear();
  }

  @override
  bool get canUndo => sources.length > 1;

  @override
  bool get canRedo => undone.isNotEmpty;

  @override
  Future<void> undo() async {
    undone.add(sources.removeLast());
    session!.replaceSource(sources.last);
  }

  @override
  Future<void> redo() async {
    sources.add(undone.removeLast());
    session!.replaceSource(sources.last);
  }
}

void main() {
  testWidgets('SH-1: an edit is one document entry; the editor\'s undo is '
      'the document\'s, shown with the caret at the change', (tester) async {
    final doc = _Document();
    final session = const WebworkDartScriptEditor().open(
      initialSource: doc.sources.single,
      readOnly: false,
      history: doc,
      onChanged: doc.write,
      onDiagnostics: (_) {},
      onUnavailable: () {},
    );
    doc.session = session;
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: Builder(builder: session.build))),
    );
    await tester.pump();
    final field = tester.widget<EditableText>(find.byType(EditableText).first);
    final controller = field.controller;
    final at = controller.text.indexOf('1');
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(at, at + 1, '2'),
      selection: TextSelection.collapsed(offset: at + 1),
    );
    await tester.pump();
    expect(doc.sources.last, 'int main() => 2;');
    expect(doc.writes, 1);

    // The editor's own undo reaches the document, not a stack of its own.
    final dart = tester
        .widget<SummaryBackedDartCodeEditor>(
          find.byType(SummaryBackedDartCodeEditor),
        )
        .controller;
    expect(dart.canUndo, isTrue, reason: 'the document has the entry');
    dart.undo();
    await tester.pump();
    expect(doc.sources.last, 'int main() => 1;');
    expect(doc.writes, 1, reason: 'showing the undo writes nothing');
    expect(controller.text, contains('int main() => 1;'));
    expect(controller.selection.extentOffset, at + 1,
        reason: 'the caret after the restored text');
    expect(dart.canRedo, isTrue);
    dart.redo();
    await tester.pump();
    expect(doc.sources.last, 'int main() => 2;');
    expect(controller.text, contains('int main() => 2;'));
    expect(dart.canUndo, isTrue);
    await tester.pump(const Duration(seconds: 2));
  });
}
