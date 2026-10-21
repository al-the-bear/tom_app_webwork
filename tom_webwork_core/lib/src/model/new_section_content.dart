/// What a section is created with when its creator states no content.
///
/// Most types start empty, and an empty body is one the editor can start
/// from: a text body takes typing, a checklist offers *Add*, a sheet shows a
/// grid to type into without writing one (D7 §5.1). A board is the
/// exception: its columns are its body, and with none it shows nothing at
/// all — not even the todos the document already holds (D8 §6). So a new
/// board starts with the three status columns.
library;

import 'board.dart';
import 'section.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

/// The content [createSection] gives a section of [type] when none is stated,
/// or null for an empty body.
Map<String, Object?>? webworkNewSectionContent(WebworkSectionType type) =>
    switch (type) {
      WebworkSectionType.kanban =>
        const WebworkBoardCodec().contentFromBoard(webworkDefaultBoard()),
      WebworkSectionType.container ||
      WebworkSectionType.text ||
      WebworkSectionType.spreadsheet ||
      WebworkSectionType.todo ||
      WebworkSectionType.calendar ||
      WebworkSectionType.password ||
      WebworkSectionType.dataset ||
      WebworkSectionType.script ||
      WebworkSectionType.unknown =>
        null,
    };

/// A new board's columns (D8 §6): *To do*, *In progress* and *Done*, one
/// condition column per status a todo moves through, so every todo the board
/// reaches that is not blocked, cancelled or waiting on a decision shows at
/// once. They are ordinary columns, renamed and deleted like any other.
WebworkBoard webworkDefaultBoard() => WebworkBoard(columns: [
      for (final (name, status) in const [
        ('To do', TomTodoStatus.notStarted),
        ('In progress', TomTodoStatus.inProgress),
        ('Done', TomTodoStatus.completed),
      ])
        WebworkBoardColumn.condition(
          name: name,
          match: WebworkMatchCondition.fromMap({'status': status.wire}),
        ),
    ]);
