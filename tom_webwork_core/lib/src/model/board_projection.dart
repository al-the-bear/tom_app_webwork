/// The C4 board projection (D8 §6) — pure, live, and never persisted.
///
/// A board *is* a projection: the body stores conditions, and what the user
/// sees is recomputed from the document on every render. That is why relative
/// `due` windows are safe to write into a column (§5.2) and why a card can
/// legitimately appear in two columns at once (§6.4).
library;

import '../categories/category_resolver.dart';
import '../query/property_query.dart';
import '../query/property_sort.dart';
import '../serialize/plain_text_emitter.dart';
import '../serialize/section_projection.dart';
import '../serialize/serialized_block.dart';
import 'board.dart';
import 'document.dart';
import 'section.dart';
import 'todo.dart';
import 'todo_list.dart';

/// What a card stands for (D8 §6.2).
enum WebworkCardKind {
  /// A whole section.
  section,

  /// One todo item inside a todo section.
  item,

  /// An `order` entry that resolved to nothing. Rendered, never removed —
  /// degrade-never-delete (§5.4).
  placeholder,
}

/// One card on a board.
class WebworkBoardCard {
  final WebworkCardKind kind;
  final String sectionId;
  final String? itemId;

  /// Null only for a placeholder.
  final WebworkSection? section;

  /// Set only for an item card.
  final WebworkTodo? item;

  /// The section headline resp. the item title — the value §5.3 `headline`
  /// sorts on (§6.3).
  final String title;

  /// Effective categories of the owning section (§6.3 chips).
  final Set<String> categories;

  /// The owning section's headline; shown as an item card's origin line.
  final String? originHeadline;

  /// The unresolved reference text, for a placeholder.
  final String? rawReference;

  const WebworkBoardCard({
    required this.kind,
    required this.sectionId,
    required this.title,
    this.itemId,
    this.section,
    this.item,
    this.categories = const {},
    this.originHeadline,
    this.rawReference,
  });

  /// The anchor that would pin this card into a manual column (§5.4).
  WebworkCardAnchor get anchor =>
      WebworkCardAnchor(sectionId: sectionId, itemId: itemId);
}

/// One column with the cards currently projected into it.
class WebworkBoardColumnProjection {
  final WebworkBoardColumn column;
  final List<WebworkBoardCard> cards;

  const WebworkBoardColumnProjection({
    required this.column,
    required this.cards,
  });
}

/// The whole board, projected.
class WebworkBoardProjection {
  final WebworkBoard board;
  final List<WebworkBoardColumnProjection> columns;

  const WebworkBoardProjection({required this.board, required this.columns});

  static const _todoCodec = WebworkTodoCodec();
  static const _boardCodec = WebworkBoardCodec();

  /// Projects [boardSection] over [document] (§6.1: the resolved tree of the
  /// owning document, minus the board section itself).
  ///
  /// [today] fixes the reference date for relative `due` windows; it defaults
  /// to the viewer's local date, per §5.2.
  static WebworkBoardProjection build({
    required WebworkDocument document,
    required WebworkSection boardSection,
    WebworkBoard? board,
    DateTime? today,
    WebworkCategoryResolver resolver = const WebworkCategoryResolver(),
    Set<String> documentDefaults = const {},
  }) {
    final model = board ?? _boardCodec.boardFromSection(boardSection);
    final now = today ?? DateTime.now();
    final day = DateTime.utc(now.year, now.month, now.day);

    final effective = resolver.effectiveByPrimaryPath(
      document,
      documentDefaults: documentDefaults,
    );
    final scope = [
      for (final section in document.sections.values)
        if (section.id != boardSection.id) section,
    ];

    // §6.4: a pinned card leaves every condition column of the same board.
    // Gathered across all manual columns first, because a condition column may
    // precede the manual column that claims one of its cards.
    final pinned = <WebworkCardAnchor>{
      for (final column in model.columns)
        if (column.manual) ...column.order,
    };

    final projected = <WebworkBoardColumnProjection>[];
    for (final column in model.columns) {
      projected.add(WebworkBoardColumnProjection(
        column: column,
        cards: column.manual
            ? _manualCards(document, column, effective)
            : _conditionCards(
                scope: scope,
                column: column,
                board: model,
                effective: effective,
                pinned: pinned,
                today: day,
              ),
      ));
    }

    return WebworkBoardProjection(board: model, columns: projected);
  }

  static List<WebworkBoardCard> _manualCards(
    WebworkDocument document,
    WebworkBoardColumn column,
    Map<String, Set<String>> effective,
  ) {
    // Manual columns are never sorted — the `order` list *is* the order.
    final cards = <WebworkBoardCard>[];
    for (final anchor in column.order) {
      final section = document.sections[anchor.sectionId];
      if (section == null) {
        cards.add(_placeholder(anchor));
        continue;
      }
      final categories = effective[section.id] ?? const <String>{};
      if (!anchor.isItem) {
        cards.add(_sectionCard(section, categories));
        continue;
      }
      final item = section.type == WebworkSectionType.todo
          ? _todoCodec.listFromSection(section).byId(anchor.itemId!)
          : null;
      if (item == null) {
        cards.add(_placeholder(anchor));
        continue;
      }
      cards.add(_itemCard(section, item, categories));
    }
    return cards;
  }

  static List<WebworkBoardCard> _conditionCards({
    required List<WebworkSection> scope,
    required WebworkBoardColumn column,
    required WebworkBoard board,
    required Map<String, Set<String>> effective,
    required Set<WebworkCardAnchor> pinned,
    required DateTime today,
  }) {
    final condition = column.match!;
    final query = condition.lower(today: today);
    final cards = <WebworkBoardCard>[];

    for (final section in scope) {
      final categories = effective[section.id] ?? const <String>{};

      if (!condition.hasItemFacets) {
        if (!query.matches(sectionLookup(section, categories))) continue;
        final card = _sectionCard(section, categories);
        if (pinned.contains(card.anchor)) continue;
        cards.add(card);
        continue;
      }

      // §6.2: item facets on a column whose section facets select non-todo
      // sections match nothing — an item facet has nothing to read there.
      if (section.type != WebworkSectionType.todo) continue;
      for (final item in _todoCodec.listFromSection(section).items) {
        if (!query.matches(itemLookup(section, item, categories))) continue;
        final card = _itemCard(section, item, categories);
        if (pinned.contains(card.anchor)) continue;
        cards.add(card);
      }
    }

    final sortKey = column.sort ?? board.sort;
    if (sortKey == null) return cards; // §5.3: absent = source order.
    return _sorterFor(sortKey).sorted(cards);
  }

  /// The property lookup for a **section** candidate.
  ///
  /// Item facets read as unset, which is exactly right: a section has no
  /// status, and "unset" makes every item predicate fail rather than
  /// accidentally pass.
  static WebworkPropertyLookup sectionLookup(
    WebworkSection section,
    Set<String> categories,
  ) =>
      (key) => switch (key) {
            WebworkMatchCondition.keyType => section.type.name,
            WebworkMatchCondition.keyCategory => categories,
            _ => null,
          };

  /// The property lookup for an **item** candidate: item facets from the item,
  /// section facets from its owning section.
  static WebworkPropertyLookup itemLookup(
    WebworkSection section,
    WebworkTodo item,
    Set<String> categories,
  ) =>
      (key) => switch (key) {
            WebworkMatchCondition.keyType => section.type.name,
            WebworkMatchCondition.keyCategory => categories,
            WebworkMatchCondition.keyStatus => item.status.wire,
            WebworkMatchCondition.keyPriority => item.priority?.wire,
            WebworkMatchCondition.keyDue => item.due,
            _ => null,
          };

  static WebworkPropertySorter<WebworkBoardCard> _sorterFor(
    WebworkBoardSortKey key,
  ) =>
      WebworkPropertySorter<WebworkBoardCard>(
        value: (card) => switch (key) {
          WebworkBoardSortKey.headline => card.title,
          WebworkBoardSortKey.due => card.item?.due,
          // Ordinal, not name: the enum's declaration order *is* the priority
          // order, and sorting the wire strings would give alphabetical.
          WebworkBoardSortKey.priority => card.item?.priority?.index,
          // Item cards carry no timestamps of their own (§2.2) — they borrow
          // their owning section's, which is what §5.3 specifies.
          WebworkBoardSortKey.created => card.section?.created,
          WebworkBoardSortKey.modified => card.section?.modified,
        },
        tieBreak: (card) => [card.sectionId, card.itemId ?? ''],
        descending: key.descending,
        caseInsensitive: key == WebworkBoardSortKey.headline,
      );

  static WebworkBoardCard _sectionCard(
    WebworkSection section,
    Set<String> categories,
  ) =>
      WebworkBoardCard(
        kind: WebworkCardKind.section,
        sectionId: section.id,
        section: section,
        title: section.headline,
        categories: categories,
      );

  static WebworkBoardCard _itemCard(
    WebworkSection section,
    WebworkTodo item,
    Set<String> categories,
  ) =>
      WebworkBoardCard(
        kind: WebworkCardKind.item,
        sectionId: section.id,
        itemId: item.id,
        section: section,
        item: item,
        title: item.title,
        categories: categories,
        originHeadline: section.headline,
      );

  static WebworkBoardCard _placeholder(WebworkCardAnchor anchor) =>
      WebworkBoardCard(
        kind: WebworkCardKind.placeholder,
        sectionId: anchor.sectionId,
        itemId: anchor.itemId,
        title: anchor.encode(),
        rawReference: anchor.encode(),
      );

  /// The D8 §8.1 / D5 §7 projection: **one heading per column** at local level
  /// 2 (the section headline is 1), then the card **titles** as a list. Cards
  /// do not expand — printing a projection prints the projection, not copies
  /// of what it projects.
  ///
  /// The heading level is local and un-rebased; §6 rebasing happens in the
  /// visitor, which is the only thing that knows the host level.
  List<WebworkSerializedBlock> project() => [
        for (final column in columns) ...[
          WebworkHeadingBlock(2, column.column.name),
          for (final card in column.cards)
            WebworkListItemBlock(
              card.title,
              // Only item cards carry a status; a section or placeholder card
              // is a plain bullet, not an unchecked box.
              checked:
                  card.kind == WebworkCardKind.item ? card.item!.isDone : null,
            ),
        ],
      ];

  /// The plain-text flavor of [project] — derived, never written twice.
  List<String> plainTextLines() =>
      const WebworkPlainTextEmitter().emit(project());
}

/// The [WebworkSectionProjection] the §7 registry binds for `kanban`.
///
/// Lives here rather than in the registry because a board's rendering is the
/// board's business: the registry only says *which* function, never *what* it
/// emits.
List<WebworkSerializedBlock> projectBoardBody(
        WebworkProjectionContext context) =>
    WebworkBoardProjection.build(
      document: context.document,
      boardSection: context.section,
      today: context.today,
    ).project();
