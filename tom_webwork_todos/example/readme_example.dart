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
      body: WebworkTodoChecklist(
        section: tasks,
        // The inverse of each write, ready for the D2 §2.3 undo stack. Until
        // that lands (`woneprpb27`) a host may simply drop it.
        onEdit: (edit) => debugPrint('undoable: ${edit.label}'),
      ),
    ),
  ));

  // Every edit lands in the section body, so the index, search and print all
  // observe it without a refresh step:
  // const WebworkTodoCodec().listFromSection(tasks).items.length; // 2
}

/// A board is the same shape plus the document it projects over.
Widget board(WebworkDocument document, WebworkSection boardSection) =>
    WebworkBoardView(
      document: document,
      section: boardSection,
      resolver: (ref) => document.resolveRef(ref),
    );
