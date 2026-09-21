/// The compiled form of the `## Example` section in `../README.md`.
///
/// Both `dart` fences in that section appear here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if
/// either stops doing so — a snippet that is only displayed has not been shown
/// to compile.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void main() {
  final tasks = WebworkSection(
    id: '11111111-1111-4111-8111-111111111111',
    headline: 'Sprint',
    type: WebworkSectionType.todo,
    content: {
      'items': [
        {'id': 'i1', 'title': 'Write the spec', 'status': 'not-started'},
        {'id': 'i2', 'title': 'Ship it', 'status': 'blocked', 'priority': 'high'},
      ],
    },
  );

  runApp(MaterialApp(
    home: Scaffold(
      // No undo wiring here, and none is needed: every write goes through the
      // D2 §2.3 mutation API, so a `WebworkUndoStack` installed on the owning
      // document records each one. The editor hands nothing out.
      body: WebworkTodoChecklist(section: tasks),
    ),
  ));

  // Every edit lands in the section body, so the index, search and print all
  // observe it without a refresh step:
  // const WebworkTodoCodec().listFromSection(tasks).items.length; // 2
}

/// A board is the same shape plus the document it projects over and the §3.7
/// render scope, which the shell hands every content view
/// (`WebworkAppState.renderScopeFor`) — it carries the `$ref` resolver *and*
/// the one content-view registry an embedded section is drawn through.
Widget board(
  WebworkDocument document,
  WebworkSection boardSection,
  WebworkRenderScope scope,
) =>
    WebworkBoardView(
      document: document,
      section: boardSection,
      scope: scope,
    );
