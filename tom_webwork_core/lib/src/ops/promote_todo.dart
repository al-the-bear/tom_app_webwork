/// D8 §3.4 — promoting checklist items into their own section.
///
/// The todo-flavoured entrance to the D5 §2 extraction machinery, and its first
/// caller: `extractToEmbedded` has existed since the mutation API landed and
/// nothing had used it, so the §2 type matrix was a table with no
/// implementation behind any of its rows. This implements the **todo items**
/// row — `todo → todo` verbatim, `todo → text`, `todo → calendar` — and reuses
/// the extraction rather than re-cutting it, which is what keeps "one new UUID,
/// embedded `$ref` in the host, one undo group" a property of the operation
/// instead of something each entrance re-derives.
///
/// §3.4 says extraction **moves** the items: they leave `content.items` and
/// arrive in the new section with their ids retained. The link back is the
/// host's embedded `$ref` child, which is what D5 §2 means by "the result stays
/// in place as an embedded section" — not a stub item left in the list.
library;

import '../model/rich_text.dart';
import '../model/section.dart';
import '../model/todo.dart';
import '../model/todo_list.dart';
import 'extract.dart';

/// The §2 matrix row: which types a todo selection may become.
///
/// `spreadsheet`, `kanban`, `container` and `script` are absent because the
/// matrix does not list them — an unlisted combination is refused, and an enum
/// that could name one would make the refusal a run-time check rather than a
/// compile-time impossibility.
enum WebworkTodoExtractionTarget { todo, text, calendar }

/// What a promotion produced.
class WebworkTodoExtraction {
  /// The new section, already attached and referenced from the host.
  final WebworkSection section;

  /// Items whose facets did not survive the conversion, by id.
  ///
  /// Empty for `todo` (verbatim) and for `text` (the §3.1 projection renders
  /// every facet it has). Non-empty only where a target genuinely cannot hold
  /// something — and where it cannot hold a *required* field the promotion is
  /// refused instead, so this list never means "data was dropped in silence".
  final List<String> lossyItems;

  const WebworkTodoExtraction({
    required this.section,
    this.lossyItems = const [],
  });
}

/// Raised when a selection cannot become [target] — D5 §2's "a programmatic
/// attempt MUST be refused with the reason named".
class WebworkTodoExtractionRefused implements Exception {
  final WebworkTodoExtractionTarget target;
  final String reason;

  /// The items the refusal is about, by id, so a caller can point at them.
  final List<String> itemIds;

  const WebworkTodoExtractionRefused(this.target, this.reason,
      {this.itemIds = const []});

  @override
  String toString() => 'WebworkTodoExtractionRefused($target): $reason';
}

const _todoCodec = WebworkTodoCodec();

/// Promotes [itemIds] out of [host] into a new [target]-typed section.
///
/// [newSectionId] is supplied rather than minted so the caller — and a test —
/// names the section it is about to reveal. [newBlockId] does the same for the
/// `text` target's blocks, which carry ids of their own.
///
/// One undo group: the items leave the host, the section arrives, and the
/// host's `$ref` slot appears, together. A partial undo would leave either an
/// orphan section or a list missing items with nowhere to be.
WebworkTodoExtraction webworkPromoteTodoItems({
  required WebworkSection host,
  required List<String> itemIds,
  required String newSectionId,
  WebworkTodoExtractionTarget target = WebworkTodoExtractionTarget.todo,
  int? childIndex,
  String label = 'Promote to section',
  String Function()? newBlockId,
}) {
  if (host.type != WebworkSectionType.todo) {
    throw ArgumentError('Section ${host.id} is ${host.type.name}, not todo');
  }
  final document = host.document;
  if (document == null) {
    throw StateError('Section ${host.id} has no document to extract into');
  }
  if (itemIds.isEmpty) {
    throw ArgumentError.value(itemIds, 'itemIds', 'nothing to promote');
  }

  final list = _todoCodec.listFromSection(host);
  final selected = <WebworkTodo>[];
  final wanted = itemIds.toSet();
  // Body order, not argument order: §3.4 derives the headline from "the first
  // item's title", and which item is first must not depend on how a caller
  // happened to sort a set of ids.
  for (final item in list.items) {
    if (wanted.remove(item.id)) selected.add(item);
  }
  if (wanted.isNotEmpty) {
    throw ArgumentError('No such item(s) in ${host.id}: ${wanted.join(', ')}');
  }

  final lossy = <String>[];
  final content = switch (target) {
    WebworkTodoExtractionTarget.todo =>
      _todoCodec.contentFromList(WebworkTodoList(items: selected)),
    WebworkTodoExtractionTarget.text => _textContent(selected, newBlockId),
    WebworkTodoExtractionTarget.calendar => _calendarContent(selected, lossy),
  };

  final section = WebworkSection(
    id: newSectionId,
    headline: webworkDerivedHeadline(selected.first.title),
    type: switch (target) {
      WebworkTodoExtractionTarget.todo => WebworkSectionType.todo,
      WebworkTodoExtractionTarget.text => WebworkSectionType.text,
      WebworkTodoExtractionTarget.calendar => WebworkSectionType.calendar,
    },
    content: content,
  );

  document.runGroup(label, () {
    // The removal first, so an undo replays the arrival before the departure
    // and the list is never briefly missing items it has nowhere to be.
    _todoCodec.storeListInSection(
      host,
      WebworkTodoList(
        items: [
          for (final item in list.items)
            if (!itemIds.contains(item.id)) item,
        ],
      ),
      label: label,
    );
    extractToEmbedded(
      doc: document,
      hostId: host.id,
      extracted: section,
      childIndex: childIndex,
      label: label,
    );
  });

  return WebworkTodoExtraction(section: section, lossyItems: lossy);
}

/// §3.4's derived headline: the first item's title, capped at 80 characters.
///
/// Public because the cap is a *format* fact a caller may want to show before
/// committing, and a second `substring(0, 80)` elsewhere is a second cap.
String webworkDerivedHeadline(String title) {
  final trimmed = title.trim();
  return trimmed.length <= 80 ? trimmed : trimmed.substring(0, 80);
}

/// `todo → text`: one **checkbox block** per item (D5 §2; D6 §2.2 `todo_list`).
///
/// The text is the D8 §3.1 projection, which is what §3.4 calls "the normative
/// lossy path" — so the facets a paragraph cannot hold structurally are still
/// *rendered* (`title (high, due 2026-08-10, PT2H)`) rather than dropped, and
/// they are rendered by the one function that decides how a todo reads.
///
/// Written in the stored `appflowy-doc/1` shape directly, for the reason
/// `generated_text.dart` gives for doing the same: the stored tree is the
/// normative body, and core may not depend on the widget package that bridges
/// it to the editor.
Map<String, Object?> _textContent(
  List<WebworkTodo> items,
  String Function()? newBlockId,
) {
  var counter = 0;
  String nextId() => newBlockId?.call() ?? 'block-${counter++}';
  return {
    'format': webworkDocFormat,
    'blocks': [
      for (final item in items)
        {
          'id': nextId(),
          'type': 'todo_list',
          'data': {
            'checked': item.isDone,
            'delta': [
              {'insert': _todoCodec.projectItem(item).text},
            ],
          },
        },
    ],
  };
}

/// `todo → calendar`: each item becomes an **all-day** appointment on its due
/// date (D5 §2, D9 §9), `start = end = due`.
///
/// **An undated item refuses the whole promotion.** D5 §2 wants the target
/// editor opened so the user completes the date, and forbids the extraction
/// from inventing data — but `WebworkAppointment` requires `start` and `end`,
/// so there is no appointment to open an editor *on*. The two remaining
/// choices were to invent a date (forbidden outright) or to extract the dated
/// items and leave the rest (a partial operation, which is what
/// `WebworkBoardDrop.plan` refuses to be). Refusing with the items named is the
/// third: nothing is invented, nothing is half-done, and the user is told
/// exactly which items to date first. The model gap is `woneprpd12`.
Map<String, Object?> _calendarContent(
  List<WebworkTodo> items,
  List<String> lossy,
) {
  final undated = [
    for (final item in items)
      if (item.due == null) item.id,
  ];
  if (undated.isNotEmpty) {
    throw WebworkTodoExtractionRefused(
      WebworkTodoExtractionTarget.calendar,
      'an appointment needs a date, and ${undated.length} of the selected '
          'item${undated.length == 1 ? ' has' : 's have'} no due date. Set one '
          'first, or promote them to a todo or text section.',
      itemIds: undated,
    );
  }
  return {
    'appointments': [
      for (final item in items)
        {
          'id': item.id,
          'title': item.title,
          'allDay': true,
          'start': WebworkTodo.encodeDate(item.due!),
          'end': WebworkTodo.encodeDate(item.due!),
          if (item.description != null) 'description': item.description,
        },
    ],
  };
}
